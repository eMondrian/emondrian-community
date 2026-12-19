-- A personal token (emk_…, pat.lua) in the address, for clients that keep the server address but
-- send no credentials of their own, and for links people open in a browser:
--
--   <PUBLIC_URL>/xmla?emondrian_token=emk_…              Power BI Desktop's live connection, which
--                                                        drops a saved password after the first 401
--   <PUBLIC_URL>/dashboard/d/<id>?emondrian_token=emk_…  a dashboard, without signing in
--
-- Nowhere else: the REST API and MCP take the token in the Authorization header only.
--
-- On /xmla the token in the address decides alone, whatever else the request carries: a broken
-- token must not quietly work under someone's saved password. On a dashboard page the gateway
-- checks it, opens a link session and redirects to the same address without the emondrian_token
-- parameter, so the token leaves the address bar. The session's cookie (HttpOnly, Secure, SameSite
-- Lax, never longer than the token or 12 h) carries a random session id only: the token and the
-- dashboard stay here (lua_shared_dict link_sessions). Since 2026-12-19 (security audit) the cookie
-- was the token itself, on Path=/, and reached every service behind the gateway.
--
-- A link session views its one dashboard, and nothing else: GET and HEAD on that dashboard's
-- page, the client's files and the read-only API calls a viewer makes; on /xmla, Discover and an
-- Execute of a query (SELECT, WITH, EVALUATE, DEFINE), never CREATE, DRILLTHROUGH, UPDATE CUBE,
-- a transaction or an Alter. The cookie is sent on /dashboard and /xmla only and is removed from
-- every request before it is proxied. The token goes through the token check on every request,
-- so a revoked or expired token, a newer token of the same user, or an owner disabled in Keycloak
-- ends the session within the 30 s cache.
--
-- The token in the link itself is the user's personal token (Sergei, 2026-12-19): whoever has the
-- link can use it as the user's password elsewhere until the user issues a new one. The tokens page
-- says so.
--
-- The token never goes further: it is removed from the query string before the request is
-- proxied, and the access log masks it ($request_masked, nginx.conf).
--
-- Until 2026-11 these addresses carried a separate XML/A link (eml_…); those no longer work.

local config   = require("emondrian.config")
local pat      = require("emondrian.pat")

-- Messages without the request line, which holds the token (log.lua)
local raw_log  = require("emondrian.log").out_of_request

local M = {}

M.raw_log = raw_log

M.COOKIE = "emondrian_view"
-- Until 2026-12-19 the cookie, on Path=/, held the token itself: cleared wherever it is seen
M.OLD_COOKIE = "emondrian_link"
local COOKIE_PATHS = { "/dashboard", "/xmla" }
-- A browser keeps a link's session at most this long, and never past the token's expiry
local COOKIE_SECONDS = 12 * 3600
local PARAM = "emondrian_token"
-- Refused tokens in the address per client address and minute before the gateway stops checking
-- them (429)
local FAILURES_PER_MINUTE = 20

-- What the log may show of a token: its first characters, as the token list shows them
function M.hint(token)
  if type(token) ~= "string" then
    return "-"
  end
  return token:sub(1, 8) .. "…"
end

-- The token of the request, or nil when there is none. A parameter given twice is a list: the
-- first value counts, and verify() refuses it unless it is well-formed.
function M.from_request()
  local args = ngx.req.get_uri_args(100)
  local value = args[PARAM]
  if value == nil then
    return nil
  end
  if type(value) == "table" then
    value = value[1]
  end
  if type(value) ~= "string" then
    value = ""  -- ?emondrian_token without a value
  end
  return value
end

-- Removes the token from the query string, so that it never reaches eMondrian or its logs.
function M.strip()
  local args = ngx.req.get_uri_args(100)
  if args[PARAM] ~= nil then
    args[PARAM] = nil
    ngx.req.set_uri_args(args)
  end
end

-- Whether this address has refused tokens enough for now; counts one more refusal when asked.
local function failures(count)
  local dict = ngx.shared.link_failures
  local key = ngx.var.remote_addr or "-"
  if count then
    dict:incr(key, 1, 0, 60)
    return
  end
  return (dict:get(key) or 0) >= FAILURES_PER_MINUTE
end

M.too_many_failures = function() return failures(false) end
M.count_failure = function() return failures(true) end

-- Whether a request may use the cookie: the Dashboard and XML/A, what a dashboard page uses.
function M.cookie_path(uri)
  return uri:find("^/dashboard/") ~= nil or uri == "/dashboard" or uri:find("^/xmla/?$") ~= nil
end

-- A dashboard page, where a token in the address is taken.
function M.dashboard_page(uri)
  return uri:find("^/dashboard/d/[A-Za-z0-9_-]+/?$") ~= nil
end

local cjson    = require("cjson.safe")
local random   = require("resty.random")
local rstr     = require("resty.string")

local function secure()
  return config.public_url:find("^https://") and "; Secure" or ""
end

-- The session id of the request's cookie, read once per request before the cookie is stripped.
local function session_id()
  if ngx.ctx.link_sid == nil then
    local value = ngx.var["cookie_" .. M.COOKIE]
    ngx.ctx.link_sid = (value and value:find("^[0-9a-f]+$") and #value == 64) and value or false
    ngx.ctx.link_old_cookie = ngx.var["cookie_" .. M.OLD_COOKIE] ~= nil
  end
  return ngx.ctx.link_sid or nil
end

-- The link session of the request: { token = ..., dashboard = ... }, or nil.
function M.session()
  local sid = session_id()
  if not sid then
    return nil
  end
  local record = ngx.shared.link_sessions:get(sid)
  return record and cjson.decode(record) or nil
end

-- Whether the request carries a link session cookie (valid or not).
function M.cookie()
  return session_id()
end

local function add_set_cookie(line)
  local current = ngx.header["Set-Cookie"]
  if current == nil then
    ngx.header["Set-Cookie"] = { line }
  elseif type(current) == "table" then
    table.insert(current, line)
    ngx.header["Set-Cookie"] = current
  else
    ngx.header["Set-Cookie"] = { current, line }
  end
end

local function clear_old_cookie()
  if ngx.ctx.link_old_cookie then
    add_set_cookie(M.OLD_COOKIE .. "=; Path=/; Max-Age=0; HttpOnly; SameSite=Lax" .. secure())
  end
end

-- Opens a link session for the token's dashboard page and sets its cookie on each path a
-- dashboard uses. Returns false when no session could be stored.
function M.open_session(token, dashboard, expires_at)
  local age = COOKIE_SECONDS
  if expires_at then
    age = math.min(age, expires_at - ngx.now())
  end
  age = math.floor(age)
  if age <= 0 then
    return false
  end
  local sid = rstr.to_hex(random.bytes(32, true) or random.bytes(32))
  local ok = ngx.shared.link_sessions:set(sid, cjson.encode({ token = token, dashboard = dashboard }), age)
  if not ok then
    return false
  end
  session_id()
  clear_old_cookie()
  for _, path in ipairs(COOKIE_PATHS) do
    add_set_cookie(M.COOKIE .. "=" .. sid .. "; Path=" .. path .. "; Max-Age=" .. age .. "; HttpOnly; SameSite=Lax" .. secure())
  end
  return true
end

function M.clear_cookie()
  local sid = session_id()
  if sid then
    ngx.shared.link_sessions:delete(sid)
  end
  clear_old_cookie()
  for _, path in ipairs(COOKIE_PATHS) do
    add_set_cookie(M.COOKIE .. "=; Path=" .. path .. "; Max-Age=0; HttpOnly; SameSite=Lax" .. secure())
  end
end

-- Removes the link cookies (and the old one) from the request before it is proxied: no service
-- behind the gateway sees them. Reads the session id first.
function M.strip_cookies()
  session_id()
  if ngx.ctx.link_old_cookie then
    clear_old_cookie()
  end
  local header = ngx.var.http_cookie
  if not header or (not header:find(M.COOKIE, 1, true) and not header:find(M.OLD_COOKIE, 1, true)) then
    return
  end
  local kept = {}
  for part in header:gmatch("[^;]+") do
    local name = part:match("^%s*([^=]+)=")
    if name ~= M.COOKIE and name ~= M.OLD_COOKIE then
      kept[#kept + 1] = part:match("^%s*(.-)%s*$")
    end
  end
  if #kept == 0 then
    ngx.req.clear_header("Cookie")
  else
    ngx.req.set_header("Cookie", table.concat(kept, "; "))
  end
end

-- The read-only Dashboard API calls a viewer of one dashboard makes (packages/client/src/shared/api.ts).
local VIEWER_API = { "^/dashboard/api/config$", "^/dashboard/api/license$", "^/dashboard/api/me$",
  "^/dashboard/api/themes$", "^/dashboard/api/themes/[A-Za-z0-9_-]+$", "^/dashboard/api/assets$",
  "^/dashboard/api/assets/[A-Za-z0-9_-]+$" }

-- Whether a link session for `dashboard` may make this request on /dashboard: GET or HEAD of the
-- dashboard's page, the client's files, or a viewer's API call. nil and a reason otherwise.
function M.allows_web(dashboard)
  local method = ngx.req.get_method()
  if method ~= "GET" and method ~= "HEAD" then
    return nil, "a dashboard link only views its dashboard"
  end
  local uri = ngx.var.uri
  local page = uri:match("^/dashboard/d/([A-Za-z0-9_-]+)/?$")
  if page then
    return page == dashboard or nil, "a dashboard link opens its own dashboard only"
  end
  local api = uri:match("^/dashboard/api/dashboards/([^/]+)$")
  if api then
    return api == dashboard or nil, "a dashboard link opens its own dashboard only"
  end
  if uri:find("^/dashboard/api/") then
    for _, pattern in ipairs(VIEWER_API) do
      if uri:find(pattern) then
        return true
      end
    end
    return nil, "a dashboard link only views its dashboard"
  end
  -- the client's files (scripts, styles, fonts, images); the list page is not one
  if uri == "/dashboard" or uri == "/dashboard/" then
    return nil, "a dashboard link opens its own dashboard only"
  end
  return true
end

local function request_body()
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

local function unescape(text)
  return (text:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", "\""):gsub("&apos;", "'"):gsub("&amp;", "&"))
end

-- Whether a link session may send this XML/A request: Discover, or an Execute of a query.
-- nil and a reason otherwise.
function M.allows_xmla()
  if ngx.req.get_method() ~= "POST" then
    return true  -- nothing XML/A runs
  end
  local body = request_body()
  if not body then
    return nil, "no request body"
  end
  -- the first element of the SOAP body
  local command = body:match("<[%w_%-%.]*:?Body%f[^%w_][^>]*>%s*<([%w_%-%.]*:?[%w_]+)")
  if not command then
    return nil, "not an XML/A request"
  end
  command = command:gsub("^[%w_%-%.]*:", "")
  if command == "Discover" then
    return true
  end
  if command ~= "Execute" then
    return nil, "a dashboard link only reads (" .. command .. ")"
  end
  local statement = body:match("<[%w_%-%.]*:?Statement[^>]*>(.-)</[%w_%-%.]*:?Statement>")
  if not statement then
    return true  -- an empty Execute (a client opening its session)
  end
  if statement:find("<!%[CDATA%[") then
    statement = statement:gsub("<!%[CDATA%[(.-)%]%]>", "%1")
  else
    statement = unescape(statement)
  end
  -- without comments, then the first word
  local text = statement:gsub("/%*.-%*/", " "):gsub("%-%-[^\n]*", " "):gsub("//[^\n]*", " ")
  local first = (text:match("^%s*(%a+)") or ""):upper()
  if first == "" then
    return true
  end
  if first == "SELECT" or first == "WITH" or first == "EVALUATE" or first == "DEFINE" then
    return true
  end
  return nil, "a dashboard link only reads (" .. first .. ")"
end

-- The address without the token: the same path and every other parameter, for the redirect.
function M.address_without_token()
  M.strip()
  local args = ngx.var.args
  return ngx.var.uri .. ((args and args ~= "") and ("?" .. args) or "")
end

-- Returns claims and the token's expiry (epoch seconds); or nil and the reason, for the log only
-- (never sent to the client); or nil and "unavailable" (auth-tokens or Keycloak could not
-- answer: 503).
function M.verify(token)
  if not config.personal_tokens then
    return nil, "personal tokens are turned off (personal_tokens in identity.yml)"
  end
  if type(token) == "string" and token:find("^eml_") then
    return nil, "an XML/A link (eml_), which no longer works: the user needs a personal token"
  end
  if not pat.well_formed(token) then
    return nil, "malformed"
  end
  local claims, err, expires = pat.verify(token)
  if err == "unavailable" then
    return nil, "unavailable"
  end
  if not claims then
    return nil, "unknown, expired or revoked token, or its owner is disabled"
  end
  return claims, expires
end

return M
