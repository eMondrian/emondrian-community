#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

DOCKER=(docker)

# --skip-ontime (or SKIP_ONTIME=1): do not download the OnTime sample data. The OnTime catalog is
# then empty; FoodMart works without it. A failed download has the same effect, with a warning.
SKIP_ONTIME="${SKIP_ONTIME:-0}"
for arg in "$@"; do
    case "$arg" in
        --skip-ontime) SKIP_ONTIME=1 ;;
        -h|--help)
            echo "Usage: ./setup.sh [--skip-ontime]"
            echo "  --skip-ontime  do not download the OnTime sample data (also: SKIP_ONTIME=1)"
            exit 0 ;;
        *) echo "Unknown option: $arg (try --help)" >&2; exit 1 ;;
    esac
done
ONTIME_NOTE=""

# ============================================================
# Helpers
# ============================================================

header() {
    echo
    echo "============================================================"
    echo "$1"
    echo "============================================================"
}

fail() {
    echo
    echo "ERROR: $1" >&2
    exit 1
}

run_as_root() {
    if [ "$(id -u)" -eq 0 ]; then
        "$@"
        return
    fi

    if command -v sudo >/dev/null 2>&1; then
        sudo "$@"
        return
    fi

    fail "Administrator/root privileges are required, but sudo is not available."
}

# ============================================================
# Host tools
# ============================================================

install_host_tools() {
    header "Checking host tools"

    local missing=0

    for command_name in curl unzip openssl; do
        if ! command -v "$command_name" >/dev/null 2>&1; then
            echo "$command_name: not found"
            missing=1
        else
            echo "$command_name: OK"
        fi
    done

    if [ "$missing" -eq 0 ]; then
        echo "Host tools: OK"
        return
    fi

    echo
    echo "Installing required host tools..."

    if command -v apt-get >/dev/null 2>&1; then
        run_as_root apt-get update
        run_as_root apt-get install -y \
            curl \
            unzip \
            openssl \
            ca-certificates

    elif command -v dnf >/dev/null 2>&1; then
        run_as_root dnf install -y \
            curl \
            unzip \
            openssl \
            ca-certificates

    elif command -v yum >/dev/null 2>&1; then
        run_as_root yum install -y \
            curl \
            unzip \
            openssl \
            ca-certificates

    elif command -v zypper >/dev/null 2>&1; then
        run_as_root zypper --non-interactive install \
            curl \
            unzip \
            openssl \
            ca-certificates

    elif command -v pacman >/dev/null 2>&1; then
        run_as_root pacman -Sy --noconfirm \
            curl \
            unzip \
            openssl \
            ca-certificates

    elif command -v apk >/dev/null 2>&1; then
        run_as_root apk add \
            curl \
            unzip \
            openssl \
            ca-certificates

    else
        fail "Could not detect a supported package manager. Install curl, unzip, openssl and ca-certificates manually."
    fi

    for command_name in curl unzip openssl; do
        if ! command -v "$command_name" >/dev/null 2>&1; then
            fail "$command_name is still unavailable after installation."
        fi
    done

    echo "Host tools installed successfully."
}

# ============================================================
# Docker
# ============================================================

install_docker() {
    header "Installing Docker"

    local installer

    installer="$(mktemp)"

    echo "Downloading the official Docker installation script..."

    if ! curl -fsSL https://get.docker.com -o "$installer"; then
        rm -f "$installer"
        fail "Failed to download the Docker installation script."
    fi

    echo "Installing Docker..."

    if [ "$(id -u)" -eq 0 ]; then
        if ! sh "$installer"; then
            rm -f "$installer"
            fail "Docker installation failed."
        fi
    else
        if ! command -v sudo >/dev/null 2>&1; then
            rm -f "$installer"
            fail "Docker installation requires administrator/root privileges."
        fi

        if ! sudo sh "$installer"; then
            rm -f "$installer"
            fail "Docker installation failed."
        fi
    fi

    rm -f "$installer"

    if ! command -v docker >/dev/null 2>&1; then
        fail "Docker installation completed, but the docker command was not found."
    fi

    echo "Docker installed successfully."
}

start_docker_daemon() {
    if docker info >/dev/null 2>&1; then
        return
    fi

    echo "Starting Docker daemon..."

    if command -v systemctl >/dev/null 2>&1; then
        run_as_root systemctl start docker || true
    elif command -v service >/dev/null 2>&1; then
        run_as_root service docker start || true
    fi

    local attempt

    for attempt in $(seq 1 30); do
        if docker info >/dev/null 2>&1; then
            return
        fi

        if command -v sudo >/dev/null 2>&1; then
            if sudo docker info >/dev/null 2>&1; then
                return
            fi
        fi

        sleep 1
    done
}

configure_docker_command() {
    if docker info >/dev/null 2>&1; then
        DOCKER=(docker)
        return
    fi

    if command -v sudo >/dev/null 2>&1; then
        if sudo docker info >/dev/null 2>&1; then
            DOCKER=(sudo docker)
            return
        fi
    fi

    if [ -S /var/run/docker.sock ]; then
        fail "Docker is installed and running, but this user is not allowed to talk to it.
If Docker was just installed, add yourself to the docker group and start a new session:

    sudo usermod -aG docker \$USER
    newgrp docker

Then run ./setup.sh again."
    fi

    fail "The Docker daemon is not available.
Start it and run ./setup.sh again, for example:

    sudo systemctl start docker"
}

ensure_docker() {
    header "Checking Docker"

    if ! command -v docker >/dev/null 2>&1; then
        echo "Docker: not found"
        install_docker
    else
        echo "Docker: found"
    fi

    start_docker_daemon
    configure_docker_command

    echo "Docker daemon: OK"

    if ! "${DOCKER[@]}" compose version >/dev/null 2>&1; then
        fail "Docker Compose plugin is not available."
    fi

    echo "Docker: $("${DOCKER[@]}" --version)"
    echo "Docker Compose: $("${DOCKER[@]}" compose version --short)"
}

# ============================================================
# Start
# ============================================================

header "eMondrian Community Quick Start"

echo "Operating system: $(uname -s)"
echo "Architecture: $(uname -m)"

# ============================================================
# Host dependencies
# ============================================================

install_host_tools

# ============================================================
# Validate project files
# ============================================================

header "Checking project files"

REQUIRED_FILES=(
    ".env.example"
    "docker-compose.yml"
    "docker-compose.auth.yml"
    "auth/scripts/init.sh"
    "datasources.xml"
    "schema/Foodmart.xml"
    "schema/OnTime.xml"
    "clickhouse/init-scripts/init-ontime.sh"
    "clickhouse/init-scripts/init-synthetic.sh"
    "clickhouse/scripts/setup-ontime.sh"
)

for file in "${REQUIRED_FILES[@]}"; do
    if [ ! -f "$file" ]; then
        fail "$file was not found."
    fi
done

echo "Project files: OK"

# ============================================================
# Prepare environment file
# ============================================================

if [ ! -f ".env" ]; then
    echo "Creating .env from .env.example..."

    cp .env.example .env
    ENV_CREATED=1

    echo ".env: created"
else
    echo ".env: already exists"
fi

# The read-only ClickHouse user eMondrian connects as, for a .env written before it existed.
if ! grep -qE "^[[:space:]]*EMONDRIAN_SRC_CLICKHOUSE_USER=[^[:space:]]" .env; then
    if grep -qE "^[[:space:]]*EMONDRIAN_SRC_CLICKHOUSE_USER=" .env; then
        sed -i.bak "s|^[[:space:]]*EMONDRIAN_SRC_CLICKHOUSE_USER=.*|EMONDRIAN_SRC_CLICKHOUSE_USER=emondrian_reader|" .env && rm -f .env.bak
    else
        printf '%s=%s\n' EMONDRIAN_SRC_CLICKHOUSE_USER emondrian_reader >> .env
    fi
    echo ".env: EMONDRIAN_SRC_CLICKHOUSE_USER set"
fi

# The ClickHouse and synthetic users' passwords: random, filled in once, kept afterwards.
for key in CLICKHOUSE_ADMIN_PASSWORD EMONDRIAN_SRC_CLICKHOUSE_PASSWORD EMONDRIAN_SYN_WRITER_PASSWORD EMONDRIAN_SYN_READER_PASSWORD; do
    if ! grep -qE "^[[:space:]]*${key}=[^[:space:]]" .env; then
        value=$(head -c 32 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 24)
        if grep -qE "^[[:space:]]*${key}=" .env; then
            sed -i.bak "s|^[[:space:]]*${key}=.*|${key}=${value}|" .env && rm -f .env.bak
        else
            printf '%s=%s\n' "$key" "$value" >> .env
        fi
        echo ".env: ${key} set"
    fi
done

# A .env written by hand often has only the line someone needed. Compose fills in
# the service switches it lacks, but say which settings are missing, so a value
# left out on purpose and one forgotten are not confused.
MISSING_ENV_KEYS=()

while IFS= read -r key; do
    # ENABLE_SERVICE_WEB_OLAP_CLIENT is the older name of ENABLE_SERVICE_OLAP_CLIENT.
    if [ "$key" = "ENABLE_SERVICE_OLAP_CLIENT" ] &&
        grep -qE '^[[:space:]]*ENABLE_SERVICE_WEB_OLAP_CLIENT[[:space:]]*=' .env; then
        continue
    fi

    if ! grep -qE "^[[:space:]]*${key}[[:space:]]*=" .env; then
        MISSING_ENV_KEYS+=("$key")
    fi
done < <(grep -oE '^[A-Z_]+=' .env.example | tr -d '=')

if [ "${#MISSING_ENV_KEYS[@]}" -gt 0 ]; then
    echo
    echo "WARNING: .env does not set: ${MISSING_ENV_KEYS[*]}"
    echo "Their defaults from .env.example apply. To change one, copy its line"
    echo "from .env.example into .env."
fi

# ============================================================
# Web front door port
# ============================================================

# Shell environment wins over .env, matching how Docker Compose itself
# resolves ${EMONDRIAN_PORT}.
if [ -z "${EMONDRIAN_PORT:-}" ] && [ -f ".env" ]; then
    EMONDRIAN_PORT="$(
        grep -E '^[[:space:]]*EMONDRIAN_PORT=' .env |
        tail -1 |
        cut -d= -f2- |
        tr -d '"'"'"'\r[:space:]'
    )"
fi

EMONDRIAN_PORT="${EMONDRIAN_PORT:-80}"

if ! [[ "$EMONDRIAN_PORT" =~ ^[0-9]+$ ]] || [ "$EMONDRIAN_PORT" -lt 1 ] || [ "$EMONDRIAN_PORT" -gt 65535 ]; then
    fail "EMONDRIAN_PORT must be a port number, got: $EMONDRIAN_PORT"
fi

export EMONDRIAN_PORT

WEB_URL="http://localhost:${EMONDRIAN_PORT}/"

if [ "$EMONDRIAN_PORT" = "80" ]; then
    WEB_BASE="http://localhost"
else
    WEB_BASE="http://localhost:${EMONDRIAN_PORT}"
fi

echo "Web front door port: $EMONDRIAN_PORT"

# ============================================================
# Authentication
# ============================================================

header "Preparing authentication"

# The authentication gateway and Keycloak run from the start, with authentication OFF
# (open_access in auth/identity.yml): everybody gets in without logging in. Switching it on
# later needs no restart: ./auth/scripts/authentication.sh on. Settings already in .env and an
# existing auth/identity.yml are kept, so a re-run changes nothing there.
if ! ./auth/scripts/init.sh --url "$WEB_BASE" --open --no-start; then
    fail "Could not prepare the authentication settings (.env, auth/identity.yml)."
fi

AUTH_STATE="$(./auth/scripts/authentication.sh status)"

# ============================================================
# Network access
# ============================================================

# Without authentication everybody who reaches the server has all rights. A new install therefore
# listens on this computer only (EMONDRIAN_BIND=127.0.0.1) until authentication is on. An existing
# .env is left as it is.
env_value() {
    { grep -E "^[[:space:]]*$1=" .env || true; } | tail -1 | cut -d= -f2-
}
set_env() {
    if grep -qE "^[[:space:]]*$1=" .env; then
        sed -i.bak "s|^[[:space:]]*$1=.*|$1=$2|" .env && rm -f .env.bak
    else
        printf '%s=%s\n' "$1" "$2" >> .env
    fi
}

AUTH_TURN_ON=0
OPEN_NETWORK_WARNING=0
if [ -z "$(env_value EMONDRIAN_BIND)" ] && [ "$AUTH_STATE" = off ]; then
    if [ "${ENV_CREATED:-0}" = 1 ]; then
        case "$(env_value PUBLIC_URL)" in
            http://localhost*|https://localhost*|http://127.0.0.1*|https://127.0.0.1*|"") remote=0 ;;
            *) remote=1 ;;
        esac
        [ -n "${SSH_CONNECTION:-}" ] && remote=1
        choice=3
        if [ "$remote" = 1 ] && [ -t 0 ]; then
            echo
            echo "Authentication is off: without a login everybody who reaches this server has all rights."
            echo "Who will use this server?"
            echo "  1) People on the network, with logins: switch authentication on now (recommended)"
            echo "  2) People on the network, without logins: everybody gets all rights"
            echo "  3) Only this computer (http://localhost)"
            read -r -p "Choose 1, 2 or 3 [1]: " choice
            choice="${choice:-1}"
        fi
        case "$choice" in
            1) set_env EMONDRIAN_BIND 0.0.0.0; AUTH_TURN_ON=1 ;;
            2) set_env EMONDRIAN_BIND 0.0.0.0 ;;
            *) set_env EMONDRIAN_BIND 127.0.0.1 ;;
        esac
        echo ".env: EMONDRIAN_BIND=$(env_value EMONDRIAN_BIND)"
    else
        OPEN_NETWORK_WARNING=1
    fi
fi
export EMONDRIAN_BIND="$(env_value EMONDRIAN_BIND)"

# ============================================================
# Make scripts executable
# ============================================================

chmod +x \
    clickhouse/scripts/setup-ontime.sh \
    clickhouse/init-scripts/init-ontime.sh

# ============================================================
# Docker
# ============================================================

ensure_docker

# ============================================================
# Validate Docker Compose
# ============================================================

header "Checking Docker Compose configuration"

if ! "${DOCKER[@]}" compose config >/dev/null; then
    fail "docker-compose.yml is invalid."
fi

echo "Docker Compose configuration: OK"

# ============================================================
# Download OnTime sample
# ============================================================

header "Preparing OnTime sample dataset"

if [ "$SKIP_ONTIME" = "1" ]; then
    echo "Skipped (--skip-ontime): the OnTime catalog will be empty."
    ONTIME_NOTE="skipped"
elif ! ./clickhouse/scripts/setup-ontime.sh --sample; then
    echo
    echo "WARNING: The OnTime sample data could not be downloaded (the BTS site may be"
    echo "unreachable). Setup continues; the OnTime catalog will be empty, FoodMart is not"
    echo "affected. To load it later:"
    echo "  ./clickhouse/scripts/setup-ontime.sh --sample && docker compose up ontime-init"
    ONTIME_NOTE="download failed"
fi

# ============================================================
# Start containers
# ============================================================

header "Starting containers"

# Refuse early if something else holds the port. Without this the failure
# arrives either as a raw compose bind error or, worse, as a timeout further
# down that blames the wrong thing. A container of ours already holding it is
# fine - that is just a re-run.
if (echo >"/dev/tcp/127.0.0.1/$EMONDRIAN_PORT") 2>/dev/null; then

    # Our own web container already on this port is just a re-run. Compare the
    # actual published binding, not merely whether the container is up: with a
    # changed EMONDRIAN_PORT it is up on the *old* port and the new one may
    # still belong to something else.
    OWN_BINDING="$("${DOCKER[@]}" compose port auth_gateway 80 2>/dev/null || true)"

    case "$OWN_BINDING" in
        *:"$EMONDRIAN_PORT")
            ;;
        *)
            fail "Port $EMONDRIAN_PORT is already in use by another program.

Free it, or pick a different port by setting EMONDRIAN_PORT in .env:

    EMONDRIAN_PORT=8081

Then run ./setup.sh again."
            ;;
    esac
fi

# Create the bind-mounted directories first. Left to Docker they are created as
# root, and then the clone cannot be deleted without sudo.
mkdir -p logs drivers share


# The first run builds the authentication images (a few minutes); later runs reuse them
if ! "${DOCKER[@]}" compose up -d --build; then
    echo
    echo "Docker Compose failed."

    echo
    echo "ClickHouse logs:"
    "${DOCKER[@]}" compose logs --tail=50 clickhouse || true

    echo
    echo "OnTime initialization logs:"
    "${DOCKER[@]}" compose logs ontime-init || true

    echo
    echo "eMondrian logs:"
    "${DOCKER[@]}" compose logs --tail=50 eMondrian || true

    echo
    echo "Authentication logs:"
    "${DOCKER[@]}" compose logs --tail=30 keycloak auth-config auth_gateway || true

    fail "Failed to start eMondrian Community."
fi

# ============================================================
# Verify ClickHouse
# ============================================================

header "Checking ClickHouse"

if ! "${DOCKER[@]}" compose exec -T clickhouse \
    clickhouse-client \
    --query="SELECT 1" \
    >/dev/null; then

    "${DOCKER[@]}" compose logs --tail=50 clickhouse || true

    fail "ClickHouse is not available."
fi

echo "ClickHouse: OK"

# ============================================================
# Verify OnTime initialization
# ============================================================

echo "Checking OnTime initialization..."

ONTIME_INIT_CONTAINER="$(
    "${DOCKER[@]}" compose ps -aq ontime-init
)"

if [ -z "$ONTIME_INIT_CONTAINER" ]; then
    fail "OnTime initialization container was not created."
fi

# The server no longer waits for it, so "compose up -d" can return while it is still loading.
for _ in $(seq 1 1800); do
    [ "$("${DOCKER[@]}" inspect --format='{{.State.Status}}' "$ONTIME_INIT_CONTAINER")" = "exited" ] && break
    sleep 1
done

ONTIME_EXIT_CODE="$(
    "${DOCKER[@]}" inspect \
        --format='{{.State.ExitCode}}' \
        "$ONTIME_INIT_CONTAINER"
)"

if [ "$ONTIME_EXIT_CODE" != "0" ]; then
    echo
    "${DOCKER[@]}" compose logs ontime-init || true

    fail "OnTime initialization failed with exit code $ONTIME_EXIT_CODE."
fi

echo "OnTime initialization: OK"

# ============================================================
# Verify OnTime data
# ============================================================

ONTIME_ROWS="$(
    "${DOCKER[@]}" compose exec -T clickhouse \
        clickhouse-client \
        --query="SELECT count() FROM ontime" |
        tr -d '[:space:]'
)"

if [ -z "$ONTIME_ROWS" ]; then
    fail "Could not read the OnTime row count."
fi

if ! [[ "$ONTIME_ROWS" =~ ^[0-9]+$ ]]; then
    fail "Unexpected OnTime row count: $ONTIME_ROWS"
fi

if [ "$ONTIME_ROWS" -eq 0 ]; then
    if [ -z "$ONTIME_NOTE" ]; then
        fail "OnTime table does not contain any rows."
    fi
    echo "OnTime table is empty ($ONTIME_NOTE)."
fi

echo "OnTime rows: $ONTIME_ROWS"

# ============================================================
# Wait for eMondrian
# ============================================================

header "Waiting for eMondrian"

MAX_ATTEMPTS=120

for attempt in $(seq 1 "$MAX_ATTEMPTS"); do
    EMONDRIAN_CONTAINER="$(
        "${DOCKER[@]}" compose ps -q eMondrian
    )"

    if [ -z "$EMONDRIAN_CONTAINER" ]; then
        "${DOCKER[@]}" compose logs --tail=100 eMondrian || true
        fail "eMondrian container was not created."
    fi

    HEALTH="$(
        "${DOCKER[@]}" inspect \
            --format='{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' \
            "$EMONDRIAN_CONTAINER"
    )"

    if [ "$HEALTH" = "healthy" ]; then
        break
    fi

    if \
        [ "$HEALTH" = "unhealthy" ] ||
        [ "$HEALTH" = "exited" ] ||
        [ "$HEALTH" = "dead" ]; then

        echo
        "${DOCKER[@]}" compose logs --tail=100 eMondrian || true

        fail "eMondrian failed to start. Status: $HEALTH."
    fi

    if [ "$attempt" -eq "$MAX_ATTEMPTS" ]; then
        echo
        "${DOCKER[@]}" compose logs --tail=100 eMondrian || true

        fail "eMondrian did not become healthy after $MAX_ATTEMPTS seconds."
    fi

    sleep 1
done

echo "eMondrian: healthy"

# ============================================================
# Wait for the web front door
# ============================================================

header "Waiting for the web interface"

MAX_ATTEMPTS=60

for attempt in $(seq 1 "$MAX_ATTEMPTS"); do
    if curl -fs -o /dev/null "$WEB_URL"; then
        break
    fi

    if [ "$attempt" -eq "$MAX_ATTEMPTS" ]; then
        echo
        "${DOCKER[@]}" compose logs --tail=50 emondrian_entry || true

        echo
        echo "The engine is running, but $WEB_URL is not responding."
        echo "Common causes: the web container failed to start (see its log above),"
        echo "or another program is already using port $EMONDRIAN_PORT."

        fail "The web interface did not come up after $MAX_ATTEMPTS seconds."
    fi

    sleep 1
done

echo "Web interface: OK"

# The main page answers even when .env turns the server's routes off, so check
# /xmla itself: a 404 there means BI tools cannot connect.
XMLA_STATUS="$(curl -s -o /dev/null -w '%{http_code}' "$WEB_BASE/xmla" || true)"

if [ "$XMLA_STATUS" = "404" ] || [ "$XMLA_STATUS" = "000" ]; then
    echo
    "${DOCKER[@]}" compose logs --tail=50 emondrian_entry || true

    fail "$WEB_BASE/xmla is not available (HTTP $XMLA_STATUS).
Check ENABLE_SERVICE_EMONDRIAN in .env: it must be true, or left out.
Then run ./setup.sh again."
fi

echo "XMLA endpoint: OK"

# ============================================================
# Finished
# ============================================================

header "eMondrian Community is ready"

echo "Web interface:"
echo "  $WEB_BASE"
echo

echo "XMLA endpoint:"
echo "  $WEB_BASE/xmla"
echo

echo "Available catalogs:"
echo "  - FoodMart"
echo "  - OnTime"
echo

echo "OnTime rows:"
if [ -n "$ONTIME_NOTE" ] && [ "$ONTIME_ROWS" -eq 0 ]; then
    echo "  0 - sample data $ONTIME_NOTE. To load it:"
    echo "  ./clickhouse/scripts/setup-ontime.sh --sample && docker compose up ontime-init"
else
    echo "  $ONTIME_ROWS"
fi
echo

if [ "$AUTH_TURN_ON" = 1 ]; then
    ./auth/scripts/authentication.sh on > /dev/null
    AUTH_STATE=on
    echo "Authentication: switched ON, as you chose. Log in as admin, first password 0"
    echo "(you choose a new one at once)."
    echo
fi

if [ "$AUTH_STATE" = off ]; then
    echo "Authentication: OFF - everybody who reaches this server gets in without"
    echo "logging in, with all rights. Excel: Windows authentication, no password."
    echo "  Switch it on (no restart):  ./auth/scripts/authentication.sh on"
    echo "  Then log in as admin, first password 0 (you choose a new one at once)."
    if [ "$(env_value EMONDRIAN_BIND)" = 127.0.0.1 ]; then
        echo
        echo "Network access: this computer only (http://localhost), because authentication is off."
        echo "  For other computers: ./auth/scripts/authentication.sh on (recommended), or set"
        echo "  EMONDRIAN_BIND=0.0.0.0 in .env and run docker compose up -d (everybody on the"
        echo "  network then gets all rights)."
    elif [ "$OPEN_NETWORK_WARNING" = 1 ] || [ "$(env_value EMONDRIAN_BIND)" = 0.0.0.0 ]; then
        echo
        echo "WARNING: this server is open to the network without logins: everybody who reaches"
        echo "  it has all rights. Switch authentication on (./auth/scripts/authentication.sh on),"
        echo "  or set EMONDRIAN_BIND=127.0.0.1 in .env and run docker compose up -d to keep it to"
        echo "  this computer."
    fi
else
    echo "Authentication: ON - log in with your user name and password."
    echo "  Switch it off (no restart): ./auth/scripts/authentication.sh off"
    case "$({ grep -E '^PUBLIC_URL=' .env || true; } | tail -1 | cut -d= -f2-)" in
        http://localhost*|http://127.0.0.1*|https://*|"") ;;
        *) echo "  MCP agents that log in with OAuth from other machines need HTTPS: auth/README.md, HTTPS." ;;
    esac
fi
echo

echo "Containers:"
"${DOCKER[@]}" compose ps

echo