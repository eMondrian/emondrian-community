-- The owner of a personal access token as Keycloak knows it now (mode broker): whether the user
-- still exists and is enabled, and its current groups. pat.lua asks at every use whose
-- verification is not cached (at most 30 s), so disabling a user, removing it from a group or
-- adding one reaches its personal tokens as fast as it reaches its logins.
--
-- Asked with the gateway's own service account (emondrian-gateway-lookup, realm-management's
-- view-users only), whose credentials auth-config writes into gateway.json (root only).

local http   = require("resty.http")
local cjson  = require("cjson.safe")
local config   = require("emondrian.config")
local identity = require("emondrian.identity")

-- Also called for a token in the address, whose request line holds it; ngx.log would add it
local raw_log = require("emondrian.log").out_of_request

local M = {}

local TOKEN_KEY = "owner-check:service-token"

local function request(url, options)
  local httpc = http.new()
  httpc:set_timeout(5000)
  return httpc:request_uri(url, options)
end

-- The service account's access token, cached until 30 s before it expires.
local function service_token()
  local cache = ngx.shared.basic_auth
  local token = cache:get(TOKEN_KEY)
  if token then
    return token
  end
  local check = config.owner_check
  local res, err = request(check.token_endpoint, {
    method  = "POST",
    headers = { ["Content-Type"] = "application/x-www-form-urlencoded" },
    body    = ngx.encode_args({ grant_type = "client_credentials", client_id = check.client_id,
                                client_secret = check.client_secret }),
  })
  local body = res and res.status == 200 and cjson.decode(res.body)
  if type(body) ~= "table" or type(body.access_token) ~= "string" then
    raw_log(ngx.ERR, "owner check: no service token from Keycloak (" .. tostring(err or (res and ("HTTP " .. res.status)) or "?") .. ")")
    return nil
  end
  local ttl = (tonumber(body.expires_in) or 60) - 30
  if ttl > 0 then
    cache:set(TOKEN_KEY, body.access_token, ttl)
  end
  return body.access_token
end

local function get(url, token)
  local res, err = request(url, { method = "GET", headers = { Authorization = "Bearer " .. token } })
  if not res then
    return nil, err
  end
  if res.status ~= 200 then
    return nil, "HTTP " .. res.status
  end
  return cjson.decode(res.body)
end

-- One user of the realm whose user name (or, with by = "email", e-mail address) is `name`,
-- compared without case; or nil and "gone" (none, several, or disabled); or nil and
-- "unavailable".
local function lookup(token, name, by)
  local check = config.owner_check
  local query = by == "upn" and { q = "upn:" .. name } or { [by] = name }
  query.exact = "true"
  query.briefRepresentation = "false"
  local users, err = get(check.users .. "?" .. ngx.encode_args(query), token)
  if type(users) ~= "table" then
    raw_log(ngx.ERR, "owner check: user lookup failed (" .. tostring(err or "?") .. ")")
    return nil, "unavailable"
  end
  local found
  for _, u in ipairs(users) do
    local value = u.username
    if by == "email" then
      value = u.email
    elseif by == "upn" then
      local attributes = type(u.attributes) == "table" and u.attributes or {}
      value = type(attributes.upn) == "table" and attributes.upn[1] or attributes.upn
    end
    if type(value) == "string" and value:lower() == name:lower() then
      if found then
        return nil, "gone"  -- two accounts with this e-mail: nobody can tell which one is meant
      end
      found = u
    end
  end
  if not found or found.enabled == false then
    return nil, "gone"
  end
  return found
end

-- The groups of a found user: Keycloak group paths, then the providers' groups.
local function groups_of(token, found)
  local check = config.owner_check
  local groups, err = get(check.users .. "/" .. found.id .. "/groups?" .. ngx.encode_args({ briefRepresentation = "true",
                                                                                            max = "1000" }), token)
  if type(groups) ~= "table" then
    raw_log(ngx.ERR, "owner check: group lookup failed (" .. tostring(err or "?") .. ")")
    return nil, "unavailable"
  end
  local paths = {}
  for _, g in ipairs(groups) do
    if type(g.path) == "string" then
      paths[#paths + 1] = g.path
    end
  end
  -- Groups of the external identity providers, which their mappers keep in the attributes
  -- groups_from_<source> (forwarded as /<source>/<group>, like at login). Keycloak updates a
  -- provider's attribute only when the user logs in through that provider again.
  local attributes = type(found.attributes) == "table" and found.attributes or {}
  local external = {}
  for name, values in pairs(attributes) do
    local source = type(name) == "string" and name:match("^groups_from_(.+)$")
    if source then
      external[source] = values
    end
  end
  for _, group in ipairs(identity.external_groups(external)) do
    paths[#paths + 1] = group
  end
  return paths
end

-- Returns the user's current groups (Keycloak group paths, then the providers' groups);
-- or nil and "gone" (no such user, or disabled); or nil and "unavailable" (Keycloak could not be
-- asked), which the caller refuses too.
function M.current(user)
  local token = service_token()
  if not token then
    return nil, "unavailable"
  end
  local found, reason = lookup(token, user, "username")
  if not found then
    return nil, reason
  end
  return groups_of(token, found)
end

-- The account an EffectiveUserName names (effective_user.lua): by user name, else by Active
-- Directory's user principal name (attribute upn), else by e-mail address. Power BI sends the
-- user principal name, ivan@corp.com, of a directory account named ivan. Returns the account's user name and groups; or nil and "gone"
-- or "unavailable", as above.
function M.find(name)
  local token = service_token()
  if not token then
    return nil, "unavailable"
  end
  local found, reason = lookup(token, name, "username")
  if name:find("@", 1, true) then
    -- An Active Directory account by its user principal name, then any account by its e-mail
    for _, by in ipairs({ "upn", "email" }) do
      if found or reason ~= "gone" then
        break
      end
      found, reason = lookup(token, name, by)
    end
  end
  if not found then
    return nil, reason
  end
  local groups
  groups, reason = groups_of(token, found)
  if not groups then
    return nil, reason
  end
  return found.username, groups
end

return M
