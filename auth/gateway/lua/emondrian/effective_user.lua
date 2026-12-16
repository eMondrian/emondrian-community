-- EffectiveUserName on XML/A: the Power BI gateway (on-premises data gateway) connects with its
-- own account and runs each report viewer's query as that viewer, naming them in the XML/A
-- property EffectiveUserName (their user principal name, ivan@corp.com).
--
-- Only the accounts in power_bi_gateway.accounts (identity.yml: user names or /group paths) may
-- send it, and only from power_bi_gateway.addresses (the Power BI gateway's machines, after
-- GATEWAY_REAL_IP_FROM); otherwise the request is refused (403). A stolen password or token of
-- the account is then of no use for impersonating from another machine. The gateway looks the viewer up in
-- Keycloak (owner.lua: by user name, else by e-mail) and forwards the viewer's user name and
-- groups instead of its own; a viewer with no account, or a disabled one, is refused (403). The
-- property is then removed from the request, so eMondrian never impersonates by itself
-- (mondrian.security.impersonate.allow plays no part).
--
-- XML/A sessions: a client may name the viewer when it begins a session only. The session's ID
-- (from the request that carries both, or from the server's answer to it) is remembered with
-- the viewer, so that later requests of the session are the viewer's too, never the gateway
-- account's.

local bit      = require("bit")
local ffi      = require("ffi")
local cjson    = require("cjson.safe")
local config   = require("emondrian.config")
local identity = require("emondrian.identity")
local owner    = require("emondrian.owner")
local log_write = require("emondrian.log").write

local M = {}

local CACHE_SECONDS   = 30     -- a looked-up viewer (groups, enabled) is reused this long
local REFUSED_SECONDS = 10
local SESSION_SECONDS = 3600   -- an XML/A session's viewer, renewed at each request

local function shared()
  return ngx.shared.effective_users
end

local function unescape(s)
  return (s:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&apos;", "'"):gsub("&amp;", "&"))
end

-- The request body, from memory or from the temporary file nginx wrote it to.
local function body()
  ngx.req.read_body()
  local data = ngx.req.get_body_data()
  if data then
    return data
  end
  local file = ngx.req.get_body_file()
  if not file then
    return nil
  end
  local f = io.open(file, "rb")
  if not f then
    return nil
  end
  data = f:read("*a")
  f:close()
  return data
end

-- The viewer named in the body ("" when the element is empty), and the body without the element.
local function effective_user_name(data)
  local name
  local stripped = data:gsub("<([%w_]*:?)EffectiveUserName%s*/>", "")
  stripped = stripped:gsub("<([%w_]*:?)EffectiveUserName>(.-)</%1EffectiveUserName>", function(_, value)
    name = unescape(value):match("^%s*(.-)%s*$")
    return ""
  end)
  return name, stripped
end

local function session_id(data)
  local header = data:match("<[%w_]*:?Session%s[^>]*>") or data:match("<[%w_]*:?Session%s[^>]*/>")
  return header and header:match('SessionId%s*=%s*"([^"]+)"')
end

pcall(ffi.cdef, "int inet_pton(int af, const char *src, void *dst);")
local AF_INET, AF_INET6 = 2, 10

-- The caller's address as bytes (4 or 16), after GATEWAY_REAL_IP_FROM (nginx's realip).
local function address_bytes(addr)
  local buf = ffi.new("unsigned char[16]")
  if ffi.C.inet_pton(AF_INET, addr, buf) == 1 then
    return buf, 4
  end
  if ffi.C.inet_pton(AF_INET6, addr, buf) == 1 then
    return buf, 16
  end
  return nil
end

-- Whether the caller's address is in power_bi_gateway.addresses.
local function from_gateway_machine()
  local buf, len = address_bytes(ngx.var.remote_addr or "")
  if not buf then
    return false
  end
  for _, net in ipairs(config.power_bi_gateway_networks) do
    local bytes, prefix = net.bytes, tonumber(net.prefix) or -1
    if type(bytes) == "table" and #bytes == len and prefix >= 0 then
      local match, bits = true, prefix
      for i = 1, len do
        if bits <= 0 then
          break
        end
        local mask = bits >= 8 and 0xFF or bit.band(0xFF, bit.lshift(0xFF, 8 - bits))
        if bit.band(buf[i - 1], mask) ~= bit.band(bytes[i], mask) then
          match = false
          break
        end
        bits = bits - 8
      end
      if match then
        return true
      end
    end
  end
  return false
end

local function allowed(user, groups)
  local list = config.power_bi_gateway
  if #list == 0 then
    return false
  end
  local mine = { [user:lower()] = true }
  for _, g in ipairs(groups) do
    mine[g:lower()] = true
  end
  for _, entry in ipairs(list) do
    if mine[entry:lower()] then
      return true
    end
  end
  return false
end

local function refuse(status, message)
  ngx.header["Content-Type"] = "text/plain; charset=utf-8"
  ngx.status = status
  ngx.say(message)
  return ngx.exit(status)
end

-- A name an account may be created for: a user principal name or an e-mail address.
local function creatable(name)
  return #name <= 254 and name:match("^[%w._%%+'-]+@[%w-]+%.[%w.-]*%w$") ~= nil
end

-- The viewer's account: user name and groups, from the cache or Keycloak; or nil and the reason.
-- A viewer Keycloak does not know gets an account (power_bi_gateway.create_viewers).
local function resolve(name)
  local cache = shared()
  local key = "user:" .. name:lower()
  local cached = cache:get(key)
  if cached == "" then
    return nil, "gone"
  end
  if cached then
    local entry = cjson.decode(cached)
    if entry then
      return entry.user, entry.groups
    end
  end
  local user, groups = owner.find(name)
  if not user and groups == "missing" and config.viewer_create and creatable(name) then
    local created, why = owner.create(name)
    if not created then
      return nil, why
    end
    log_write(ngx.WARN, "EffectiveUserName ", identity.one_line(name), ": account created with no groups ",
            "(power_bi_gateway.create_viewers); give it its groups in Keycloak")
    user, groups = owner.find(name)
  end
  if not user then
    if groups ~= "unavailable" then
      cache:set(key, "", REFUSED_SECONDS)
    end
    return nil, groups
  end
  cache:set(key, cjson.encode({ user = user, groups = groups }), CACHE_SECONDS)
  return user, groups
end

local function remember(caller, sid, name)
  shared():set("session:" .. caller:lower() .. "\0" .. sid, name, SESSION_SECONDS)
end

-- Access phase of /xmla, after the caller authenticated (ngx.var.auth_user and auth_groups set).
function M.access()
  if ngx.req.get_method() ~= "POST" then
    return
  end
  local caller = ngx.var.auth_user
  local caller_groups = {}
  for g in (ngx.var.auth_groups or ""):gmatch("[^,]+") do
    caller_groups[#caller_groups + 1] = g
  end
  local data = body()
  if not data or not data:find("EffectiveUserName", 1, true) and not data:find("SessionId", 1, true) then
    return
  end
  local name, stripped = effective_user_name(data)
  local sid = session_id(data)
  if name == "" then
    name = nil
  end
  if name and not allowed(caller, caller_groups) then
    log_write(ngx.WARN, "EffectiveUserName from ", caller, " refused: not an account of power_bi_gateway")
    return refuse(ngx.HTTP_FORBIDDEN, "EffectiveUserName is accepted from the Power BI gateway's account only "
                  .. "(power_bi_gateway in the authentication settings).")
  end
  if not name and sid then
    -- A later request of a session begun for a viewer
    name = shared():get("session:" .. caller:lower() .. "\0" .. sid)
  end
  if not name then
    return
  end
  -- Also for a session begun for a viewer: its ID and the account's token are no use elsewhere
  if not from_gateway_machine() then
    log_write(ngx.WARN, "EffectiveUserName from ", caller, " at ", ngx.var.remote_addr,
            " refused: not an address of power_bi_gateway")
    return refuse(ngx.HTTP_FORBIDDEN, "EffectiveUserName is accepted from the Power BI gateway's machines only "
                  .. "(power_bi_gateway in the authentication settings).")
  end
  local user, groups = resolve(name)
  if not user then
    if groups == "unavailable" then
      return ngx.exit(ngx.HTTP_SERVICE_UNAVAILABLE)
    end
    log_write(ngx.NOTICE, "EffectiveUserName ", identity.one_line(name), " from ", caller,
            " refused: no such account in Keycloak, or disabled")
    return refuse(ngx.HTTP_FORBIDDEN, "EffectiveUserName names no enabled eMondrian account.")
  end
  if sid then
    remember(caller, sid, name)
  end
  identity.set({ [config.username_claim] = user, [config.groups_claims[1] or "groups"] = groups }, "effective")
  ngx.var.auth_impersonator = caller
  -- The gateway account's token is not the viewer's
  ngx.var.auth_access_token = ""
  if stripped ~= data then
    ngx.req.set_body_data(stripped)
  end
  -- A session begun now gets its ID in the answer (body_filter), which must come uncompressed
  if not sid then
    ngx.ctx.effective = { caller = caller, name = name, seen = "" }
    ngx.req.clear_header("Accept-Encoding")
  end
end

-- Body filter of /xmla: the ID of a session the server began for a viewer, from the SOAP header
-- of its answer (within the first 16 KB).
function M.body_filter()
  local effective = ngx.ctx.effective
  if not effective then
    return
  end
  effective.seen = effective.seen .. (ngx.arg[1] or "")
  local sid = effective.seen:match('<[%w_]*:?Session%s[^>]*SessionId%s*=%s*"([^"]+)"')
  if sid then
    remember(effective.caller, sid, effective.name)
    ngx.ctx.effective = nil
  elseif #effective.seen > 16384 or ngx.arg[2] then
    ngx.ctx.effective = nil
  end
end

return M
