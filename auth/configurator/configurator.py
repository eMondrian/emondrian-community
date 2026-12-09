"""Applies auth/identity.yml to Keycloak and to the auth gateway.

    configurator.py apply          make Keycloak match identity.yml, write the gateway's config
    configurator.py check [USER]   test every source; with USER, look the user up and show the
                                   groups the gateway would forward

`apply` is idempotent: it creates or updates what identity.yml describes and removes LDAP
sources and identity providers (with their mappers) that identity.yml no longer lists.
identity.yml is the source of truth for the realm's user federation and identity providers;
the rest of the realm comes from realm-emondrian.json.

Environment: KEYCLOAK_URL, KEYCLOAK_REALM, KEYCLOAK_ADMIN_USER, KEYCLOAK_ADMIN_PASSWORD,
PUBLIC_URL, IDENTITY_FILE (default /config/identity.yml), SECRETS_DIR (default /secrets),
GATEWAY_CONFIG (default /generated/gateway.json).
"""
import glob
import ipaddress
import json
import os
import re
import ssl
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

import yaml

from presets import LDAP_PRESETS, OIDC_PRESETS, PROXY_PRESETS, SAML_PRESETS

KEYCLOAK_URL = os.environ.get("KEYCLOAK_URL", "http://keycloak:8080/auth").rstrip("/")
REALM = os.environ.get("KEYCLOAK_REALM", "emondrian")
PUBLIC_URL = os.environ.get("PUBLIC_URL", "").rstrip("/")
IDENTITY_FILE = os.environ.get("IDENTITY_FILE", "/config/identity.yml")
SECRETS_DIR = os.environ.get("SECRETS_DIR", "/secrets")
GATEWAY_CONFIG = os.environ.get("GATEWAY_CONFIG", "/generated/gateway.json")

USER_STORAGE = "org.keycloak.storage.UserStorageProvider"
LDAP_MAPPER = "org.keycloak.storage.ldap.mappers.LDAPStorageMapper"
# local: users kept in Keycloak itself (quick start, small installations); the only source whose
# users Keycloak stores
SOURCE_TYPES = ("ldap", "oidc", "saml", "local")
# broker: Keycloak authenticates against the sources; oidc-direct: the gateway is a client of the
# customer's OpenID provider itself; trusted-proxy: the customer's SSO proxy in front of the gateway
# has authenticated the user. The last two need no Keycloak.
MODES = ("broker", "oidc-direct", "trusted-proxy")
TRUSTSTORE_DIR = os.environ.get("TRUSTSTORE_DIR", "/truststore")
# Groups an external identity provider sends: its groups mapper keeps them, at every login through
# it, in the user attribute groups_from_<source> (one per provider, so that a login through one
# provider never removes the groups another sent); the `emondrian` client scope puts each into
# tokens as external_groups.<source> (a JSON object, source -> groups), which the gateway forwards
# as /<source>/<group>: a provider can never name a Keycloak group
PROVIDER_GROUPS_PREFIX = "groups_from_"
# Active Directory's userPrincipalName, read into this user attribute (admin-only)
UPN_ATTRIBUTE = "upn"
EXTERNAL_GROUPS = "external_groups"
# Before 2026.12: one attribute for every provider, labelled with the provider of the last login
LEGACY_GROUP_ATTRIBUTES = ("external_groups", "external_groups_source")
# First-login flows of external providers, copies of Keycloak's "first broker login":
# - the person reviews the name and e-mail the provider sent and may change them, e.g. to the
#   e-mail of the eMondrian account they have already (user@consenso.com for a login with
#   user@gmail.com);
# - an account with that e-mail or user name exists: the person confirms linking it and proves it is
#   theirs, by the link in an e-mail to the account's address (smtp in identity.yml) or by logging
#   in to it (its password, or a provider already linked to it); nothing skips that;
# - no such account: created (FLOW_SIGNUP, allow_signup: true on trusted providers only) or refused
#   (FLOW_LINK_ONLY).
FIRST_BROKER_LOGIN = "first broker login"
FLOW_SIGNUP = "emondrian first login sign-up"
FLOW_LINK_ONLY = "emondrian first login link only"
# The flows of 2026.11 (no account was ever created), removed once no provider uses them
OLD_FLOWS = ("emondrian link existing user", "emondrian existing links only")
# Shown by FLOW_LINK_ONLY when no account has the e-mail or user name the person entered: Keycloak's
# message federatedIdentityUnavailableMessage ({0} the user name, {1} the provider), replaced in
# the realm's English texts
DENY_MESSAGE_KEY = "federatedIdentityUnavailableMessage"
DENY_MESSAGE = ("There is no eMondrian account with the e-mail address or user name you entered."
                " Sign in again through {1} and enter, on the page that follows, the e-mail address"
                " of the eMondrian account you have: you can then link this sign-in to it. Without an"
                " account, ask the administrator of eMondrian for one.")


class ConfigError(Exception):
    pass


def log(message):
    print(message, flush=True)


# --- Keycloak admin API ------------------------------------------------------------------------

class Keycloak:
    def __init__(self):
        self.token = None
        self.token_expires = 0

    def _login(self):
        body = urllib.parse.urlencode({
            "grant_type": "password", "client_id": "admin-cli",
            "username": os.environ["KEYCLOAK_ADMIN_USER"],
            "password": os.environ["KEYCLOAK_ADMIN_PASSWORD"],
        }).encode()
        req = urllib.request.Request(f"{KEYCLOAK_URL}/realms/master/protocol/openid-connect/token", body)
        with urllib.request.urlopen(req, timeout=30) as r:
            data = json.load(r)
        self.token = data["access_token"]
        self.token_expires = time.time() + data.get("expires_in", 60) - 10

    def wait(self, seconds=300):
        deadline = time.time() + seconds
        while True:
            try:
                self._login()
                return
            except (urllib.error.URLError, ConnectionError, KeyError) as e:
                if time.time() > deadline:
                    raise ConfigError(f"Keycloak at {KEYCLOAK_URL} is not reachable: {e}")
                time.sleep(3)

    def call(self, method, path, body=None, query=None, text=False):
        """text: body is sent as text/plain (e.g. a realm's localization text), not as JSON."""
        if time.time() > self.token_expires:
            self._login()
        url = f"{KEYCLOAK_URL}/admin/realms/{REALM}{path}"
        if query:
            url += "?" + urllib.parse.urlencode(query)
        if text:
            data = body.encode()
        else:
            data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(url, data, method=method, headers={
            "Authorization": f"Bearer {self.token}",
            "Content-Type": "text/plain; charset=utf-8" if text else "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                raw = r.read()
                if r.status == 201 and not raw:
                    return r.headers.get("Location", "").rsplit("/", 1)[-1]
                return json.loads(raw) if raw else None
        except urllib.error.HTTPError as e:
            detail = e.read().decode("utf-8", "replace")[:500]
            raise ConfigError(f"Keycloak {method} {path}: HTTP {e.code} {detail}") from None


# --- identity.yml ------------------------------------------------------------------------------

def load_identity():
    try:
        with open(IDENTITY_FILE) as f:
            identity = yaml.safe_load(f) or {}
    except FileNotFoundError:
        raise ConfigError(f"{IDENTITY_FILE} not found; copy auth/identity.example.yml to auth/identity.yml")
    identity.setdefault("mode", "broker")
    if identity["mode"] not in MODES:
        raise ConfigError(f"identity.yml: mode '{identity['mode']}' is not supported (supported: {', '.join(MODES)})")
    if identity["mode"] == "trusted-proxy":
        if identity.get("sources"):
            raise ConfigError("identity.yml: mode trusted-proxy takes no sources: the proxy has authenticated the user")
        if not isinstance(identity.get("trusted_proxy"), dict):
            raise ConfigError("identity.yml: mode trusted-proxy needs a trusted_proxy section")
        identity["sources"] = []
        return identity
    if not isinstance(identity.get("sources"), list) or not identity["sources"]:
        raise ConfigError("identity.yml: 'sources' must list at least one source")
    names = [s.get("name") for s in identity["sources"]]
    if any(not n for n in names) or len(set(names)) != len(names):
        raise ConfigError("identity.yml: every source needs a unique 'name'")
    for source in identity["sources"]:
        if source.get("type") == "local" and identity.get("mode", "broker") != "broker":
            raise ConfigError(f"source {source['name']}: type local needs mode: broker")
        if source.get("type") not in SOURCE_TYPES:
            raise ConfigError(f"source {source['name']}: type '{source.get('type')}' is not supported "
                              f"(supported: {', '.join(SOURCE_TYPES)})")
        if not all(c.isalnum() or c in "-_" for c in source["name"]):
            raise ConfigError(f"source {source['name']}: use letters, digits, - and _ in the name")
    default = (identity.get("login") or {}).get("default_source")
    if default and default not in [s["name"] for s in identity["sources"] if s["type"] != "ldap"]:
        raise ConfigError(f"login.default_source: '{default}' is not an oidc or saml source")
    if len([s for s in identity["sources"] if s["type"] == "local"]) > 1:
        raise ConfigError("identity.yml: at most one source of type local")
    if identity["mode"] == "oidc-direct":
        if len(identity["sources"]) != 1 or identity["sources"][0]["type"] != "oidc":
            raise ConfigError("identity.yml: mode oidc-direct takes exactly one source, of type oidc "
                              "(several sources or LDAP/SAML need mode: broker)")
        if default:
            raise ConfigError("identity.yml: login.default_source is for mode: broker")
    return identity


def sources_of(identity, *types):
    return [s for s in identity["sources"] if s["type"] in types]


def read_secret(source, key):
    name = source.get(key)
    if not name:
        raise ConfigError(f"source {source['name']}: '{key}' is required")
    path = os.path.join(SECRETS_DIR, name)
    try:
        with open(path, encoding="utf-8") as f:
            value = f.read().rstrip("\r\n")
    except OSError as e:
        raise ConfigError(f"source {source['name']}: cannot read {key} '{name}' in the secrets "
                          f"directory: {e.strerror}") from None
    if not value:
        raise ConfigError(f"source {source['name']}: {key} '{name}' is empty")
    return value


# --- LDAP sources ------------------------------------------------------------------------------

def ldap_settings(source):
    preset_name = source.get("preset", "active-directory")
    if preset_name not in LDAP_PRESETS:
        raise ConfigError(f"source {source['name']}: unknown preset '{preset_name}' "
                          f"(known: {', '.join(LDAP_PRESETS)})")
    settings = dict(LDAP_PRESETS[preset_name])
    settings.update(source.get("attributes") or {})
    for key in ("url", "bind_dn", "users_dn"):
        if not source.get(key):
            raise ConfigError(f"source {source['name']}: '{key}' is required")
    return settings


def user_filter(source, s):
    """Who may log in: the preset's base filter, membership in allowed_groups, and user_filter."""
    parts = [s["base_user_filter"]]
    allowed = source.get("allowed_groups") or []
    if allowed:
        if not source.get("groups_dn"):
            raise ConfigError(f"source {source['name']}: allowed_groups needs groups_dn")
        members = "".join(s["member_of_filter"].format(dn=f"{s['group_rdn']}={g},{source['groups_dn']}")
                          for g in allowed)
        parts.append(f"(|{members})" if len(allowed) > 1 else members)
    if source.get("user_filter"):
        parts.append(source["user_filter"])
    return parts[0] if len(parts) == 1 else "(&" + "".join(parts) + ")"


def ldap_component(source, s, realm_id, kerberos=None):
    def one(value):
        # Keycloak component config: lists of strings, booleans as "true"/"false"
        return [str(value).lower() if isinstance(value, bool) else str(value)]
    config = {
        "enabled": one(source.get("enabled", True)),
        "priority": one(source.get("priority", 0)),
        "vendor": one(s["vendor"]),
        "connectionUrl": one(source["url"]),
        "useTruststoreSpi": one("always"),
        "startTls": one(source.get("start_tls", False)),
        "connectionPooling": one(True),
        "connectionTimeout": one(source.get("connection_timeout_ms", 5000)),
        "readTimeout": one(source.get("read_timeout_ms", 10000)),
        "authType": one("simple"),
        "bindDn": one(source["bind_dn"]),
        "bindCredential": one(read_secret(source, "bind_password_file")),
        "usersDn": one(source["users_dn"]),
        "searchScope": one(2),
        "customUserSearchFilter": one(user_filter(source, s)),
        "userObjectClasses": one(s["user_object_classes"]),
        "usernameLDAPAttribute": one(s["username_attribute"]),
        "rdnLDAPAttribute": one(s["rdn_attribute"]),
        "uuidLDAPAttribute": one(s["uuid_attribute"]),
        "krbPrincipalAttribute": one(""),
        "pagination": one(True),
        # A user is copied into Keycloak at their first login (or lookup), one at a time, never in
        # bulk (no periodic sync): Keycloak then holds every account, so that a login through an
        # external provider can be linked to it. The directory stays the source of the password,
        # the account's state and the groups (read-only, read again at every login).
        "importEnabled": one(True),
        "editMode": one("READ_ONLY"),
        "syncRegistrations": one(False),
        "trustEmail": one(False),
        "validatePasswordPolicy": one(False),
        "allowKerberosAuthentication": one(False),
        "useKerberosForPasswordAuthentication": one(False),
        "cachePolicy": one("DEFAULT"),
        "batchSizeForSync": one(1000),
        "fullSyncPeriod": one(-1),
        "changedSyncPeriod": one(-1),
    }
    if kerberos and kerberos["source"] == source["name"] and kerberos["browser"]:
        # Browser login with the Windows session (SPNEGO) on Keycloak's login page
        config.update({
            "allowKerberosAuthentication": one(True),
            "kerberosRealm": one(kerberos["kerberos_realm"]),
            "serverPrincipal": one(kerberos["service_principal"]),
            "keyTab": one(f"/opt/keycloak/conf/kerberos/{kerberos['keytab_file']}"),
        })
    return {"name": source["name"], "providerId": "ldap", "providerType": USER_STORAGE,
            "parentId": realm_id, "config": config}


def ldap_mappers(source, s):
    def attribute(name, ldap_attribute, model_attribute, mandatory=False, always_read=True):
        return {"name": name, "providerId": "user-attribute-ldap-mapper", "config": {
            "ldap.attribute": [ldap_attribute], "user.model.attribute": [model_attribute],
            "read.only": ["true"], "always.read.value.from.ldap": [str(always_read).lower()],
            "is.mandatory.in.ldap": [str(mandatory).lower()]}}

    mappers = [
        attribute("username", s["username_attribute"], "username", mandatory=True, always_read=False),
        attribute("first name", s["first_name_attribute"], "firstName"),
        attribute("last name", s["last_name_attribute"], "lastName"),
        attribute("email", s["email_attribute"], "email"),
    ]
    if s["vendor"] == "ad" and s["username_attribute"] != "userPrincipalName":
        # The user principal name (ivan@corp.com), which Power BI names a report viewer by
        # (EffectiveUserName): the gateway finds the account by it (owner.lua)
        # Stored when the account is copied (not read from the directory each time), so that
        # Keycloak's search by attribute finds it
        mappers.append(attribute("user principal name", "userPrincipalName", UPN_ATTRIBUTE, always_read=False))
    if s["account_controls_mapper"]:
        mappers.append({"name": "account controls", "providerId": "msad-user-account-control-mapper",
                        "config": {}})
    if source.get("groups_dn"):
        mappers.append({"name": "groups", "providerId": "group-ldap-mapper", "config": {
            "mode": ["READ_ONLY"],
            "groups.dn": [source["groups_dn"]],
            "groups.path": ["/"],
            "group.name.ldap.attribute": [s["group_name_attribute"]],
            "group.object.classes": [s["group_object_classes"]],
            "groups.ldap.filter": [source.get("groups_filter", "")],
            "preserve.group.inheritance": ["false"],
            "ignore.missing.groups": ["false"],
            "membership.ldap.attribute": [s["membership_attribute"]],
            "membership.attribute.type": [s["membership_attribute_type"]],
            "membership.user.ldap.attribute": [s["username_attribute"]],
            "memberof.ldap.attribute": ["memberOf"],
            "user.roles.retrieve.strategy": [s["groups_strategy"]],
            "mapped.group.attributes": [""],
            "drop.non.existing.groups.during.sync": ["false"],
        }})
    return mappers


def upsert_children(kc, parent_id, desired):
    """Makes the mappers of an LDAP provider exactly `desired` (matched by name)."""
    existing = {c["name"]: c for c in kc.call("GET", "/components", query={"parent": parent_id})}
    for mapper in desired:
        body = dict(mapper, parentId=parent_id, providerType=LDAP_MAPPER)
        current = existing.pop(mapper["name"], None)
        if current is None:
            kc.call("POST", "/components", body)
        elif current["providerId"] != mapper["providerId"]:
            kc.call("DELETE", f"/components/{current['id']}")
            kc.call("POST", "/components", body)
        elif current.get("config") != body["config"]:
            kc.call("PUT", f"/components/{current['id']}", dict(body, id=current["id"]))
    for leftover in existing.values():
        kc.call("DELETE", f"/components/{leftover['id']}")


def apply_ldap_sources(kc, identity, realm_id):
    # Build every source first, so that a mistake in any of them (missing secret, unknown preset)
    # stops before Keycloak is changed at all
    desired = []
    for source in sources_of(identity, "ldap"):
        s = ldap_settings(source)
        desired.append((source, ldap_component(source, s, realm_id, kerberos_settings(identity)),
                        ldap_mappers(source, s)))

    existing = {c["name"]: c for c in kc.call("GET", "/components", query={"type": USER_STORAGE})
                if c["providerId"] == "ldap"}
    for source, component, mappers in desired:
        current = existing.pop(source["name"], None)
        if current is None:
            kc.call("POST", "/components", component)
            current = kc.call("GET", "/components", query={"type": USER_STORAGE, "name": source["name"]})[0]
            log(f"source {source['name']}: created ({source.get('preset', 'active-directory')})")
        else:
            kc.call("PUT", f"/components/{current['id']}", dict(component, id=current["id"]))
            log(f"source {source['name']}: updated ({source.get('preset', 'active-directory')})")
        upsert_children(kc, current["id"], mappers)
    for name, stale in existing.items():
        kc.call("DELETE", f"/components/{stale['id']}")
        log(f"source {name}: removed (no longer in identity.yml)")


# --- local users (Keycloak's own) ----------------------------------------------------------------

def local_user_password(source, user):
    if user.get("initial_password_file"):
        return read_secret({"name": f"{source['name']}/{user['username']}",
                            "initial_password_file": user["initial_password_file"]}, "initial_password_file")
    if user.get("initial_password") is not None:
        return str(user["initial_password"])
    raise ConfigError(f"source {source['name']}: user {user['username']} needs initial_password or initial_password_file")


def apply_local_users(kc, identity):
    """Creates the users listed in a local source when they do not exist yet, with a temporary
    password that must be changed at the first login, and their groups. Existing users are left
    alone: passwords, groups and further users are managed in Keycloak's admin console."""
    for source in sources_of(identity, "local"):
        users = source.get("users") or []
        groups = {g["name"]: g for g in kc.call("GET", "/groups", query={"briefRepresentation": "true", "max": "1000"})}
        wanted = {g for u in users for g in (u.get("groups") or [])} | set(source.get("groups") or [])
        for name in sorted(wanted - set(groups)):
            kc.call("POST", "/groups", {"name": name})
            log(f"source {source['name']}: group {name} created")
        groups = {g["name"]: g for g in kc.call("GET", "/groups", query={"briefRepresentation": "true", "max": "1000"})}
        # The password policy applies to passwords an administrator sets too; the initial ones
        # (temporary, changed at the first login) are exempt: lifted here, set again by
        # apply_password_policy right after
        pending = [u for u in users if u.get("username") and
                   not kc.call("GET", "/users", query={"username": u["username"], "exact": "true"})]
        if pending and kc.call("GET", "").get("passwordPolicy"):
            kc.call("PUT", "", {"passwordPolicy": ""})
        for user in users:
            name = user.get("username")
            if not name:
                raise ConfigError(f"source {source['name']}: every user needs a username")
            existing = kc.call("GET", "/users", query={"username": name, "exact": "true"})
            if existing:
                if existing[0].get("federationLink"):
                    raise ConfigError(f"source {source['name']}: user {name} already exists in another source")
                continue
            kc.call("POST", "/users", {
                "username": name, "enabled": True, "emailVerified": True,
                "firstName": user.get("first_name", ""), "lastName": user.get("last_name", ""),
                "email": user.get("email") or None,
                "requiredActions": ["UPDATE_PASSWORD"],
                "credentials": [{"type": "password", "value": local_user_password(source, user), "temporary": True}],
            })
            created = kc.call("GET", "/users", query={"username": name, "exact": "true"})[0]
            for group in user.get("groups") or []:
                kc.call("PUT", f"/users/{created['id']}/groups/{groups[group]['id']}")
            log(f"source {source['name']}: user {name} created (groups {', '.join(user.get('groups') or []) or '-'}); "
                f"the password must be changed at the first login")


# --- OIDC and SAML identity providers ----------------------------------------------------------

def broker_url(source):
    """What the customer registers at their identity provider for this source."""
    base = f"{PUBLIC_URL}/auth/realms/{REALM}/broker/{source['name']}/endpoint"
    return base if source["type"] == "oidc" else base + "/descriptor"


def preset_for(source, presets):
    name = source.get("preset", "generic")
    if name not in presets:
        raise ConfigError(f"source {source['name']}: unknown preset '{name}' (known: {', '.join(presets)})")
    return dict(presets[name])


def import_config(kc, source, provider_id, url):
    """Keycloak reads the provider's discovery document or SAML metadata itself."""
    try:
        return kc.call("POST", "/identity-provider/import-config", {"providerId": provider_id, "fromUrl": url})
    except ConfigError as e:
        raise ConfigError(f"source {source['name']}: Keycloak cannot read {url}: {e}") from None


def idp_common(source, config):
    config.update({
        # The provider's name and e-mail are taken at the account's creation only (IMPORT): a
        # login through a provider never changes an account it is linked to (user@consenso.com
        # stays user@consenso.com when it logs in with user@gmail.com; a directory account cannot
        # be changed at all). Only the groups mapper updates at every login (FORCE).
        "syncMode": "IMPORT",
        # Every user is kept in Keycloak: never a transient user
        "doNotStoreUsers": "false",
        "hideOnLoginPage": str(source.get("hidden", False)).lower(),
        "guiOrder": str(source.get("priority", 0)),
    })
    return {
        "alias": source["name"],
        "displayName": source.get("display_name", source["name"]),
        "providerId": source["type"],
        "enabled": bool(source.get("enabled", True)),
        # A trusted OIDC provider's e-mail is taken as verified on the accounts it creates (Keycloak
        # 26 uses it for nothing else: linking an existing account is always proven)
        "trustEmail": bool(source.get("link_by_email", False)),
        "storeToken": False,
        "linkOnly": False,
        "firstBrokerLoginFlowAlias": FLOW_SIGNUP if source.get("allow_signup", False) else FLOW_LINK_ONLY,
        "config": {k: str(v) for k, v in config.items() if v is not None},
    }


def groups_attribute(source):
    """The user attribute in which this provider's groups mapper keeps its groups."""
    return PROVIDER_GROUPS_PREFIX + source["name"]


def check_provider_options(source):
    for key in ("allow_signup", "link_by_email"):
        if key in source and not isinstance(source[key], bool):
            raise ConfigError(f"source {source['name']}: {key} must be true or false")


def flow_executions(kc, alias):
    return kc.call("GET", f"/authentication/flows/{urllib.parse.quote(alias, safe='')}/executions")


def copy_first_broker_login(kc, alias, description):
    kc.call("POST", f"/authentication/flows/{urllib.parse.quote(FIRST_BROKER_LOGIN, safe='')}/copy",
            {"newName": alias})
    flow = next(f for f in kc.call("GET", "/authentication/flows") if f["alias"] == alias)
    kc.call("PUT", f"/authentication/flows/{flow['id']}", dict(flow, description=description))


def set_requirement(kc, alias, execution, requirement):
    if execution.get("requirement") != requirement:
        kc.call("PUT", f"/authentication/flows/{urllib.parse.quote(alias, safe='')}/executions",
                dict(execution, requirement=requirement))


def ensure_first_login_flows(kc):
    """FLOW_SIGNUP and FLOW_LINK_ONLY, made once from Keycloak's own "first broker login" (see
    the constants); a flow that exists already is left as it is."""
    flows = {f["alias"] for f in kc.call("GET", "/authentication/flows")}
    for alias in (FLOW_SIGNUP, FLOW_LINK_ONLY):
        if alias in flows:
            continue
        signup = alias == FLOW_SIGNUP
        copy_first_broker_login(kc, alias, "eMondrian: review the profile, link an existing account"
                                + (" or create one" if signup else "; no new accounts"))
        for e in flow_executions(kc, alias):
            # Always show the name and e-mail the provider sent, so that the person can enter the
            # e-mail of the account they have already
            if e.get("providerId") == "idp-review-profile":
                kc.call("POST", f"/authentication/executions/{e['id']}/config", {
                    "alias": f"{alias} review profile", "config": {"update.profile.on.first.login": "on"}})
            # No second factor asked when the person proves the account by logging in to it: the
            # realm has none configured; Keycloak's own subflow stays as it is
        if not signup:
            # "User creation or linking": instead of creating an account, find the existing one
            # (by the e-mail or user name), then Keycloak's own handling of it; no account found:
            # the login is refused
            executions = flow_executions(kc, alias)
            creation = next(e for e in executions if e.get("authenticationFlow")
                            and e["displayName"].endswith("User creation or linking"))
            create = next(e for e in executions if e.get("providerId") == "idp-create-user-if-unique")
            kc.call("DELETE", f"/authentication/executions/{create['id']}")
            kc.call("POST", f"/authentication/flows/{urllib.parse.quote(creation['displayName'], safe='')}"
                    "/executions/execution", {"provider": "idp-detect-existing-broker-user"})
            detect = next(e for e in flow_executions(kc, alias)
                          if e.get("providerId") == "idp-detect-existing-broker-user")
            kc.call("POST", f"/authentication/executions/{detect['id']}/raise-priority")
            for e in flow_executions(kc, alias):
                if e["id"] == detect["id"] or (e.get("authenticationFlow")
                                               and e["displayName"].endswith("Handle Existing Account")):
                    set_requirement(kc, alias, e, "REQUIRED")
        log(f"authentication flow '{alias}' created")
    # The refusal of FLOW_LINK_ONLY says how to link instead of "contact your administrator"
    path = f"/localization/en/{DENY_MESSAGE_KEY}"
    try:
        current = kc.call("GET", "/localization/en").get(DENY_MESSAGE_KEY)
    except ConfigError:
        current = None
    if current != DENY_MESSAGE:
        kc.call("PUT", path, DENY_MESSAGE, text=True)


def oidc_provider(kc, source):
    p = preset_for(source, OIDC_PRESETS)
    for key in ("issuer", "client_id", "client_secret_file"):
        if not source.get(key):
            raise ConfigError(f"source {source['name']}: '{key}' is required")
    discovery = source.get("discovery_url") or source["issuer"].rstrip("/") + "/.well-known/openid-configuration"
    config = import_config(kc, source, "oidc", discovery)
    config.update({
        "clientId": source["client_id"],
        "clientSecret": read_secret(source, "client_secret_file"),
        "clientAuthMethod": "client_secret_post",
        "defaultScope": source.get("scopes", p["scopes"]),
        "validateSignature": "true",
        "useJwksUrl": "true",
        "pkceEnabled": "true",
        "pkceMethod": "S256",
        # Claims from the ID token only, for providers whose userinfo endpoint refuses our token
        "disableUserInfo": str(source.get("disable_userinfo", p.get("disable_userinfo", False))).lower(),
    })
    username_claim = source.get("username_claim", p["username_claim"])
    groups_claim = source.get("groups_claim", p["groups_claim"])
    mappers = [{"name": "username", "identityProviderMapper": "oidc-username-idp-mapper",
                "config": {"template": source.get("username_template", "${CLAIM." + username_claim + "}"),
                           "target": "LOCAL", "syncMode": "IMPORT"}}]
    if groups_claim:
        mappers.append({"name": "groups", "identityProviderMapper": "oidc-user-attribute-idp-mapper",
                        "config": {"claim": groups_claim, "user.attribute": groups_attribute(source),
                                   "syncMode": "FORCE"}})
    return idp_common(source, config), mappers


def saml_provider(kc, source):
    p = preset_for(source, SAML_PRESETS)
    if not source.get("metadata_url"):
        raise ConfigError(f"source {source['name']}: 'metadata_url' is required")
    config = import_config(kc, source, "saml", source["metadata_url"])
    username_attribute = source.get("username_attribute", p["username_attribute"])
    groups_attr = source.get("groups_attribute", p["groups_attribute"])
    config.update({
        # Keycloak's SAML entity ID towards the provider: the realm URL
        "entityId": f"{PUBLIC_URL}/auth/realms/{REALM}",
        "nameIDPolicyFormat": "urn:oasis:names:tc:SAML:1.1:nameid-format:unspecified",
        "principalType": "ATTRIBUTE" if username_attribute else "SUBJECT",
        "principalAttribute": username_attribute or "",
        "postBindingAuthnRequest": "true",
        "postBindingResponse": "true",
        "postBindingLogout": "true",
        "validateSignature": "true",
        "wantAssertionsSigned": str(source.get("want_assertions_signed", True)).lower(),
        "wantAuthnRequestsSigned": "false",
        # Seconds of clock difference tolerated. AD FS sets NotBefore to the very moment it issues
        # the assertion, so with Keycloak's default of 0 a clock a few milliseconds behind refuses it.
        "allowedClockSkew": str(source.get("allowed_clock_skew", 30)),
    })
    username = source.get("username_template",
                          "${ATTRIBUTE." + username_attribute + "}" if username_attribute else "${NAMEID}")
    mappers = [{"name": "username", "identityProviderMapper": "saml-username-idp-mapper",
                "config": {"template": username, "target": "LOCAL", "syncMode": "IMPORT"}}]
    if groups_attr:
        mappers.append({"name": "groups", "identityProviderMapper": "saml-user-attribute-idp-mapper",
                        "config": {"attribute.name": groups_attr, "user.attribute": groups_attribute(source),
                                   "syncMode": "FORCE"}})
    return idp_common(source, config), mappers


def apply_identity_providers(kc, identity):
    desired = []
    if sources_of(identity, "oidc", "saml"):
        ensure_first_login_flows(kc)
    for source in sources_of(identity, "oidc", "saml"):
        check_provider_options(source)
        if "store_users" in source:
            log(f"WARNING source {source['name']}: store_users is not used any more: allow_signup: true lets a"
                " trusted provider create accounts, otherwise a person links the login to an account they have")
        build = oidc_provider if source["type"] == "oidc" else saml_provider
        desired.append((source, *build(kc, source)))

    existing = {p["alias"]: p for p in kc.call("GET", "/identity-provider/instances")}
    for source, provider, mappers in desired:
        alias = source["name"]
        if alias in existing:
            kc.call("PUT", f"/identity-provider/instances/{alias}", dict(provider, internalId=existing.pop(alias)["internalId"]))
            log(f"source {alias}: updated ({source['type']}, {source.get('preset', 'generic')})")
        else:
            kc.call("POST", "/identity-provider/instances", provider)
            log(f"source {alias}: created ({source['type']}, {source.get('preset', 'generic')})")
        current = {m["name"]: m for m in kc.call("GET", f"/identity-provider/instances/{alias}/mappers")}
        for mapper in mappers:
            body = dict(mapper, identityProviderAlias=alias)
            old = current.pop(mapper["name"], None)
            if old is None:
                kc.call("POST", f"/identity-provider/instances/{alias}/mappers", body)
            else:
                kc.call("PUT", f"/identity-provider/instances/{alias}/mappers/{old['id']}", dict(body, id=old["id"]))
        for leftover in current.values():
            kc.call("DELETE", f"/identity-provider/instances/{alias}/mappers/{leftover['id']}")
        log(f"source {alias}: first login {'creates an account' if source.get('allow_signup') else 'links to an existing account only'}"
            f"{', its e-mail taken as verified' if source.get('link_by_email') else ''}")
        log(f"source {alias}: register at the provider: {broker_url(source)}")
    for alias in existing:
        kc.call("DELETE", f"/identity-provider/instances/{alias}")
        log(f"source {alias}: removed (no longer in identity.yml)")
    # The flows of 2026.11, now that no provider uses them
    for flow in kc.call("GET", "/authentication/flows"):
        if flow["alias"] in OLD_FLOWS:
            kc.call("DELETE", f"/authentication/flows/{flow['id']}")
            log(f"authentication flow '{flow['alias']}' removed (replaced by the review-and-link flows)")


def apply_email_uniqueness(kc, identity):
    """With external providers, an e-mail address names one account: a person links a provider's
    login to their account by entering its e-mail, and Keycloak finds the account by it. Without
    them duplicates stay allowed (directory accounts that share a mailbox)."""
    unique = bool(sources_of(identity, "oidc", "saml"))
    realm = kc.call("GET", "")
    if realm.get("duplicateEmailsAllowed") == (not unique):
        return
    kc.call("PUT", "", {"duplicateEmailsAllowed": not unique})
    if unique:
        log("realm: e-mail addresses are unique (external providers link to an account by its e-mail);"
            " a second account with an e-mail already in use cannot be created or log in")
    else:
        log("realm: e-mail addresses may repeat (no external provider)")


def ensure_user_profile(kc, identity):
    """Users of external providers often come without e-mail or names: make those optional, and
    declare groups_from_<source> for every provider, which only administrators (and the
    provider's mappers) may set, so that nobody can add groups to themselves in the account
    console. Attributes of providers no longer in identity.yml, and those of before 2026.12, are
    no longer declared: their values stay in the database but reach no token."""
    profile = kc.call("GET", "/users/profile")
    changed = False
    for attribute in profile["attributes"]:
        if attribute["name"] in ("email", "firstName", "lastName") and attribute.get("required"):
            attribute.pop("required")
            changed = True
    if not any(a["name"] == UPN_ATTRIBUTE for a in profile["attributes"]):
        profile["attributes"].append({"name": UPN_ATTRIBUTE, "displayName": "User principal name (Active Directory)",
                                      "permissions": {"view": ["admin"], "edit": ["admin"]}})
        changed = True
    wanted = {groups_attribute(s): s["name"] for s in sources_of(identity, "oidc", "saml")}
    kept = []
    for attribute in profile["attributes"]:
        name = attribute["name"]
        if name in LEGACY_GROUP_ATTRIBUTES or (name.startswith(PROVIDER_GROUPS_PREFIX) and name not in wanted):
            changed = True
            continue
        kept.append(attribute)
    profile["attributes"] = kept
    for name, source in wanted.items():
        if not any(a["name"] == name for a in kept):
            kept.append({"name": name, "displayName": f"Groups from {source}", "multivalued": True,
                         "permissions": {"view": ["admin"], "edit": ["admin"]}})
            changed = True
    if changed:
        kc.call("PUT", "/users/profile", profile)
        log("user profile: e-mail and names optional, the providers' groups admin-only")


def ensure_external_groups_claim(kc, identity):
    """Puts every provider's groups into the tokens of every client, through the `emondrian`
    scope: the claim external_groups.<source> (Keycloak nests a dotted claim name), from the
    attribute groups_from_<source>. Mappers of providers no longer in identity.yml and those of
    before 2026.12 are removed."""
    scope = next((s for s in kc.call("GET", "/client-scopes") if s["name"] == "emondrian"), None)
    if scope is None:
        raise ConfigError("client scope 'emondrian' missing; run auth/scripts/reimport-realm.sh")
    path = f"/client-scopes/{scope['id']}/protocol-mappers/models"
    desired = {}
    for source in sources_of(identity, "oidc", "saml"):
        name = f"groups from {source['name']}"
        desired[name] = {"name": name, "protocol": "openid-connect",
                         "protocolMapper": "oidc-usermodel-attribute-mapper", "config": {
                             "user.attribute": groups_attribute(source),
                             "claim.name": f"{EXTERNAL_GROUPS}.{source['name']}", "multivalued": "true",
                             "aggregate.attrs": "false", "jsonType.label": "String", "id.token.claim": "true",
                             "access.token.claim": "true", "userinfo.token.claim": "true",
                             "introspection.token.claim": "true"}}
    for mapper in kc.call("GET", path):
        name = mapper["name"]
        if name in ("external groups", "external groups source") or (name.startswith("groups from ")
                                                                     and name not in desired):
            kc.call("DELETE", f"{path}/{mapper['id']}")
        elif name in desired:
            wanted = desired.pop(name)
            if mapper.get("config") != wanted["config"] or mapper.get("protocolMapper") != wanted["protocolMapper"]:
                kc.call("PUT", f"{path}/{mapper['id']}", dict(wanted, id=mapper["id"]))
    for mapper in desired.values():
        kc.call("POST", path, mapper)


def ensure_group_paths(kc):
    """The groups claim carries full paths ("/Sales/WebAppUsers"); the gateway forwards each as
    its own name and as the path. The realm file sets this only when the realm is imported, so a
    realm imported before keeps short names until this runs."""
    scope = next((s for s in kc.call("GET", "/client-scopes") if s["name"] == "emondrian"), None)
    if scope is None:
        raise ConfigError("client scope 'emondrian' missing; run auth/scripts/reimport-realm.sh")
    path = f"/client-scopes/{scope['id']}/protocol-mappers/models"
    for mapper in kc.call("GET", path):
        config = mapper.get("config") or {}
        if mapper.get("protocolMapper") == "oidc-group-membership-mapper" and config.get("full.path") != "true":
            mapper["config"] = dict(config, **{"full.path": "true"})
            kc.call("PUT", f"{path}/{mapper['id']}", mapper)
            log(f"groups claim ({mapper['name']}): full group paths")


PERMISSIONS_FILE = os.environ.get("PERMISSIONS_FILE", "/check/security/security.properties")
SCHEMA_DIR = os.environ.get("SCHEMA_DIR", "/check/schema")


def group_paths(kc):
    """Every group of the realm by its full path, subgroups included."""
    paths = []

    def walk(groups, parent):
        for g in groups:
            path = f"{parent}/{g['name']}"
            paths.append(path)
            if g.get("subGroupCount", 0) or g.get("subGroups"):
                walk(kc.call("GET", f"/groups/{g['id']}/children", query={"max": "1000"}), path)

    walk(kc.call("GET", "/groups", query={"briefRepresentation": "false", "max": "1000"}), "")
    return paths


def plain_group_names(paths, names):
    """(name, [paths]) for every name that is a group's own name written without its path:
    since groups are forwarded by full path only, such a name matches nobody."""
    by_name = {}
    for path in paths:
        by_name.setdefault(path.rsplit("/", 1)[-1], []).append(path)
    return [(n, by_name[n]) for n in names if not n.startswith("/") and n in by_name]


def warn_plain_group_names(kc):
    """Groups reach eMondrian by their full path only (/emondrian-admins, /Sales/WebAppUsers). A
    right in auth/security/security.properties or a schema <RoleMember> that names a group by its
    plain name grants nothing; this lists every such entry with the path to write. It reads the
    files and changes nothing: the schemas may be synced from elsewhere."""
    paths = group_paths(kc)
    found = 0
    if os.path.isfile(PERMISSIONS_FILE):
        with open(PERMISSIONS_FILE, encoding="utf-8", errors="replace") as f:
            for number, line in enumerate(f, 1):
                line = line.strip()
                if line.startswith(("#", "!")) or "=" not in line or not line.startswith("mondrian.security."):
                    continue
                key, value = (s.strip() for s in line.split("=", 1))
                for name, where in plain_group_names(paths, [v.strip() for v in value.split(",") if v.strip()]):
                    found += 1
                    log(f"WARNING security.properties line {number}, {key}: group '{name}' by its plain name grants"
                        f" nothing; write {' or '.join(where)}")
    for schema in sorted(glob.glob(os.path.join(SCHEMA_DIR, "**", "*.xml"), recursive=True)):
        with open(schema, encoding="utf-8", errors="replace") as f:
            text = f.read()
        for match in re.finditer(r"<RoleMember\b[^>]*\bname\s*=\s*[\"']([^\"']*)[\"']", text):
            for name, where in plain_group_names(paths, [match.group(1).strip()]):
                found += 1
                number = text.count("\n", 0, match.start()) + 1
                log(f"WARNING {os.path.relpath(schema, SCHEMA_DIR)} line {number}: <RoleMember name=\"{name}\"> names a"
                    f" group by its plain name and applies to nobody; write {' or '.join(where)}")
    if found:
        log(f"{found} entr{'y names' if found == 1 else 'ies name'} a group by its plain name: groups are forwarded"
            " by full path only (auth/README.md, Roles)")


ADMINS_GROUP = "emondrian-admins"
REALM_ADMIN_ROLE = "realm-admin"


def warn_missing_default_groups(kc, identity):
    defaults = default_groups_settings(identity)
    if not defaults:
        return
    paths = set(group_paths(kc))
    for group in defaults:
        path = "/" + group.strip("/")
        if path not in paths:
            log(f"WARNING: default_groups: {path} is no group in Keycloak; it is forwarded all the same")
    log(f"default_groups: a user in no group is forwarded in {', '.join('/' + g.strip('/') for g in defaults)}")


def ensure_admins_realm_admin(kc):
    """Members of /emondrian-admins are administrators of this realm in Keycloak: the group holds
    the realm-management client role realm-admin, which the MCP tools for users, groups, the
    security file and the open-access switch check (they act in Keycloak as the caller).

    Keycloak gives a group's roles to the members of its subgroups as well, while eMondrian counts
    only the group's own members (groups are forwarded by full path, no inheritance). A member of
    /emondrian-admins/x would be a Keycloak administrator and could add itself to /emondrian-admins.
    So while the group has subgroups the role is not granted, and a grant already there is taken
    back, with an ERROR naming them; the rest of the apply goes on. That cannot lock anybody out:
    Keycloak's own administrator (KEYCLOAK_ADMIN_USER/PASSWORD in .env, realm master) is untouched,
    and eMondrian's rights do not depend on Keycloak roles. Once the subgroups are gone, the next
    apply grants it again."""
    groups = [g for g in kc.call("GET", "/groups", query={"briefRepresentation": "true", "max": "1000"})
              if g["name"] == ADMINS_GROUP]
    if not groups:
        log(f"group /{ADMINS_GROUP} not found: no Keycloak administrators granted through it")
        return
    group = groups[0]
    management = kc.call("GET", "/clients", query={"clientId": "realm-management"})[0]["id"]
    path = f"/groups/{group['id']}/role-mappings/clients/{management}"
    granted = [r for r in kc.call("GET", path) if r["name"] == REALM_ADMIN_ROLE]
    children = kc.call("GET", f"/groups/{group['id']}/children", query={"briefRepresentation": "true", "max": "1000"})
    if children:
        names = ", ".join(c.get("path") or f"/{ADMINS_GROUP}/{c['name']}" for c in children)
        if granted:
            kc.call("DELETE", path, granted)
        log(f"ERROR group /{ADMINS_GROUP} has subgroups ({names}): Keycloak would make their members"
            f" administrators of the realm, so {REALM_ADMIN_ROLE} is {'taken back from' if granted else 'not given to'}"
            f" /{ADMINS_GROUP}. Move those groups elsewhere and run apply-config.sh again.")
        return
    if granted:
        return
    role = kc.call("GET", f"/clients/{management}/roles/{REALM_ADMIN_ROLE}")
    kc.call("POST", path, [role])
    log(f"group /{ADMINS_GROUP}: realm-management role {REALM_ADMIN_ROLE} granted (Keycloak administrators"
        " of this realm)")


OWNER_CHECK_CLIENT = "emondrian-gateway-lookup"


def ensure_owner_check_client(kc):
    """Service account the gateway uses to check the owner of a personal access token at each use
    (cached at most 30 s): that the user still exists and is enabled, and its current groups. Only
    realm-management's view-users. Returns its credentials for gateway.json (root-only, never in git
    or a log)."""
    client = {"clientId": OWNER_CHECK_CLIENT, "name": "eMondrian gateway user lookup",
              "description": "Service account of the auth gateway: checks the owner of a personal token",
              "enabled": True, "publicClient": False, "protocol": "openid-connect",
              "standardFlowEnabled": False, "directAccessGrantsEnabled": False,
              "implicitFlowEnabled": False, "serviceAccountsEnabled": True}
    existing = kc.call("GET", "/clients", query={"clientId": OWNER_CHECK_CLIENT})
    if not existing:
        kc.call("POST", "/clients", client)
        existing = kc.call("GET", "/clients", query={"clientId": OWNER_CHECK_CLIENT})
        log(f"client {OWNER_CHECK_CLIENT} created: the gateway checks the owners of personal tokens with it")
    client_uuid = existing[0]["id"]
    account = kc.call("GET", f"/clients/{client_uuid}/service-account-user")
    management = kc.call("GET", "/clients", query={"clientId": "realm-management"})[0]["id"]
    path = f"/users/{account['id']}/role-mappings/clients/{management}"
    roles = kc.call("GET", path)
    extra = [r for r in roles if r["name"] != "view-users"]
    if extra:
        kc.call("DELETE", path, extra)
    if not any(r["name"] == "view-users" for r in roles):
        kc.call("POST", path, [kc.call("GET", f"/clients/{management}/roles/view-users")])
    secret = kc.call("GET", f"/clients/{client_uuid}/client-secret")["value"]
    return {"client_id": OWNER_CHECK_CLIENT, "client_secret": secret}


def ensure_offline_access_scope(kc):
    """The offline_access scope maps the offline_access realm role, as in a realm Keycloak creates
    itself; the imported realm lacks the mapping, so clients without full scope (every client that
    registered itself) cannot get offline tokens: "Offline tokens not allowed for the user or client"."""
    scope = next((s for s in kc.call("GET", "/client-scopes") if s["name"] == "offline_access"), None)
    if scope is None:
        return
    path = f"/client-scopes/{scope['id']}/scope-mappings/realm"
    if not any(r["name"] == "offline_access" for r in kc.call("GET", path)):
        kc.call("POST", path, [kc.call("GET", "/roles/offline_access")])
        log("offline_access scope: maps the offline_access role")


def ensure_gateway_client_urls(kc):
    """The gateway client's redirect URIs follow PUBLIC_URL. The realm file sets them only when
    the realm is imported; keeping them here means a changed PUBLIC_URL needs `up -d` only, not
    a realm re-import (which would delete the users kept in Keycloak)."""
    if not PUBLIC_URL:
        return
    clients = kc.call("GET", "/clients", query={"clientId": "emondrian-gateway"})
    if not clients:
        return
    client = clients[0]
    redirect, logout = [f"{PUBLIC_URL}/redirect_uri"], f"{PUBLIC_URL}/*"
    attributes = client.get("attributes") or {}
    if client.get("redirectUris") != redirect or attributes.get("post.logout.redirect.uris") != logout:
        client["redirectUris"] = redirect
        client["attributes"] = dict(attributes, **{"post.logout.redirect.uris": logout})
        kc.call("PUT", f"/clients/{client['id']}", client)
        log(f"gateway client: redirect URIs set to {PUBLIC_URL}")


# --- mode oidc-direct --------------------------------------------------------------------------

def tls_context():
    """System CAs plus the PEM files in auth/secrets/truststore/."""
    context = ssl.create_default_context()
    for pem in sorted(glob.glob(os.path.join(TRUSTSTORE_DIR, "*.pem")) + glob.glob(os.path.join(TRUSTSTORE_DIR, "*.crt"))):
        context.load_verify_locations(cafile=pem)
    return context


def fetch_discovery(source, url):
    try:
        with urllib.request.urlopen(url, timeout=15, context=tls_context()) as r:
            return json.load(r)
    except (urllib.error.URLError, ValueError, OSError) as e:
        raise ConfigError(f"source {source['name']}: cannot read {url}: {getattr(e, 'reason', e)}") from None


def direct_config(source):
    """The gateway's own OIDC client settings for mode oidc-direct (gateway.json, with the secret)."""
    p = preset_for(source, OIDC_PRESETS)
    for key in ("issuer", "client_id", "client_secret_file"):
        if not source.get(key):
            raise ConfigError(f"source {source['name']}: '{key}' is required")
    discovery_url = source.get("discovery_url") or source["issuer"].rstrip("/") + "/.well-known/openid-configuration"
    discovery = fetch_discovery(source, discovery_url)
    values = {"issuer": discovery["issuer"], "client_id": source["client_id"],
              "host": urllib.parse.urlsplit(discovery["issuer"]).netloc}

    def expand(items):
        return [str(item).format(**values) for item in items]

    params = {k: str(v).format(**values) for k, v in (source.get("password_grant_params") or
                                                      p.get("password_grant_params") or {}).items()}
    return {
        "discovery_url": discovery_url,
        "client_id": source["client_id"],
        "client_secret": read_secret(source, "client_secret_file"),
        "scopes": source.get("scopes", p["scopes"]),
        # Accepted iss and aud of access tokens (Bearer, password grant)
        "token_issuers": expand(source.get("token_issuers") or p.get("token_issuers") or ["{issuer}"]),
        "token_audiences": expand(source.get("token_audiences") or p.get("token_audiences") or ["{client_id}"]),
        # Basic credentials checked by the provider's password grant (Excel, Power BI)
        "password_grant": bool(source.get("basic_password_grant", False)),
        "password_grant_params": params,
    }


# --- policy ------------------------------------------------------------------------------------

DURATION_UNITS = {"s": 1, "m": 60, "h": 3600, "d": 86400}

POLICY_DEFAULTS = {
    "password": "length(8) and notUsername",  # new passwords of local users (Keycloak syntax)
    "session_idle": "30m",        # browser session without activity
    "session_max": "10h",         # browser session at most, active or not
    "token_lifetime": "5m",       # Keycloak access tokens (mode broker)
    "basic_cache": "5m",          # a checked Basic login is reused this long
    "basic_failure_cache": "10s",  # a refused one is refused again without asking
}
LOCKOUT_DEFAULTS = {"failures": 5, "wait": "1m", "max_wait": "15m"}


def duration(value, name):
    """30 (seconds), "45s", "30m", "10h", "2d" -> seconds."""
    if isinstance(value, bool):
        raise ConfigError(f"identity.yml: policy.{name}: expected a duration like 30m, got {value!r}")
    if isinstance(value, int):
        return value
    text = str(value).strip().lower()
    if text[-1:] in DURATION_UNITS and text[:-1].isdigit():
        return int(text[:-1]) * DURATION_UNITS[text[-1]]
    if text.isdigit():
        return int(text)
    raise ConfigError(f"identity.yml: policy.{name}: expected a duration like 30s, 30m, 10h or 2d, got {value!r}")


def policy_settings(identity):
    policy = identity.get("policy") or {}
    unknown = set(policy) - set(POLICY_DEFAULTS) - {"lockout"}
    if unknown:
        raise ConfigError(f"identity.yml: unknown policy setting(s): {', '.join(sorted(unknown))}")
    result = {key: duration(policy.get(key, default), key) for key, default in POLICY_DEFAULTS.items()
              if key != "password"}
    result["password"] = str(policy.get("password", POLICY_DEFAULTS["password"]))
    lockout = policy.get("lockout", {})
    if lockout is False:
        result["lockout"] = None
    else:
        lockout = dict(LOCKOUT_DEFAULTS, **(lockout or {}))
        result["lockout"] = {"failures": int(lockout["failures"]),
                             "wait": duration(lockout["wait"], "lockout.wait"),
                             "max_wait": duration(lockout["max_wait"], "lockout.max_wait")}
    if result["session_idle"] > result["session_max"]:
        raise ConfigError("identity.yml: policy.session_idle is longer than policy.session_max")
    if result["token_lifetime"] < 60:
        raise ConfigError("identity.yml: policy.token_lifetime must be at least 1m")
    return result


def apply_password_policy(kc, policy):
    """After the local users are created: their temporary passwords are not held to it."""
    realm = kc.call("GET", "")
    if realm.get("passwordPolicy") != policy["password"]:
        kc.call("PUT", "", {"passwordPolicy": policy["password"]})
        log(f"realm policy: passwords of local users: {policy['password']}")


def apply_realm_policy(kc, policy):
    """Session, token and lockout settings of the realm (mode broker)."""
    lockout = policy["lockout"]
    settings = {
        "ssoSessionIdleTimeout": policy["session_idle"],
        "ssoSessionMaxLifespan": policy["session_max"],
        "accessTokenLifespan": policy["token_lifetime"],
        "bruteForceProtected": lockout is not None,
    }
    if lockout:
        settings.update({"failureFactor": lockout["failures"], "waitIncrementSeconds": lockout["wait"],
                         "maxFailureWaitSeconds": lockout["max_wait"], "permanentLockout": False})
    if policy["basic_cache"] > policy["token_lifetime"]:
        log(f"policy: basic_cache {policy['basic_cache']}s is longer than token_lifetime {policy['token_lifetime']}s;"
            " a Basic login is reused only until 30 s before its own token expires, never longer")
    realm = kc.call("GET", "")
    if any(realm.get(k) != v for k, v in settings.items()):
        kc.call("PUT", "", settings)
        log(f"realm policy: session idle {policy['session_idle']}s / max {policy['session_max']}s, "
            f"tokens {policy['token_lifetime']}s, lockout "
            f"{'after ' + str(lockout['failures']) + ' failures' if lockout else 'off'}")


def smtp_settings(identity):
    """smtp in identity.yml: the mail server Keycloak sends its e-mails through (mode broker), so
    that a new user chooses their own password from a link in an e-mail (the MCP tool
    send_password_email, or create_user with send_password_email) and nobody else ever knows it.
    None when there is no smtp section: the realm's mail settings are then left as they are."""
    section = identity.get("smtp")
    if section in (None, False):
        return None
    if not isinstance(section, dict):
        raise ConfigError("identity.yml: smtp must be a section (host, port, from, ...)")
    known = {"host", "port", "from", "from_name", "reply_to", "security", "user", "password_file"}
    unknown = set(section) - known
    if unknown:
        raise ConfigError(f"identity.yml: unknown smtp setting(s): {', '.join(sorted(unknown))}")
    for key in ("host", "from"):
        if not section.get(key):
            raise ConfigError(f"identity.yml: smtp.{key} is required")
    security = str(section.get("security", "starttls")).lower()
    if security not in ("starttls", "ssl", "none"):
        raise ConfigError("identity.yml: smtp.security must be starttls, ssl or none")
    port = int(section.get("port", {"starttls": 587, "ssl": 465, "none": 25}[security]))
    if (section.get("user") is None) != (section.get("password_file") is None):
        raise ConfigError("identity.yml: smtp.user and smtp.password_file go together")
    password = None
    if section.get("password_file"):
        password = read_secret({"name": "smtp", **section}, "password_file")
    return {"host": str(section["host"]), "port": port, "from": str(section["from"]),
            "from_name": str(section.get("from_name", "eMondrian")), "reply_to": section.get("reply_to"),
            "security": security, "user": section.get("user"), "password": password}


def apply_smtp(kc, smtp):
    """The realm's mail server (Keycloak's smtpServer), from smtp in identity.yml."""
    if smtp is None:
        return
    server = {"host": smtp["host"], "port": str(smtp["port"]), "from": smtp["from"],
              "fromDisplayName": smtp["from_name"],
              "starttls": str(smtp["security"] == "starttls").lower(), "ssl": str(smtp["security"] == "ssl").lower(),
              "auth": str(smtp["user"] is not None).lower()}
    if smtp["reply_to"]:
        server["replyTo"] = str(smtp["reply_to"])
    if smtp["user"] is not None:
        server.update({"user": str(smtp["user"]), "password": smtp["password"]})
    kc.call("PUT", "", {"smtpServer": server})
    log(f"smtp: {smtp['host']}:{smtp['port']} ({smtp['security']}"
        f"{', as ' + str(smtp['user']) if smtp['user'] is not None else ''}), from {smtp['from']}")
    if smtp["security"] == "none" and smtp["user"] is not None:
        log("smtp: a password over a connection without TLS; use starttls or ssl unless the server is on this host")


def tokens_settings(identity):
    """personal_tokens in identity.yml: one token per user, for Excel, Power BI, scripts, MCP and
    links to dashboards. issue_via_agents: whether MCP tools and OAuth tokens of other clients than
    the gateway (an AI agent's) may issue tokens; issue_for_admins: whether an administrator may
    issue a token for another administrator. Both off by default."""
    section = identity.get("personal_tokens")
    if section is False:
        section = {"enabled": False}
    section = section or {}
    if not isinstance(section, dict):
        raise ConfigError("identity.yml: personal_tokens must be a section (enabled, default_lifetime, ...)")
    removed = set(section) & {"max_per_user"}  # warned about once, in warn_removed_links
    unknown = set(section) - {"enabled", "default_lifetime", "max_lifetime", "issue_via_agents",
                              "issue_for_admins"} - removed
    if unknown:
        raise ConfigError(f"identity.yml: unknown personal_tokens setting(s): {', '.join(sorted(unknown))}")
    days = {}
    for key, default in (("default_lifetime", "90d"), ("max_lifetime", "365d")):
        seconds = duration(section.get(key, default), f"personal_tokens.{key}")
        if seconds < 86400 or seconds % 86400:
            raise ConfigError(f"identity.yml: personal_tokens.{key} must be whole days, e.g. 90d")
        days[key] = seconds // 86400
    if days["default_lifetime"] > days["max_lifetime"]:
        raise ConfigError("identity.yml: personal_tokens.default_lifetime is longer than max_lifetime")
    flags = {}
    for key in ("issue_via_agents", "issue_for_admins"):
        value = section.get(key, False)
        if not isinstance(value, bool):
            raise ConfigError(f"identity.yml: personal_tokens.{key} must be true or false")
        flags[key] = value
    return {"enabled": bool(section.get("enabled", True)), "default_days": days["default_lifetime"],
            "max_days": days["max_lifetime"], **flags}


def warn_removed_links(identity):
    """xmla_links was the XML/A link (eml_) of earlier versions, and personal_tokens.max_per_user a
    limit of several tokens per user; one personal token per user does their work now."""
    section = identity.get("personal_tokens")
    if isinstance(section, dict) and "max_per_user" in section:
        log("WARNING identity.yml: personal_tokens.max_per_user is ignored: every user has one token since"
            " 2026-11; remove the line")
    if "xmla_links" in identity:
        log("WARNING identity.yml: xmla_links is ignored: XML/A links (eml_) were removed in 2026-11; a"
            " personal token works in the address instead (personal_tokens). Remove the section")


def cors_settings(identity):
    """cors in identity.yml: the web sites whose pages may call XML/A and the REST API from a
    browser. None by default; the gateway then sends no Access-Control-Allow-Origin on those paths
    (it removes the "*" the entry container and the server send) and refuses pre-flights. Each
    entry is an origin: scheme, host and port, no path, e.g. https://app.example.com."""
    section = identity.get("cors")
    if section in (None, False):
        return {"allowed_origins": []}
    if not isinstance(section, dict):
        raise ConfigError("identity.yml: cors must be a section (allowed_origins)")
    unknown = set(section) - {"allowed_origins"}
    if unknown:
        raise ConfigError(f"identity.yml: unknown cors setting(s): {', '.join(sorted(unknown))}")
    origins = section.get("allowed_origins") or []
    if not isinstance(origins, list):
        raise ConfigError("identity.yml: cors.allowed_origins must list origins, e.g. [https://app.example.com]")
    pattern = re.compile(r"^https?://[A-Za-z0-9.-]+(:[0-9]{1,5})?$")
    cleaned = []
    for origin in origins:
        if not isinstance(origin, str) or not pattern.match(origin):
            raise ConfigError(f"identity.yml: cors.allowed_origins: {origin!r} is not an origin like"
                              " https://app.example.com (scheme and host, an optional port, no path, no *)")
        if origin.lower() not in cleaned:
            cleaned.append(origin.lower())
    return {"allowed_origins": cleaned}


def default_groups_settings(identity):
    """default_groups in identity.yml: the groups of a user who is in no group at all (no
    Keycloak or directory group, none sent by a provider), e.g. somebody whose account a trusted
    provider has just created and sent no role for. Forwarded by the gateway in their place; the
    user's own groups replace them as soon as there is one. None by default."""
    groups = identity.get("default_groups")
    if groups is None:
        return []
    if not isinstance(groups, list) or not all(isinstance(g, str) and g.strip("/") and "," not in g for g in groups):
        raise ConfigError("identity.yml: default_groups must list groups, e.g. [emondrian-viewers]")
    return groups


def power_bi_gateway_settings(identity):
    """power_bi_gateway in identity.yml: the accounts of the Power BI gateway (on-premises data
    gateway), the only ones that may send XML/A's EffectiveUserName, and the addresses of its
    machines, the only ones it may come from; the gateway then forwards the report viewer it
    names, looked up in Keycloak (mode broker). The addresses are required: the account's password
    or token alone would let whoever has it act as anybody. None by default: EffectiveUserName is
    refused.

    Returns {accounts: [...], addresses: [...as written], networks: [{bytes, prefix}]} for the
    gateway, which compares the caller's address byte by byte (effective_user.lua)."""
    section = identity.get("power_bi_gateway")
    if section is None:
        return {"accounts": [], "addresses": [], "networks": []}
    if not isinstance(section, dict) or set(section) - {"accounts", "addresses"}:
        raise ConfigError("identity.yml: power_bi_gateway takes accounts: [user names or /group paths] and "
                          "addresses: [addresses or networks of the Power BI gateway's machines]")
    accounts = section.get("accounts") or []
    if not isinstance(accounts, list) or not all(isinstance(a, str) and a and "," not in a for a in accounts):
        raise ConfigError("identity.yml: power_bi_gateway.accounts must list user names or /group paths")
    addresses = section.get("addresses") or []
    if not isinstance(addresses, list):
        raise ConfigError("identity.yml: power_bi_gateway.addresses must list addresses or networks")
    networks = []
    for entry in addresses:
        try:
            net = ipaddress.ip_network(str(entry).strip(), strict=False)
        except ValueError:
            raise ConfigError(f"identity.yml: power_bi_gateway.addresses: '{entry}' is not an address or "
                              "network (10.0.5.20, 10.0.5.0/28, fd00::5)") from None
        networks.append({"bytes": list(net.network_address.packed), "prefix": net.prefixlen})
    if accounts and not networks:
        raise ConfigError("identity.yml: power_bi_gateway.addresses is required: the addresses of the Power BI "
                          "gateway's machines, the only ones EffectiveUserName is accepted from")
    if accounts and identity["mode"] != "broker":
        raise ConfigError("identity.yml: power_bi_gateway needs mode: broker (the viewers are looked up in Keycloak)")
    return {"accounts": accounts, "addresses": [str(a) for a in addresses], "networks": networks}


def open_access_settings(identity):
    """open_access in identity.yml: everybody gets in without logging in, as one guest user in
    the groups listed (a demo or an evaluation; `roles` is the former name of `groups`). Sources stay configured, so switching it off
    again (enabled: false, apply-config.sh) needs nothing else.

    Always {enabled, user, groups}: the guest is known even while it is off, because the switch
    itself is auth/state/open_access.json, which the gateway reads on each request and the MCP
    tool set_open_access or authentication.sh writes; `enabled` here is what applies while that
    file does not exist."""
    section = identity.get("open_access")
    if section in (None, False):
        return {"enabled": False, "user": "guest", "groups": ["emondrian-admins"]}
    if section is True:
        section = {"enabled": True}
    if not isinstance(section, dict):
        raise ConfigError("identity.yml: open_access must be a section (enabled, user, groups)")
    unknown = set(section) - {"enabled", "user", "groups", "roles"}
    if unknown:
        raise ConfigError(f"identity.yml: unknown open_access setting(s): {', '.join(sorted(unknown))}")
    enabled = bool(section.get("enabled", True))
    user = str(section.get("user") or "guest")
    if not all(c.isalnum() or c in "._@-" for c in user):
        raise ConfigError("identity.yml: open_access.user: letters, digits and . _ @ - only")
    groups = section.get("groups", section.get("roles", ["emondrian-admins"]))
    if not isinstance(groups, list) or not groups or not all(isinstance(g, str) and g and "," not in g for g in groups):
        raise ConfigError("identity.yml: open_access.groups must list groups, e.g. [emondrian-admins]")
    return {"enabled": enabled, "user": user, "groups": groups}


def write_tokens_settings(identity):
    """For the auth-tokens service (no secrets in it)."""
    path = os.path.join(os.path.dirname(GATEWAY_CONFIG), "tokens.json")
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(tokens_settings(identity), f)
    os.chmod(tmp, 0o644)
    os.replace(tmp, path)


# --- MCP ---------------------------------------------------------------------------------------

CLI_CLIENT = "emondrian-cli"
REGISTRATION_POLICY = "org.keycloak.services.clientregistration.policy.ClientRegistrationPolicy"


def mcp_settings(identity):
    """mcp in identity.yml: OAuth for MCP clients (mode broker)."""
    section = identity.get("mcp") or {}
    unknown = set(section) - {"oauth", "redirect_hosts", "device_client"}
    if unknown:
        raise ConfigError(f"identity.yml: unknown mcp setting(s): {', '.join(sorted(unknown))}")
    broker = identity["mode"] == "broker"
    hosts = section.get("redirect_hosts", ["localhost", "127.0.0.1"])
    if not isinstance(hosts, list) or not all(isinstance(h, str) and h for h in hosts):
        raise ConfigError("identity.yml: mcp.redirect_hosts must be a list of host names")
    return {"oauth": broker and bool(section.get("oauth", True)), "redirect_hosts": hosts,
            "device_client": broker and bool(section.get("device_client", True))}


def apply_mcp(kc, settings):
    """Lets MCP clients register themselves (dynamic client registration, anonymous) when their
    redirect URIs point at redirect_hosts, and keeps the device-code client for command-line tools.
    Such clients get nothing without a user's login (and consent)."""
    policies = kc.call("GET", "/components", query={"type": REGISTRATION_POLICY})
    trusted = next((c for c in policies if c["providerId"] == "trusted-hosts" and c["subType"] == "anonymous"), None)
    if trusted is None:
        raise ConfigError("the realm has no anonymous Trusted Hosts registration policy")
    config = dict(trusted.get("config") or {})
    if settings["oauth"]:
        config.update({"trusted-hosts": settings["redirect_hosts"],
                       "host-sending-registration-request-must-match": ["false"],
                       "client-uris-must-match": ["true"]})
    else:
        config.update({"trusted-hosts": [], "host-sending-registration-request-must-match": ["true"],
                       "client-uris-must-match": ["true"]})
    if config != trusted.get("config"):
        kc.call("PUT", f"/components/{trusted['id']}", dict(trusted, config=config))
    log(f"mcp: self-registration of MCP clients {'allowed for redirects to ' + ', '.join(settings['redirect_hosts']) if settings['oauth'] else 'off'}")

    # MCP clients register with the scopes of the protected resource metadata (openid profile
    # email). openid is no client scope in Keycloak, and Allowed Client Scopes refuses what it does
    # not know: 403 insufficient_scope.
    if settings["oauth"]:
        for policy in policies:
            if policy["providerId"] != "allowed-client-templates":
                continue
            config = dict(policy.get("config") or {})
            allowed = list(config.get("allowed-client-scopes") or [])
            if "openid" not in allowed:
                config["allowed-client-scopes"] = allowed + ["openid"]
                kc.call("PUT", f"/components/{policy['id']}", dict(policy, config=config))
        log("mcp: registrations may ask for scope openid (Allowed Client Scopes, anonymous and authenticated)")
    ensure_claims_in_basic(kc, settings["oauth"])

    existing = kc.call("GET", "/clients", query={"clientId": CLI_CLIENT})
    if settings["device_client"]:
        client = {"clientId": CLI_CLIENT, "name": "eMondrian command-line tools",
                  "description": "Device code login for CLI tools and MCP agents in a terminal",
                  "enabled": True, "publicClient": True, "protocol": "openid-connect",
                  "standardFlowEnabled": False, "directAccessGrantsEnabled": False,
                  "implicitFlowEnabled": False, "serviceAccountsEnabled": False,
                  "attributes": {"oauth2.device.authorization.grant.enabled": "true"}}
        if existing:
            kc.call("PUT", f"/clients/{existing[0]['id']}", dict(existing[0], **client))
        else:
            kc.call("POST", "/clients", client)
        log(f"mcp: device code client {CLI_CLIENT} ready")
    elif existing:
        kc.call("DELETE", f"/clients/{existing[0]['id']}")
        log(f"mcp: device code client {CLI_CLIENT} removed")


BASIC_PREFIX = "emondrian "


def ensure_claims_in_basic(kc, wanted):
    """A client that registers itself with a scope list gets just `basic` as default scope and
    the requested ones as optional, so the `emondrian` scope (audience, groups) and `profile`
    (user name) reach its tokens only if it asks for them at login; the gateway then refuses the
    token (not issued for emondrian) or finds no user. Copies of those mappers in `basic`, which
    every client has, put them into every token of the realm."""
    scopes = {s["name"]: s for s in kc.call("GET", "/client-scopes")}
    if "basic" not in scopes or "emondrian" not in scopes:
        raise ConfigError("client scope 'basic' or 'emondrian' missing; run auth/scripts/reimport-realm.sh")

    def mappers(name):
        return kc.call("GET", f"/client-scopes/{scopes[name]['id']}/protocol-mappers/models")

    copies = {}
    if wanted:
        sources = mappers("emondrian") + [m for m in (mappers("profile") if "profile" in scopes else [])
                                          if m["name"] == "username"]
        for m in sources:
            copies[BASIC_PREFIX + m["name"]] = {"name": BASIC_PREFIX + m["name"], "protocol": m["protocol"],
                                                "protocolMapper": m["protocolMapper"], "config": m["config"]}
    path = f"/client-scopes/{scopes['basic']['id']}/protocol-mappers/models"
    current = {m["name"]: m for m in mappers("basic") if m["name"].startswith(BASIC_PREFIX)}
    for name, mapper in copies.items():
        old = current.pop(name, None)
        if old is None:
            kc.call("POST", path, mapper)
        elif old.get("protocolMapper") != mapper["protocolMapper"] or old.get("config") != mapper["config"]:
            kc.call("PUT", f"{path}/{old['id']}", dict(mapper, id=old["id"]))
    for old in current.values():
        kc.call("DELETE", f"{path}/{old['id']}")
    if wanted:
        log("mcp: audience, groups and user name in every token (scope basic), for self-registered clients")


# --- Kerberos ----------------------------------------------------------------------------------

KERBEROS_CLIENT = "emondrian-kerberos"
KERBEROS_DIR = "/kerberos"  # auth/secrets/kerberos/, mounted read-only


def kerberos_settings(identity):
    """kerberos in identity.yml: Windows logins (SPNEGO) for users of one LDAP source."""
    section = identity.get("kerberos")
    if not section:
        return None
    unknown = set(section) - {"source", "service_principal", "keytab_file", "browser", "enabled"}
    if unknown:
        raise ConfigError(f"identity.yml: unknown kerberos setting(s): {', '.join(sorted(unknown))}")
    if section.get("enabled", True) is False:
        return None
    if identity["mode"] != "broker":
        raise ConfigError("identity.yml: kerberos needs mode: broker (users are looked up in an LDAP source)")
    source = next((x for x in identity["sources"] if x["name"] == section.get("source")), None)
    if source is None or source["type"] != "ldap":
        raise ConfigError("identity.yml: kerberos.source must name an ldap source")
    principal = str(section.get("service_principal") or "")
    if not principal.startswith("HTTP/") or "@" not in principal:
        raise ConfigError("identity.yml: kerberos.service_principal must look like HTTP/host.example.com@EXAMPLE.COM")
    return {"source": source["name"], "service_principal": principal,
            "kerberos_realm": principal.rsplit("@", 1)[1],
            "keytab_file": section.get("keytab_file", "http.keytab"),
            "browser": bool(section.get("browser", True))}


def apply_kerberos_login(kc, identity):
    """The Kerberos step of the browser login flow, set from identity.yml. Keycloak changes it
    itself when an LDAP source with Kerberos is created, updated or removed, which goes wrong when
    one such source replaces another (the removal of the old one turns it off)."""
    settings = kerberos_settings(identity)
    wanted = "ALTERNATIVE" if settings and settings["browser"] else "DISABLED"
    for execution in kc.call("GET", "/authentication/flows/browser/executions"):
        if execution.get("providerId") == "auth-spnego" and execution.get("requirement") != wanted:
            kc.call("PUT", "/authentication/flows/browser/executions", dict(execution, requirement=wanted))
            log(f"kerberos: browser login with a ticket {'on' if wanted == 'ALTERNATIVE' else 'off'}")


def apply_kerberos(kc, identity):
    """Service account for auth-kerberos (may only look users up) and its settings file."""
    settings = kerberos_settings(identity)
    path = os.path.join(os.path.dirname(GATEWAY_CONFIG), "kerberos.json")
    if settings is None:
        content = {"enabled": False}
    else:
        if not os.path.isfile(os.path.join(KERBEROS_DIR, settings["keytab_file"])):
            raise ConfigError(f"kerberos: keytab '{settings['keytab_file']}' not found in auth/secrets/kerberos/")
        client = {"clientId": KERBEROS_CLIENT, "name": "eMondrian Kerberos user lookup",
                  "description": "Service account of auth-kerberos: looks up the groups of Kerberos users",
                  "enabled": True, "publicClient": False, "protocol": "openid-connect",
                  "standardFlowEnabled": False, "directAccessGrantsEnabled": False,
                  "serviceAccountsEnabled": True}
        existing = kc.call("GET", "/clients", query={"clientId": KERBEROS_CLIENT})
        if existing:
            client_uuid = existing[0]["id"]
        else:
            kc.call("POST", "/clients", client)
            client_uuid = kc.call("GET", "/clients", query={"clientId": KERBEROS_CLIENT})[0]["id"]
        account = kc.call("GET", f"/clients/{client_uuid}/service-account-user")
        management = kc.call("GET", "/clients", query={"clientId": "realm-management"})[0]["id"]
        granted = {r["name"] for r in kc.call("GET", f"/users/{account['id']}/role-mappings/clients/{management}")}
        if "view-users" not in granted:
            role = kc.call("GET", f"/clients/{management}/roles/view-users")
            kc.call("POST", f"/users/{account['id']}/role-mappings/clients/{management}", [role])
        secret = kc.call("GET", f"/clients/{client_uuid}/client-secret")["value"]
        source_id = next(c["id"] for c in kc.call("GET", "/components", query={"type": USER_STORAGE})
                         if c["name"] == settings["source"])
        content = {"enabled": True, "keycloak_url": KEYCLOAK_URL, "realm": REALM, "client_id": KERBEROS_CLIENT,
                   "client_secret": secret, "source_id": source_id,
                   "service_principal": settings["service_principal"], "kerberos_realm": settings["kerberos_realm"],
                   # auth-kerberos mounts auth/secrets/kerberos/ at /etc/kerberos
                   "keytab": f"/etc/kerberos/{settings['keytab_file']}"}
        log(f"kerberos: tickets for {settings['service_principal']}, users of source {settings['source']}"
            f"{', browser login too' if settings['browser'] else ''}")
    tmp = path + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(content, f)
    # auth-kerberos runs as uid 1000 (like Keycloak); the file holds its client secret
    os.chown(tmp, 1000, 1000)
    os.chmod(tmp, 0o600)
    os.replace(tmp, path)


# --- mode trusted-proxy ------------------------------------------------------------------------

def proxy_config(identity):
    """The gateway's rules for trusting the SSO proxy (gateway.json; may hold the shared secret)."""
    section = dict(identity["trusted_proxy"])
    preset_name = section.pop("preset", "generic")
    if preset_name not in PROXY_PRESETS:
        raise ConfigError(f"trusted_proxy: unknown preset '{preset_name}' (known: {', '.join(PROXY_PRESETS)})")
    settings = dict(PROXY_PRESETS[preset_name])
    params = {k: section.pop(k) for k in ("team", "authenticate") if k in section}
    known = {"addresses", "secret_file", "secret_header", "user_header", "groups_header", "groups_separator",
             "jwt_header", "jwks_url", "issuer", "audience", "username_claim", "groups_claim", "algorithms",
             "logout_url"}
    unknown = set(section) - known
    if unknown:
        raise ConfigError(f"trusted_proxy: unknown setting(s): {', '.join(sorted(unknown))}")
    settings.update(section)
    for key in ("jwks_url", "issuer"):
        if isinstance(settings.get(key), str):
            try:
                settings[key] = settings[key].format(**params)
            except KeyError as e:
                raise ConfigError(f"trusted_proxy: preset {preset_name} needs '{e.args[0]}'") from None

    addresses = settings.get("addresses") or []
    if not isinstance(addresses, list) or not all(isinstance(a, str) for a in addresses):
        raise ConfigError("trusted_proxy.addresses must be a list of addresses or CIDRs")
    for address in addresses:
        ip, _, bits = address.partition("/")
        octets = ip.split(".")
        if ":" in ip:
            if bits:
                raise ConfigError(f"trusted_proxy.addresses: '{address}': IPv6 is supported as single addresses only")
        elif len(octets) != 4 or not all(o.isdigit() and int(o) < 256 for o in octets) or \
                (bits and not (bits.isdigit() and int(bits) <= 32)):
            raise ConfigError(f"trusted_proxy.addresses: '{address}' is not an IPv4 address or CIDR")
    jwt = bool(settings.get("jwt_header"))
    if jwt:
        for key in ("jwks_url", "audience"):
            if not settings.get(key):
                raise ConfigError(f"trusted_proxy: '{key}' is required for a JWT-signing proxy ({preset_name})")
    elif not addresses:
        # Without a signature, only the network position tells the proxy apart from anybody else
        raise ConfigError("trusted_proxy.addresses is required for a header-based proxy: only requests from "
                          "these addresses may name the user")
    if not jwt and not settings.get("user_header"):
        raise ConfigError("trusted_proxy.user_header is required")
    secret = None
    if settings.get("secret_file"):
        secret = read_secret({"name": "trusted_proxy", "secret_file": settings["secret_file"]}, "secret_file")
    return {
        "preset": preset_name,
        "addresses": addresses,
        "secret_header": settings.get("secret_header", "X-Proxy-Secret") if secret else None,
        "secret": secret,
        "user_header": None if jwt else settings["user_header"],
        "groups_header": None if jwt else settings.get("groups_header"),
        "groups_separator": settings.get("groups_separator", ","),
        "jwt_header": settings.get("jwt_header"),
        "jwks_url": settings.get("jwks_url"),
        "issuer": settings.get("issuer"),
        "audience": settings.get("audience"),
        "username_claim": settings.get("username_claim", "email"),
        "groups_claim": settings.get("groups_claim"),
        "algorithms": settings.get("algorithms", ["RS256", "ES256"]),
        "logout_url": settings.get("logout_url"),
    }


# --- gateway config ----------------------------------------------------------------------------

def gateway_config(identity):
    claims = identity.get("claims") or {}
    direct = identity["mode"] in ("oidc-direct", "trusted-proxy")
    if identity["mode"] == "trusted-proxy":
        # trusted_proxy.lua hands over {user=…, groups={…}}, whatever headers or claims it read
        username_claim, groups_claims = "user", ["groups"]
    elif direct:
        # The provider's own claims: the source's (or its preset's) user name and group claims
        source = identity["sources"][0]
        p = preset_for(source, OIDC_PRESETS)
        username_claim = claims.get("username", source.get("username_claim", p["username_claim"]))
        groups_claims = claims.get("groups", source.get("groups_claim", p["groups_claim"])) or []
    else:
        username_claim = claims.get("username", "preferred_username")
        groups_claims = claims.get("groups", "groups")
    groups_claims = [groups_claims] if isinstance(groups_claims, str) else list(groups_claims)
    if not direct and EXTERNAL_GROUPS not in groups_claims:
        groups_claims.append(EXTERNAL_GROUPS)
    policy = policy_settings(identity)
    return {
        "mode": identity["mode"],
        "personal_tokens": tokens_settings(identity)["enabled"],
        # Whether an MCP client's (or any other client's) OAuth token may issue tokens (pat.lua)
        "issue_via_agents": tokens_settings(identity)["issue_via_agents"],
        # Web sites whose pages may call XML/A and the REST API from a browser; none by default
        "cors": cors_settings(identity),
        # 401 on MCP points to the OAuth metadata (Protected Resource Metadata)
        "mcp_oauth": mcp_settings(identity)["oauth"],
        # XML/A and the API offer and accept Negotiate (Kerberos)
        "kerberos": kerberos_settings(identity) is not None,
        # Browser sessions and the Basic cache of the gateway (seconds)
        "policy": {key: policy[key] for key in ("session_idle", "session_max", "basic_cache", "basic_failure_cache")},
        "username_claim": username_claim,
        # Directory groups (LDAP group mapper) and groups sent by external identity providers
        "groups_claims": groups_claims,
        # Login straight at this identity provider instead of Keycloak's login page
        "default_idp": (identity.get("login") or {}).get("default_source"),
        # Sources a browser may pick with ?idp=<name>
        "idp_aliases": [] if direct else [s["name"] for s in sources_of(identity, "oidc", "saml")],
        # Authentication switched off: every request is this user in these groups
        "open_access": open_access_settings(identity),
        # A user in no group at all is forwarded in these
        "default_groups": default_groups_settings(identity),
        # Who may send EffectiveUserName (the Power BI gateway's accounts)
        "power_bi_gateway": power_bi_gateway_settings(identity),
    }


def write_gateway_config(identity, oidc=None, proxy=None, owner_check=None):
    config = gateway_config(identity)
    if owner_check:
        config["owner_check"] = owner_check
    if oidc:
        config["oidc"] = oidc
    if proxy:
        config["trusted_proxy"] = proxy
    os.makedirs(os.path.dirname(GATEWAY_CONFIG), exist_ok=True)
    tmp = GATEWAY_CONFIG + ".tmp"
    # May hold the OIDC client secret (oidc-direct): readable by root (the gateway's master) only
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(config, f, indent=2)
    os.chmod(tmp, 0o600)
    os.replace(tmp, GATEWAY_CONFIG)
    write_tokens_settings(identity)
    warn_removed_links(identity)
    if config["open_access"]["enabled"]:
        guest = config["open_access"]
        log(f"WARNING: authentication is OFF (open_access): everybody who reaches the server gets in "
            f"as {guest['user']} in {', '.join(guest['groups'])}, without logging in")
    if identity.get("roles") is not None:
        log("WARNING: identity.yml: the roles section (roles.mapping) is not used any more and is "
            "ignored: groups go to eMondrian by full path; server rights are in "
            "auth/security/security.properties, data roles in the schemas. Remove the section.")
    pbi = config["power_bi_gateway"]
    if pbi["accounts"] and any(n["prefix"] == 0 for n in pbi["networks"]):
        log("WARNING: power_bi_gateway.addresses holds a network of every address: EffectiveUserName is "
            "accepted from anywhere")
    if pbi["accounts"]:
        log(f"power_bi_gateway: EffectiveUserName accepted from {', '.join(pbi['accounts'])} only, at "
            f"{', '.join(pbi['addresses'])}; the viewers are looked up in Keycloak")
    log(f"gateway config written: mode {config['mode']}, groups forwarded by full path")
    return config


# --- commands ----------------------------------------------------------------------------------

def apply():
    identity = load_identity()
    gateway_config(identity)  # validate roles/claims (and kerberos, mcp, policy) before changing anything
    smtp_settings(identity)
    cors_settings(identity)
    if identity["mode"] == "trusted-proxy":
        proxy = proxy_config(identity)
        how = (f"JWT in {proxy['jwt_header']} signed with {proxy['jwks_url']}" if proxy["jwt_header"]
               else f"headers {proxy['user_header']} / {proxy['groups_header']}")
        log(f"trusted-proxy ({proxy['preset']}): {how}"
            f"{', from ' + ', '.join(proxy['addresses']) if proxy['addresses'] else ''}"
            f"{', with shared secret' if proxy['secret'] else ''} (no Keycloak)")
        apply_kerberos(None, identity)
        write_gateway_config(identity, proxy=proxy)
        log("identity.yml applied")
        return
    if identity["mode"] == "oidc-direct":
        source = identity["sources"][0]
        oidc = direct_config(source)
        log(f"source {source['name']}: the gateway is a client of {oidc['discovery_url']} (no Keycloak)")
        log(f"source {source['name']}: register at the provider: {PUBLIC_URL}/redirect_uri")
        if (identity.get("policy") or {}).keys() & {"token_lifetime", "lockout"}:
            log("policy: token_lifetime and lockout are the provider's business in mode oidc-direct; ignored")
        apply_kerberos(None, identity)  # writes "off": kerberos needs mode broker
        write_gateway_config(identity, oidc)
        log("identity.yml applied")
        return
    kc = Keycloak()
    kc.wait()
    realm = kc.call("GET", "")
    apply_realm_policy(kc, policy_settings(identity))
    ensure_user_profile(kc, identity)
    ensure_external_groups_claim(kc, identity)
    ensure_group_paths(kc)
    ensure_offline_access_scope(kc)
    ensure_gateway_client_urls(kc)
    apply_ldap_sources(kc, identity, realm["id"])
    apply_local_users(kc, identity)
    ensure_admins_realm_admin(kc)
    apply_password_policy(kc, policy_settings(identity))
    apply_smtp(kc, smtp_settings(identity))
    apply_email_uniqueness(kc, identity)
    apply_identity_providers(kc, identity)
    apply_mcp(kc, mcp_settings(identity))
    apply_kerberos(kc, identity)
    warn_plain_group_names(kc)
    warn_missing_default_groups(kc, identity)
    apply_kerberos_login(kc, identity)
    owner_check = ensure_owner_check_client(kc)
    write_gateway_config(identity, owner_check=owner_check)
    log("identity.yml applied")


def check(username=None):
    identity = load_identity()
    config = gateway_config(identity)
    if config["open_access"]["enabled"]:
        guest = config["open_access"]
        log(f"     | open_access | authentication is OFF: every request is {guest['user']} "
            f"({', '.join(guest['groups'])}); the sources below apply once it is switched off")
    if identity["mode"] == "trusted-proxy":
        try:
            proxy = proxy_config(identity)
        except ConfigError as e:
            log(f"FAIL | trusted_proxy | {e}")
            return 1
        if proxy["jwt_header"]:
            try:
                fetch_discovery({"name": "trusted_proxy"}, proxy["jwks_url"])
                log(f"OK   | trusted_proxy | the gateway reads the proxy's keys at {proxy['jwks_url']}")
            except ConfigError as e:
                log(f"FAIL | trusted_proxy | {e}")
                return 1
        log(f"     | trusted_proxy | user from {proxy['jwt_header'] or proxy['user_header']}, accepted from "
            f"{', '.join(proxy['addresses']) or 'any address (signed JWT)'}")
        log("     | users can only be checked by a request through the proxy")
        return 0
    if identity["mode"] == "oidc-direct":
        source = identity["sources"][0]
        try:
            oidc = direct_config(source)
        except ConfigError as e:
            log(f"FAIL | {source['name']} | {e}")
            return 1
        log(f"OK   | {source['name']} | the gateway reads {oidc['discovery_url']}")
        log(f"     | {source['name']} | redirect URI to register at the provider: {PUBLIC_URL}/redirect_uri")
        log(f"     | {source['name']} | access tokens accepted from {oidc['token_issuers']} for {oidc['token_audiences']}")
        log(f"     | {source['name']} | Basic (Excel, Power BI): "
            f"{'password grant at the provider' if oidc['password_grant'] else 'off (basic_password_grant: false)'}")
        log("     | users can only be checked by logging in (browser) or with a token")
        return 0
    kc = Keycloak()
    kc.wait(60)
    failures = 0
    providers = {c["name"]: c for c in kc.call("GET", "/components", query={"type": USER_STORAGE})}
    idps = {p["alias"]: p for p in kc.call("GET", "/identity-provider/instances")}
    for source in sources_of(identity, "oidc", "saml"):
        if source["name"] not in idps:
            log(f"FAIL | {source['name']} | not in Keycloak; run apply first")
            failures += 1
            continue
        url = (source.get("metadata_url") if source["type"] == "saml" else
               source.get("discovery_url") or source["issuer"].rstrip("/") + "/.well-known/openid-configuration")
        try:
            import_config(kc, source, source["type"], url)
            log(f"OK   | {source['name']} | Keycloak reads {url}")
        except ConfigError as e:
            log(f"FAIL | {source['name']} | {e}")
            failures += 1
        what = "redirect URI" if source["type"] == "oidc" else "SP metadata"
        log(f"     | {source['name']} | {what} to register at the provider: {broker_url(source)}")
    for source in sources_of(identity, "ldap"):
        component = providers.get(source["name"])
        if component is None:
            log(f"FAIL | {source['name']} | not in Keycloak; run apply first")
            failures += 1
            continue
        for action, label in (("testConnection", "connection"), ("testAuthentication", "bind as bind_dn")):
            body = {"action": action, "componentId": component["id"]}
            body.update({k: v[0] for k, v in component["config"].items()
                         if k in ("connectionUrl", "bindDn", "bindCredential", "useTruststoreSpi",
                                  "connectionTimeout", "startTls", "authType")})
            try:
                kc.call("POST", "/testLDAPConnection", body)
                log(f"OK   | {source['name']} | {label}")
            except ConfigError as e:
                log(f"FAIL | {source['name']} | {label}: {e}")
                failures += 1
    if username:
        try:
            users = kc.call("GET", "/users", query={"username": username, "exact": "true",
                                                    "briefRepresentation": "false"})
        except ConfigError as e:
            log(f"FAIL | user {username} | lookup failed; a broken source breaks lookups in all "
                f"sources, fix the failures above first ({e})")
            return failures + 1
        if not users:
            log(f"FAIL | user {username} | not found, or not allowed to log in (allowed_groups / user_filter)")
            failures += 1
        else:
            user = users[0]
            source = next((n for n, c in providers.items() if c["id"] == user.get("federationLink")),
                          "?" if user.get("federationLink") else next((x["name"] for x in sources_of(identity, "local")), "Keycloak"))
            groups = [g["path"] for g in kc.call("GET", f"/users/{user['id']}/groups")]
            attributes = user.get("attributes") or {}
            for s in sources_of(identity, "oidc", "saml"):
                groups += [f"/{s['name']}/{g}" for g in attributes.get(groups_attribute(s), [])]
            links = [l["identityProvider"] for l in kc.call("GET", f"/users/{user['id']}/federated-identity")]
            log(f"OK   | user {username} | source {source}, enabled {user['enabled']}, groups {groups}"
                f"{', linked to ' + ', '.join(links) if links else ''}")
            forwarded = groups or ["/" + g.strip("/") for g in config["default_groups"]]
            log(f"     | forwarded to eMondrian | X-Forwarded-User: {user['username']}  "
                f"X-Forwarded-Groups: {','.join(forwarded) or '(none)'}"
                f"{'  (default_groups)' if not groups and forwarded else ''}")
    if sources_of(identity, "oidc", "saml"):
        log("     | users of oidc/saml sources can only be checked by logging in "
            f"({PUBLIC_URL}/?idp=<source>) before they have an account; afterwards as above, with the groups"
            " their provider sent at their last login through it")
    return failures


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else "apply"
    try:
        if command == "apply":
            apply()
            return 0
        if command == "check":
            return 1 if check(sys.argv[2] if len(sys.argv) > 2 else None) else 0
        log(__doc__)
        return 2
    except ConfigError as e:
        log(f"ERROR: {e}")
        return 1


if __name__ == "__main__":
    sys.exit(main())
