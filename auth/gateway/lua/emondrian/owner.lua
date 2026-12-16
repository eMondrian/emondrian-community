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

-- A service account's access token (config.owner_check, or config.viewer_create with its own
-- key), cached until 30 s before it expires.
local function service_token(check, key)
  check = check or config.owner_check
  key = key or TOKEN_KEY
  local cache = ngx.shared.basic_auth
  local token = cache:get(key)
  if token then
    return token
  end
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
    cache:set(key, body.access_token, ttl)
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
-- compared without case; or nil and "missing" (none), "gone" (several, or disabled) or
-- "unavailable". Callers other than find() treat every reason but "unavailable" alike.
local function lookup(token, name, by)
  local check = config.owner_check
  local query = { [by] = name }
  query.exact = "true"
  query.briefRepresentation = "false"
  local users, err = get(check.users .. "?" .. ngx.encode_args(query), token)
  if type(users) ~= "table" then
    raw_log(ngx.ERR, "owner check: user lookup failed (" .. tostring(err or "?") .. ")")
    return nil, "unavailable"
  end
  local found
  for _, u in ipairs(users) do
    local value = by == "email" and u.email or u.username
    if type(value) == "string" and value:lower() == name:lower() then
      if found then
        return nil, "gone"  -- two accounts with this e-mail: nobody can tell which one is meant
      end
      found = u
    end
  end
  if not found then
    return nil, "missing"
  end
  if found.enabled == false then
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
  -- Groups of an external identity provider, which its mappers keep in the attribute
  -- external_groups (forwarded as top-level paths, like at login). Keycloak updates the attribute
  -- only when the user logs in through the provider again.
  local attributes = type(found.attributes) == "table" and found.attributes or {}
  for _, group in ipairs(identity.external_groups(attributes.external_groups_source, attributes.external_groups)) do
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

-- The account an EffectiveUserName names (effective_user.lua): by user name, else by e-mail
-- address. Power BI sends the viewer's user principal name, ivan@corp.com: name the account so,
-- or give it that e-mail. Returns the account's user name and groups; or nil and "missing",
-- "gone" or "unavailable", as above.
function M.find(name)
  local token = service_token()
  if not token then
    return nil, "unavailable"
  end
  local found, reason = lookup(token, name, "username")
  if not found and reason == "missing" and name:find("@", 1, true) then
    -- An account whose user name is not the user principal name Power BI sends, by its e-mail
    found, reason = lookup(token, name, "email")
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

-- Creates the account of a report viewer that EffectiveUserName names and Keycloak does not know
-- (power_bi_gateway.create_viewers): user name and e-mail = the name, no groups (so the viewer
-- gets default_groups until an administrator gives others), no password, marked created_by
-- power_bi_gateway. With its own service account (config.viewer_create: manage-users). Returns
-- true, or nil and "unavailable"; an account that appeared meanwhile counts as created.
function M.create(name)
  local create = config.viewer_create
  if not create then
    return nil, "unavailable"
  end
  local token = service_token(create, "viewer-create:service-token")
  if not token then
    return nil, "unavailable"
  end
  local res, err = request(create.users, {
    method  = "POST",
    headers = { Authorization = "Bearer " .. token, ["Content-Type"] = "application/json" },
    body    = cjson.encode({ username = name:lower(), email = name:lower(), emailVerified = false,
                             enabled = true, attributes = { created_by = { "power_bi_gateway" } } }),
  })
  if res and (res.status == 201 or res.status == 409) then
    return true
  end
  raw_log(ngx.ERR, "viewer account " .. identity.one_line(name) .. " not created ("
          .. tostring(err or (res and ("HTTP " .. res.status .. " " .. (res.body or ""):sub(1, 200))) or "?") .. ")")
  return nil, "unavailable"
end

return M
