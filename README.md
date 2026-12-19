# eMondrian Community

**eMondrian Community** is the free and open-source (OSS) edition of **eMondrian** — a ROLAP (Relational OLAP) server for multidimensional data analytics.

It provides an analytical layer on top of relational databases, allowing users to define OLAP cubes, execute MDX queries, and build analytical and BI applications using a transparent, SQL-based model.

📝 What's new: [Power BI and AI agents on your own semantic model](https://dev.to/sergeisemenkov/the-new-emondrian-power-bi-and-ai-agents-on-your-own-semantic-model-4nap)

---

## Key Features

- Execute MDX queries on relational databases
- Aggregate caching and query acceleration
- JDBC-based compatibility with multiple SQL databases
- Open and extensible architecture
- Sign-in through Keycloak, Active Directory or LDAP, with rights per group and data roles in the schemas
- MCP tools for AI agents, acting as the signed-in user

---

## Who Is This For

- BI developers and data engineers working with OLAP-style analytics
- Teams looking for an open-source analytical engine to embed or customize
- Organizations that prefer transparent, relational, and SQL-based analytical models

---

## Prerequisites

- Git
- Internet connection
- Windows 10/11 or a supported Linux distribution
- Administrator / `sudo` rights — needed to install Docker and to start containers
- **Port 80 must be free** — or pick another one. The web front door binds it, so an existing web server (IIS, Apache, nginx) will stop the setup; copy `.env.example` to `.env` and change `EMONDRIAN_PORT` there to use a different port instead (see [Quick Start](#quick-start))
- **One installation per Docker host.** The containers have fixed names (`emondrian_service`, `emondrian_entry`, `emondrian_auth_gateway`, ...), by which they find each other, so a second copy of this repository on the same host cannot run beside the first: it stops with "container name ... is already in use", or, from a directory of the same name, replaces the first one's containers. Use a separate host or virtual machine for a second installation (a test copy next to a production one, for instance).
- About **4 GB** of memory for the containers: the whole stack takes about 2.5 GB with the OnTime sample not loaded (eMondrian ~0.8 GB, Keycloak ~0.6 GB, ClickHouse ~0.5 GB, the rest ~0.6 GB), and ClickHouse needs 1–2 GB more with it. A host with **8 GB** RAM is comfortable
- About **4 GB** of free disk space, and roughly **1.5 GB** of downloads on the first run (container images, including the authentication gateway and Keycloak, plus a ~26 MB sample dataset that expands to ~230 MB on disk)

Docker is installed automatically by the quick-start script if it is not already available.

---

## Quick Start

Clone the repository:

```bash
git clone https://github.com/eMondrian/emondrian-community.git
cd emondrian-community
```

### Linux

```bash
./setup.sh
```

If the script has just installed Docker for you, your user is not in the `docker`
group yet. Log out and back in (or run `newgrp docker`) and start the script again.

### Windows

Run from PowerShell:

```powershell
powershell -ExecutionPolicy Bypass -File .\windows-setup.ps1
```

If WSL 2 is not installed or needs to be updated, the setup script may require a Windows restart. After restarting Windows, open PowerShell in the project directory and run the same command again:

```powershell
powershell -ExecutionPolicy Bypass -File .\windows-setup.ps1
```

The script installs Docker if needed, downloads a sample flight-data set, starts
the containers and loads the data. Expect a few minutes on the first run, most of
it spent downloading and building the authentication images. Re-running it is
safe — data already imported is skipped, settings already made are kept.

It starts the **whole stack**: the server, the web tools, ClickHouse, and the
authentication gateway with Keycloak and its database, switched off until you
turn it on. The setup writes `COMPOSE_FILE` to `.env`, so a later
`docker compose ...` in this directory includes all of it.

**The OnTime sample is optional.** It comes from the US Bureau of
Transportation Statistics (`transtats.bts.gov`), which does not always accept
connections. If the download fails the setup warns and carries on: everything
works, FoodMart has its data, and the OnTime catalog is empty. Skip it on
purpose with `./setup.sh --skip-ontime` (Windows: `-SkipOnTime`). Load it
later with:

```bash
./clickhouse/scripts/setup-ontime.sh --sample && docker compose up ontime-init
```

A copy of the BTS files elsewhere, with the same file names, can be used by
setting `ONTIME_BASE_URL` to its address for that command.

**Authentication starts switched off**: everybody who reaches the server gets in
without logging in, with all rights, so you can try everything at once. Switch it
on (no restart, no data lost) before others get access — see
[Authentication](#authentication):

```bash
./auth/scripts/authentication.sh on                 # Linux
.\auth\scripts\authentication.ps1 on               # Windows
```

Once started, open the main page in your browser:

```
http://localhost
```

If port 80 is already taken on your machine, set a different one before running
the script — copy `.env.example` to `.env` and change:

```
EMONDRIAN_PORT=8081
```

Every address below then uses that port, e.g. `http://localhost:8081/xmla`.
Start from the whole of `.env.example` rather than a `.env` with just this
line: the script warns about settings `.env` leaves out and uses their defaults.

---

## Endpoints

After startup, the following endpoints are available:

| Endpoint | What it is |
|---|---|
| `http://localhost` | Main page — links to the tools below |
| `http://localhost/xmla` | **XML/A endpoint** for BI tools and client applications |
| `http://localhost/api/v1` | **REST API** with JSON: catalogs, a cube's model, MDX and DAX queries as tables |
| `http://localhost/client/` | Browser OLAP client — explore the sample cubes without installing anything |
| `http://localhost/schema-editor/` | Schema editor — create and edit cubes in the browser |
| `http://localhost/catalog-editor/` | Catalog editor — data sources and catalogs the server publishes |
| `http://localhost/dashboard/` | Dashboards an AI agent builds through MCP — see below |
| `http://localhost/chat/` | eMondrian Chat, an AI assistant over the MCP server (opt-in) — see below |
| `http://localhost/logs/` | Server logs |
| `http://localhost/emondrian/mcp` | **MCP endpoint** for AI agents, streamable HTTP — see below |
| `http://localhost/emondrian/mcp/sse` | The same MCP server over the older HTTP+SSE transport |

The XMLA endpoint can be used to connect BI tools and client applications
such as Power BI, Excel, or custom MDX clients.

Systems that are not BI clients (backends, scripts, ETL and low-code tools) can use the **REST
API** at `/api/v1` instead: plain HTTP and JSON, with the same sign-in and the same row-level
security as XML/A, read-only and free. Requests, answers and limits: *REST API (JSON)* in
[auth/README.md](auth/README.md), and `/api/v1/openapi.json` on the server.

Web pages on another site may not call `/xmla` or `/api` from the browser unless their origin is
listed in `auth/identity.yml` (`cors.allowed_origins`); see *Browser pages on other sites* in
[auth/README.md](auth/README.md).

---

## Connect an AI agent (MCP)

The server speaks the Model Context Protocol, so an AI agent can list cubes, run
MDX or DAX, read the schema and tail the logs. The MCP server is part of the
eMondrian container — there is nothing extra to start.

It is served through the same front door as everything else, on port 80 (or
whatever `EMONDRIAN_PORT` is set to). Both MCP transports are available on the
same server, with the same tools: **streamable HTTP** at
`http://localhost/emondrian/mcp` (with or without the trailing slash), which is
what the current spec defines, and **HTTP+SSE** at
`http://localhost/emondrian/mcp/sse`, which is what older clients point at. To
turn MCP off, set `ENABLE_SERVICE_MCP=false` in `.env` and run
`docker compose up -d`.

Claude Code:

```bash
claude mcp add --transport http emondrian http://localhost/emondrian/mcp
claude mcp add --transport sse  emondrian http://localhost/emondrian/mcp/sse   # older clients
```

With authentication off (the default) no headers are needed. With it on, the
agent sends a user name and password as HTTP Basic, e.g.
`--header "Authorization: Basic $(printf '%s' 'jdoe:password' | base64)"` — see
[Authentication](#authentication).

The `/emondrian/` prefix is part of the URL and not a typo: on the SSE
transport the server's handshake tells the client to post back to
`/emondrian/mcp/message`, so the client has to reach that path on this origin.

Things to try once connected:

- *"List the catalogs on this server"* → FoodMart and OnTime
- *"Run this MDX on catalog FoodMart: SELECT {[Measures].[Org Salary]} ON 0 FROM [HR]"*
- *"Which Mondrian properties are set on this server?"*

**The MCP tools need no licence key.** A DAX query, `get_csdl` and the Power BI
report tools need a key including `DAX` — see [Licence keys](#licence-keys)
below. MDX over XML/A, the browser client and the editors need no key either.

Among the tools: `list_catalogs`, `get_schema`, `get_csdl`, `execute_query`,
`validate_schema`, `get_cube_authoring_guide`, `get_ossie_guide`, `validate_ossie`, `get_properties`, `save_schema`,
`save_catalog`, `delete_catalog`, `delete_schema`, `read_logs`, and for connecting a new database
`list_source_credentials`, `describe_source`, `validate_source_sql`,
`install_driver`, `list_drivers` and `list_shared_files` (see below). Several
read or **write** server state rather than query data — `save_schema`
overwrites a catalog's schema XML, `save_catalog` edits the catalog registry,
`delete_catalog` deletes a catalog together with its schema file, its synthetic
catalog and the generated data (permanently: keep your schemas in git), and
`install_driver` adds a JDBC driver to the server. With authentication off,
anyone who reaches the port has this access, so treat MCP access as
administrative access.

**Roles** (who sees which rows and measures) are read and written one at a time:
`list_roles`, `get_role`, `save_role`, `delete_role`, `set_default_role`, and `get_schema` with
`part` (`outline`, `roles`, `cube:<name>`) for a schema too large to read whole. `save_role`
writes nothing unless the schema with the new role loads. With authentication on, an
administrator's agent can check what a user will see with `as_user` on `execute_query` and
`describe_cube`.

`get_csdl` returns one cube's model as Power BI sees it — the same CSDL
document Power BI Desktop receives on a live connection, so an agent can write
Power BI report files that name fields the way the model does. It needs a
licence granting `DAX`.

### Apache Ossie semantic models

An agent can write a catalog's cube as an [Apache Ossie](https://github.com/apache/ossie)
semantic model (YAML or JSON: datasets, fields, relationships, metrics as SQL
aggregates), or build a cube from one. The agent translates; the server checks.
`get_ossie_guide` has the rules both ways, and `validate_ossie` checks a document
for a catalog: against the spec's JSON Schema (draft `0.3.0.dev0`), its names
against each other, every dataset, field and metric against the database, and
each metric's total against the matching measure's total from the cube. A
document can be passed as text or as `share:<file>`. Totals are compared only
on catalogs agents may read (not on `agentAccess="synthetic-only"` ones), and
only over the tables and views the cube is built on.

An Ossie model has no hierarchies, roles or row restrictions: a document exported
from a catalog does not carry its access rules. Converters available today still
write spec `0.2`; the guide says how to bring such a document to `0.3.0.dev0`.

### MCP traffic log

Every message between the MCP server and agents is written to
`logs/mcp-audit.log`, one JSON object per line, in both directions: who
connected (session, client name and version, user agent, client network), what
they asked (tool, catalog, cube, the MDX/DAX text) and what came back (status,
error, duration, size, row count). It is on by default; nothing has to be
installed.

- **Client addresses are truncated** before anything is written: IPv4 to /24,
  IPv6 to /48. The full address is never stored.
- **Secrets are redacted**: password-, token- and key-like arguments, `Password=`
  in connect strings, bearer credentials, PEM blocks, licence file names.
- **The log can't be read through MCP**: `read_logs` does not list it.
- **If logging can't keep up, MCP is not slowed down**: events are dropped and
  counted. Once a minute an `audit_stats` line reports `dropped_total`.
- The file rotates at 50 MB, and rotated files are deleted after 30 days.

Settings, as `-D` options added to `JAVA_TOOL_OPTIONS` in `docker-compose.yml`:

| Option | Default | |
|---|---|---|
| `emondrian.mcp.audit` | `metadata` | `off`, `metadata` (no arguments or results; the query text is kept), `full` (arguments and result text too) |
| `emondrian.mcp.audit.maxBody` | `65536` | bytes per body field; longer ones are cut and flagged `<field>_truncated` |
| `emondrian.mcp.audit.truncateIp` | `true` | `false` keeps full client addresses |
| `emondrian.mcp.audit.trustedProxies` | `127.0.0.0/8,::1/128` | proxies whose `X-Forwarded-For`/`X-Real-IP` is believed; add your front door's network |
| `emondrian.mcp.audit.fileMaxMb` / `fileMaxDays` | `50` / `30` | rotation |

An event looks like this, shortened:

```json
{"ts":"2026-10-29T18:06:48.178Z","event":"mcp","direction":"response","transport":"streamable",
 "session":"e939f111-…","client_name":"claude-code","client_ip":"203.0.113.0","principal":"anonymous",
 "method":"tools/call","tool":"execute_query","catalog":"FoodMart","rows":3,"duration_ms":15,
 "response_bytes":245,"status":"ok"}
```

Always present:
- `ts` (UTC);
- `event` (`mcp` or `audit_stats`);
- `method`, `status` (`ok`/`error`), `principal`.

When known, on `mcp` events:
- `direction` (`request`/`response`/`notification`), `session`, `rpc_id`;
- `client_name`/`client_version`/`protocol_version`, `client_ip`, `user_agent`;
- `tool`, `resource`, `prompt`, `catalog`, `cube`, `query`, `query_language`;
- `error_code` (a JSON-RPC code, `tool_error`, or `http_<status>`), `error_message`;
- `duration_ms`, `request_bytes`, `response_bytes`, `rows`;
- `args`/`result` (in `full` mode) or `arg_names` (in `metadata` mode).

**Shipping it to your own Loki or ELK.** Tail the file the way you would any JSON
log, and parse each line as JSON:
- **Labels and keyword fields:** use only `direction`, `method`, `tool` and
  `status`. Session, client and address are high-cardinality, so keep them in
  the body.
- **Timestamp:** take it from `ts`.

Examples:
- **Grafana Alloy or Promtail:** a file source on `logs/mcp-audit.log`, a JSON
  stage extracting those four fields as labels, and a timestamp stage on `ts`
  (RFC 3339).
- **Filebeat:** a `filestream` input with the `ndjson` parser
  (`target: ""`, `add_error_key: true`).

The Enterprise edition ships this already wired to Loki, with a Grafana
dashboard.

---

## Dashboards

The `dashboard` service serves dashboards at `http://localhost/dashboard/`:
filters shared by their widgets, pivots you can expand, and bar, line and pie
charts over your cubes. An agent connected to the MCP server builds them. Ask it,
for example, *"Build a dashboard of US flight punctuality from the OnTime cube:
flights and late arrivals by origin state, the on-time rate by month, and an
airline filter."* It reads `get_dashboard_authoring_guide`, checks its MDX and
calls `create_dashboard`, which runs every query once before saving and returns
the link. `update_dashboard`, `list_dashboards`, `get_dashboard` and
`delete_dashboard` do the rest; a changed dashboard keeps its earlier versions
under **History**.

A dashboard has a Style (colours, fonts, palette, the shape of buttons), set by
the agent or in the dashboard menu, and can use a shared Theme from the
**Themes** page; every save warns about colours that are hard to read.

Dashboards are kept in the `dashboard_data` volume. They need a key including
`DASHBOARD` (see [Licence keys](#licence-keys)), which the free evaluation key
includes; without one the page and the MCP tools say where to get it. With
authentication on, only logged-in users open them. Each visual's data is read by
the viewer's browser through the gateway, so the viewer's roles in the schemas
apply, and a save is checked as the person saving. A dashboard belongs to the
person who created it, who shares it with users, groups or everyone signed in,
to read or to change; administrators are `mondrian.security.dashboard.manage` in
the security file. To turn them off, set `ENABLE_SERVICE_DASHBOARD=false` in `.env` and run
`docker compose up -d`: the page goes off and the MCP dashboard tools say so.

---

## Chat

eMondrian Chat at `http://localhost/chat/` is an AI assistant: people ask in
plain words, and it describes the cubes, runs queries and builds or changes
dashboards through the MCP server, as the signed-in person. On a dashboard,
**Edit with AI** opens it beside the dashboard. The tables people see run in
their browser, as them. The agent itself reads what the administrator allows,
catalog by catalog: the real data (the default), only its synthetic twin, or
nothing (`agentAccess`, see [Synthetic catalogs](#synthetic-catalogs)).
Questions and what the agent reads go to the Claude API, the only call out of
the stack: switch catalogs to synthetic data when the model runs outside your
network. With a model inside it, synthetic data is not needed.

It is off by default. To turn it on, set `ENABLE_SERVICE_CHAT=true` and
`ANTHROPIC_API_KEY` in `.env`, then run `docker compose --profile chat up -d`.
It needs a licence key including `CHAT`. `CHAT_MODEL` and `CHAT_DAILY_TOKENS`
(per person and day) are optional. Conversations are kept in the `chat_data` volume.

---

## Sample Data

Two catalogs are ready after setup:

- **FoodMart** — the classic Mondrian demo schema, on an embedded HSQLDB database. No download, always present.
- **OnTime** — US domestic flight data from the [Bureau of Transportation Statistics](https://transtats.bts.gov/), in ClickHouse. The quick start loads **January 2022 only** (~537,000 rows), which is enough to explore and quick to import.

To load more of the OnTime data, run the dataset script and restart:

```bash
./clickhouse/scripts/setup-ontime.sh --year 2022        # one whole year
./clickhouse/scripts/setup-ontime.sh --year 2022 --months 1,2,3
./clickhouse/scripts/setup-ontime.sh --full             # every year — very large
docker compose up -d
```

Downloaded CSV files are kept in `clickhouse/datasets/ontime/`; delete them once
imported if you need the disk space.

---

## Creating Your Own Cube

Open the schema editor at `http://localhost/schema-editor/` to build a schema in
the browser, or edit the XML directly — the shipped schemas are in `schema/`, and
`schema/Foodmart.xml` includes an example role showing how access to a cube can be restricted.

Write new schemas in the **attribute model** (`<DimensionAttribute>`), as the
shipped ones are; `get_cube_authoring_guide` over MCP describes it. The classic
form, a dimension with no `<DimensionAttribute>`, is obsolete: it still loads
and answers MDX, but DAX and Power BI need the attribute model.

To point eMondrian at your own database, add a `<Catalog>` to `datasources.xml`
with a JDBC connect string and the path to your schema file. Inside a `<Catalog>`,
write `<DataSourceInfo>` **before** `<Definition>` — the parser reads those two
elements in order, and reversing them silently drops your connect string.

### Connecting a new database with an agent

An agent connected over MCP can register a catalog for your own database
(`save_catalog`). Three things on the server side support that:

- **Credentials go in `.env`, not in `datasources.xml`.** Add the database's
  user and password (or token) to `.env` as `EMONDRIAN_SRC_<NAME>_USER`,
  `EMONDRIAN_SRC_<NAME>_PASSWORD` or `EMONDRIAN_SRC_<NAME>_TOKEN`, then restart
  the server with `docker compose up -d`. A connect string names them as
  `${env:EMONDRIAN_SRC_SALES_PASSWORD}`, and the value is read only when a
  connection opens. `save_catalog` refuses a connect string that has a password
  or token written into it. MCP answers show `***` in place of these values.
  `list_source_credentials` shows which variables are set, never their values.
- **JDBC drivers** for databases the image does not include can be installed
  with `install_driver`, from Maven Central coordinates
  (`maven:org.postgresql:postgresql:42.7.4`) or from a file in the share. The
  jar's SHA-256 is required. Downloads are https only, from the hosts in
  `emondrian.drivers.allowedHosts` (Maven Central by default). Installed jars
  are kept in `drivers/` and loaded without a restart; `list_drivers` lists
  them.
- **What the agent sees of the data is an option, off by default.** By
  default an agent reads a catalog's data like any other client
  (`agentAccess="real"`). See [Synthetic catalogs](#synthetic-catalogs) for
  how to give agents only the schema and generated data instead.
  `describe_source` and `validate_source_sql` return structure only either way:
  tables, columns, types and keys, no rows. Excel, Power BI and the web client
  are never affected.
- **The share** is the `share/` directory next to `docker-compose.yml`,
  mounted read-only at `/share`. Put a file there (a driver jar from your
  vendor, for example) and an agent can use it as `share:drivers/x.jar`;
  `list_shared_files` lists what is there. Paths outside the share, `..` and
  links that lead out of it are refused.

### Synthetic catalogs

A synthetic catalog, `<Catalog> (synthetic)`, has a real catalog's cubes,
dimensions, measures and roles over generated data, so an agent can build and
test reports without seeing real numbers. Member names are generated
(`Store City 017`), member counts are the real ones rounded up to a power of
ten, and values are simple fixed amounts. A report built on the synthetic
catalog moves to the real one by changing only the catalog name.

It needs the synthetic module (`modules/emondrian-synthetic-*.jar`, included)
and a licence key that includes `SYNTHETIC`. Generated data goes to the bundled
ClickHouse, into `syn_*` databases, written and read by two users that
`setup.sh` creates with random passwords kept in `.env`
(`EMONDRIAN_SYN_WRITER_PASSWORD`, `EMONDRIAN_SYN_READER_PASSWORD`). Neither user
can read the real data in that ClickHouse (`default`, where OnTime is). If you
load a database of your own into it, add a `REVOKE` for it to
`clickhouse/init-scripts/init-synthetic.sh` and run `docker compose up -d`.

Nothing is generated on its own. Ask an agent, or call the MCP tool
`generate_synthetic_catalog` with `{"catalog": "FoodMart"}`, then
`synthetic_catalog_status` until it says `done`.

**Turning it on.** Agents still read real data until you say otherwise:

- For one catalog, add `agentAccess="synthetic-only"` to its `<Catalog>` in
  `datasources.xml`. It applies from the next MCP call. If it does not (some
  editors replace the file, and the container keeps seeing the old one), restart
  the eMondrian service. `generate_synthetic_catalog` with
  `"restrictSource": true` sets the attribute for you.
- For every catalog on the server, including ones added later, add
  `JAVA_TOOL_OPTIONS=-Demondrian.mcp.agentAccess=synthetic-only` to `.env` and run
  `docker compose up -d --force-recreate eMondrian`.

Then the structure tools (`get_schema`, `save_schema`, `validate_schema`,
`save_catalog`, `describe_source`, `validate_source_sql`) work on the real
catalog, and the tools that return values or member names refuse and point to
`<Catalog> (synthetic)`. `list_catalogs` marks such a catalog. Without the
synthetic module or its licence, the data tools still refuse. `delete_catalog`
refuses such a catalog, so an agent cannot delete it and register it again
without the rule: a person removes it from `datasources.xml`. Its
`<Catalog> (synthetic)` can still be deleted on its own.
`agentAccess="none"` hides a catalog from agents completely.

**Turning it off.** Remove the attribute (or set `agentAccess="real"`), or remove
the `JAVA_TOOL_OPTIONS` line from `.env` and run
`docker compose up -d --force-recreate eMondrian`. Where both are set, the
stricter one applies.

---

## Stopping and Resetting

```bash
docker compose stop          # stop, keep everything
docker compose up -d         # start again
docker compose down          # remove containers, keep the loaded data
docker compose down -v       # remove containers, the ClickHouse data and the users kept in Keycloak
```

`docker compose` includes the authentication services through `COMPOSE_FILE`
in `.env`, which the setup script writes.

The `logs/` directory is written by the container as `root`; removing it needs
`sudo`.

---

## Licence keys

Most of this edition needs no key. What each part needs:

| What you use | Key needed |
|---|---|
| MDX over `/xmla` — Excel, the browser OLAP client, any MDX client | **None.** Works out of the box |
| The schema and catalog editors, the logs page | **None** |
| **Power BI** (Connect live, DAX queries, CSDL metadata) | A key including **`DAX`** |
| **MCP tools** for AI agents | **None**, except the rows below |
| DAX through MCP `execute_query`, `get_csdl`, and the Power BI report tools (`make_project`, `make_page`, `make_visual`, `arrange_page`, `validate_report`) | A key including **`DAX`** — they work through the DAX module |
| Synthetic catalogs | A key including **`SYNTHETIC`** |
| **Dashboards** at `/dashboard/` | A key including **`DASHBOARD`** |

A free 30-day evaluation key includes `DAX`, `SYNTHETIC` and `DASHBOARD`:
**https://emondrian.com/license**

Keys issued before 9 November 2026 don't include `DASHBOARD` (before
8 November, not `SYNTHETIC` either): request a new one and put it beside the
old one, no restart needed.

Where it goes: put the `.lic` file into the **`modules/` folder next to
`docker-compose.yml`**, the same folder as the module jars. You can also
install it from the entry page at `http://localhost`.

**No licence change needs a restart.** For each module the server uses the
first key in `modules/` that is valid, includes that module and is within its
dates:

- A new key on a server without a valid one is used from the next request.
- An extension or a new key placed beside the current one takes over when the
  current one expires, without a gap. Old keys can stay in the folder: an
  expired or wrong-module key is skipped.
- An expiry takes effect at the expiry time.
- A deleted key, or one replaced by a key with fewer modules, stops counting
  within an hour.

Without a key, the licensed paths say what to do rather than failing opaquely —
for example `No eMondrian licence found. Put your .lic file into the modules/
folder …`, or `Your eMondrian licence expired on 2026-10-07. Request an
extension: …`. The file name and the technical reason go to the server log
(`logs/mondrian.log`), not to the client.

---

## Authentication

All traffic goes through an authentication gateway on `EMONDRIAN_PORT`, with
Keycloak checking user names and passwords: browsers log in on a login page,
Excel, Power BI, scripts and MCP agents send the user name and password (HTTP
Basic). Users come from Keycloak itself, from your Active Directory or another
LDAP directory, or both. Every user who logs in gets in; eMondrian receives the
user name and groups and decides the rest: server rights per group in
`auth/security/security.properties`, the one place they are read from, applied without a
restart (out of the box `/emondrian-admins` may do
everything, `/emondrian-editors` edit schemas, `/emondrian-viewers` read them), and
roles in the schemas decide which data each user sees. Groups are named by their
full path, `/emondrian-admins` or `/Sales/WebAppUsers`, never by a plain name.

The authentication gateway and Keycloak are part of every installation: setup always includes
them, and running `docker-compose.yml` alone, without them, is not supported.

**After setup, authentication is off**: anyone who can reach the server is the
user `guest` with all rights — they can query data, edit schemas, read logs and,
through MCP, overwrite schemas and install drivers. That is meant for trying
eMondrian on your own machine. Switch it on with
`./auth/scripts/authentication.sh on` (Windows: `.\auth\scripts\authentication.ps1 on`),
then log in as `admin` with the password `0` and choose a new one. It takes
effect at once, without a restart.

### Network access

While authentication is off, a new installation listens on this computer only:
`http://localhost` works, other computers cannot reach it. `EMONDRIAN_BIND` in `.env`
holds the address (`127.0.0.1`). When setup runs over SSH, or `PUBLIC_URL` names
another host, it asks who will use the server.

To let other computers in:

- **With logins (recommended):** `./auth/scripts/authentication.sh on`
  (Windows: `.\auth\scripts\authentication.ps1 on`). It also opens the server to
  the network (`EMONDRIAN_BIND=0.0.0.0`), restarting only the gateway for a few seconds.
- **Without logins:** set `EMONDRIAN_BIND=0.0.0.0` in `.env` and run `docker compose up -d`.
  Everybody on the network then has all rights.

`authentication.sh off` asks whether to keep the server to this computer again.
An installation whose `.env` has no `EMONDRIAN_BIND` listens on every network, as
it did when it was set up; setup then says so.

Before others connect, set `PUBLIC_URL` in `.env` to the address they open and
turn on HTTPS: without it passwords travel unencrypted, and the login page works
only in a browser on the server itself. Users, Active Directory, roles, HTTPS
and connecting each client: **[auth/README.md](auth/README.md)**.

Pages on other web sites cannot query `/xmla` or `/api` from a visitor's browser,
with authentication on or off, unless `cors.allowed_origins` in `auth/identity.yml`
lists their origin.

---

## License

EPL-1.0 — see `LICENSE` and `NOTICE` (the modules in `modules/` are proprietary).  

---

## Community, Commercial License and Enterprise

- **Community Edition** — free; the server is open source (EPL-1.0)
  - OLAP and MDX engine; Excel through XML/A; Schema Editor, Catalog Editor, OLAP Client
  - Authentication gateway with Keycloak: sign-in through Keycloak, Active Directory or LDAP;
    server rights per group; roles in the schemas decide which data each user sees
  - MCP tools for AI agents, acting as the signed-in user; OAuth for MCP; personal access
    tokens; an audit log of MCP traffic
  - HTTPS
  - Help through GitHub issues

- **Commercial License** — per server, per year
  - Keys for the DAX module (Power BI live connection), synthetic catalogs and dashboards
  - Updates and security fixes
  - Email support in business hours

- **Enterprise** — everything in the Commercial License, plus
  - Priority support
  - DAX compatibility work for your Power BI reports
  - Help with deployment, upgrades and performance tuning
  - A direct channel to the engineering team
  - Production, test and development environments

Prices and terms: https://emondrian.com/pricing

---

Maintained by the eMondrian Team at [BIS](https://bisolutions.dev/about)
