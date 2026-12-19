# -SkipOnTime: do not download the OnTime sample data. The OnTime catalog is then empty; FoodMart
# works without it. A failed download has the same effect, with a warning.
param(
    [switch]$SkipOnTime
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $ScriptDir

$OnTimeSetup = Join-Path $ScriptDir "clickhouse\scripts\setup-ontime.ps1"

$DockerInstalledByScript = $false

function Write-Header {
    param([string]$Text)

    Write-Host ""
    Write-Host "============================================================"
    Write-Host $Text
    Write-Host "============================================================"
}

function Fail {
    param([string]$Message)

    Write-Host ""
    Write-Host "ERROR: $Message" -ForegroundColor Red
    exit 1
}

function Get-WslVersion {
    # Preferred method:
    # read the installed WSL package version directly.
    # This avoids problems with localized Windows output
    # and Windows PowerShell 5.1 console encoding.
    try {
        $WslPackage = Get-AppxPackage `
            -Name "MicrosoftCorporationII.WindowsSubsystemForLinux" `
            -ErrorAction SilentlyContinue |
            Sort-Object Version -Descending |
            Select-Object -First 1

        if (
            $null -ne $WslPackage -and
            $null -ne $WslPackage.Version
        ) {
            return [version]$WslPackage.Version.ToString()
        }
    }
    catch {
        # Fall back to wsl.exe below.
    }

    # Fallback method.
    try {
        $Output = & wsl.exe --version 2>&1

        if ($LASTEXITCODE -ne 0) {
            return $null
        }

        # Windows PowerShell 5.1 may preserve NUL characters
        # in output produced by native Windows applications.
        $Text = (($Output -join "`n") -replace "`0", "")

        $Match = [regex]::Match(
            $Text,
            '\d+\.\d+\.\d+(?:\.\d+)?'
        )

        if (-not $Match.Success) {
            return $null
        }

        return [version]$Match.Value
    }
    catch {
        return $null
    }
}

function Invoke-ElevatedWsl {
    param(
        [string[]]$Arguments
    )

    try {
        $Process = Start-Process `
            -FilePath "wsl.exe" `
            -Verb RunAs `
            -Wait `
            -PassThru `
            -ArgumentList $Arguments

        return $Process.ExitCode
    }
    catch {
        Fail "Administrator permission is required to configure WSL."
    }
}

function Ensure-Wsl {
    Write-Header "Checking WSL 2"

    $MinimumVersion = [version]"2.1.5"
    $WslVersion = Get-WslVersion

    if ($null -eq $WslVersion) {
        Write-Host "WSL: not installed or too old"
        Write-Host "Installing WSL without an additional Linux distribution..."

        $ExitCode = Invoke-ElevatedWsl @(
            "--install",
            "--no-distribution"
        )

        if ($ExitCode -ne 0 -and $ExitCode -ne 3010) {
            Fail "WSL installation failed with exit code $ExitCode."
        }

        $WslVersion = Get-WslVersion

        if ($ExitCode -eq 3010 -or $null -eq $WslVersion) {
            Write-Host ""
            Write-Host "WSL installation requires a Windows restart."
            Write-Host ""
            Write-Host "Restart Windows and run this command again:"
            Write-Host ""
            Write-Host "  powershell -ExecutionPolicy Bypass -File .\windows-setup.ps1"
            Write-Host ""
            exit 0
        }
    }

    if ($WslVersion -lt $MinimumVersion) {
        Write-Host "WSL version: $WslVersion"
        Write-Host "Updating WSL..."

        $ExitCode = Invoke-ElevatedWsl @(
            "--update"
        )

        if ($ExitCode -ne 0 -and $ExitCode -ne 3010) {
            Fail "WSL update failed with exit code $ExitCode."
        }

        $WslVersion = Get-WslVersion

        if (
            $ExitCode -eq 3010 -or
            $null -eq $WslVersion
        ) {
            Write-Host ""
            Write-Host "WSL update requires a Windows restart."
            Write-Host ""
            Write-Host "Restart Windows and run:"
            Write-Host ""
            Write-Host "  powershell -ExecutionPolicy Bypass -File .\windows-setup.ps1"
            Write-Host ""
            exit 0
        }

        if ($WslVersion -lt $MinimumVersion) {
            Fail "WSL version $WslVersion is too old. Docker Desktop requires WSL $MinimumVersion or newer."
        }
    }

    Write-Host "WSL version: $WslVersion"
    Write-Host "WSL: OK"
}

function Refresh-DockerPath {
    $PossiblePaths = @(
        (Join-Path $env:LOCALAPPDATA "Programs\DockerDesktop\resources\bin"),
        (Join-Path $env:ProgramFiles "Docker\Docker\resources\bin")
    )

    foreach ($Path in $PossiblePaths) {
        if (
            (Test-Path $Path) -and
            ($env:Path -notlike "*$Path*")
        ) {
            $env:Path = "$Path;$env:Path"
        }
    }
}

function Get-DockerDesktopExecutable {
    $PossiblePaths = @(
        (Join-Path $env:LOCALAPPDATA "Programs\DockerDesktop\Docker Desktop.exe"),
        (Join-Path $env:ProgramFiles "Docker\Docker\Docker Desktop.exe")
    )

    foreach ($Path in $PossiblePaths) {
        if (Test-Path $Path) {
            return $Path
        }
    }

    return $null
}

function Test-DockerDaemon {
    try {
        & docker info *> $null

        return ($LASTEXITCODE -eq 0)
    }
    catch {
        return $false
    }
}

function Install-DockerDesktop {
    Write-Header "Installing Docker Desktop"

    if ($env:PROCESSOR_ARCHITECTURE -ne "AMD64") {
        Fail "Automatic Windows setup currently supports x86_64/AMD64 PCs only."
    }

    Write-Host "Docker Desktop will be installed in per-user mode."
    Write-Host "The WSL 2 backend and Linux containers will be used."
    Write-Host ""
    Write-Host "Continuing means accepting the Docker Subscription Service Agreement."
    Write-Host ""

    $Answer = Read-Host "Install Docker Desktop and accept its license? [y/N]"

    if (
        $Answer -ne "y" -and
        $Answer -ne "Y" -and
        $Answer -ne "yes" -and
        $Answer -ne "YES"
    ) {
        Fail "Docker Desktop installation was cancelled."
    }

    $Installer = Join-Path `
        $env:TEMP `
        "Docker Desktop Installer.exe"

    $InstallerUrl = `
        "https://desktop.docker.com/win/main/amd64/Docker%20Desktop%20Installer.exe"

    Write-Host "Downloading Docker Desktop..."

    $OldProgressPreference = $ProgressPreference
    $ProgressPreference = "SilentlyContinue"

    try {
        Invoke-WebRequest `
            -Uri $InstallerUrl `
            -OutFile $Installer `
            -UseBasicParsing `
            -ErrorAction Stop
    }
    catch {
        $ProgressPreference = $OldProgressPreference

        if (Test-Path $Installer) {
            Remove-Item $Installer -Force -ErrorAction SilentlyContinue
        }

        Fail "Failed to download Docker Desktop: $($_.Exception.Message)"
    }

    $ProgressPreference = $OldProgressPreference

    Write-Host "Installing Docker Desktop..."

    try {
        $Process = Start-Process `
            -FilePath $Installer `
            -Wait `
            -PassThru `
            -ArgumentList @(
                "install",
                "--user",
                "--quiet",
                "--accept-license",
                "--backend=wsl-2",
                "--no-windows-containers"
            )
    }
    catch {
        Remove-Item $Installer -Force -ErrorAction SilentlyContinue
        Fail "Failed to start Docker Desktop installer: $($_.Exception.Message)"
    }

    Remove-Item $Installer -Force -ErrorAction SilentlyContinue

    if ($Process.ExitCode -ne 0) {
        Fail "Docker Desktop installation failed with exit code $($Process.ExitCode)."
    }

    $script:DockerInstalledByScript = $true

    Refresh-DockerPath

    if (-not (Get-Command docker.exe -ErrorAction SilentlyContinue)) {
        Fail "Docker Desktop was installed, but docker.exe could not be found."
    }

    Write-Host "Docker Desktop installed successfully."
}

function Ensure-DockerDesktop {
    Write-Header "Checking Docker"

    Refresh-DockerPath

    $DockerCommand = Get-Command docker.exe -ErrorAction SilentlyContinue
    $DockerDesktop = Get-DockerDesktopExecutable

    if ($null -eq $DockerCommand -and $null -eq $DockerDesktop) {
        Write-Host "Docker Desktop: not found"

        Install-DockerDesktop

        return
    }

    if ($null -eq $DockerDesktop) {
        if (Test-DockerDaemon) {
            Write-Host "Docker daemon is already available."
            return
        }

        Write-Host "Docker CLI was found, but Docker Desktop was not."
        Write-Host "Installing Docker Desktop..."

        Install-DockerDesktop
        return
    }

    Write-Host "Docker Desktop: found"
}

function Start-DockerDesktopAndWait {
    Write-Host "Checking Docker daemon..."

    Refresh-DockerPath

    if (Test-DockerDaemon) {
        Write-Host "Docker daemon: OK"
        return
    }

    $DockerDesktop = Get-DockerDesktopExecutable

    if ($null -eq $DockerDesktop) {
        Fail "Docker Desktop executable was not found."
    }

    Write-Host "Starting Docker Desktop..."

    Start-Process `
        -FilePath $DockerDesktop `
        | Out-Null

    $MaxAttempts = 300

    for ($Attempt = 1; $Attempt -le $MaxAttempts; $Attempt++) {
        if (Test-DockerDaemon) {
            Write-Host "Docker daemon: OK"
            return
        }

        if (($Attempt % 10) -eq 0) {
            Write-Host "Waiting for Docker Desktop... ${Attempt}s"
        }

        Start-Sleep -Seconds 1
    }

    Write-Host ""
    Write-Host "Docker Desktop did not become ready."
    Write-Host "If WSL was installed or enabled for the first time, restart Windows"
    Write-Host "and run windows-setup.ps1 again."
    Write-Host ""

    Fail "Docker daemon did not become ready after $MaxAttempts seconds."
}

function Ensure-DockerCompose {
    & docker compose version *> $null

    if ($LASTEXITCODE -ne 0) {
        Fail "Docker Compose plugin is not available."
    }

    Write-Host "Docker: $(& docker --version)"
    Write-Host "Docker Compose: $(& docker compose version --short)"
}

# ============================================================
# Start
# ============================================================

Write-Header "eMondrian Community Quick Start"

if ($env:OS -ne "Windows_NT") {
    Fail "This script is intended for Windows. Use setup.sh on Linux."
}

if ($PSVersionTable.PSVersion.Major -lt 5) {
    Fail "PowerShell 5.1 or newer is required."
}

try {
    $Os = Get-CimInstance Win32_OperatingSystem

    Write-Host "Windows: $($Os.Caption)"
    Write-Host "Version: $($Os.Version)"
}
catch {
    Write-Host "Windows detected."
}

Write-Host "Architecture: $env:PROCESSOR_ARCHITECTURE"

# ============================================================
# Validate project files
# ============================================================

Write-Header "Checking project files"

$RequiredFiles = @(
    ".env.example",
    "docker-compose.yml",
    "docker-compose.auth.yml",
    "auth\scripts\authentication.ps1",
    "datasources.xml",
    "schema\Foodmart.xml",
    "schema\OnTime.xml",
    "clickhouse\init-scripts\init-ontime.sh",
    "clickhouse\init-scripts\init-synthetic.sh",
    "clickhouse\scripts\setup-ontime.ps1"
)

foreach ($File in $RequiredFiles) {
    $FullPath = Join-Path $ScriptDir $File

    if (-not (Test-Path $FullPath)) {
        Fail "$File was not found."
    }
}

Write-Host "Project files: OK"

# ============================================================
# Prepare environment file
# ============================================================

$EnvFile = Join-Path $ScriptDir ".env"
$EnvExample = Join-Path $ScriptDir ".env.example"

if (-not (Test-Path $EnvFile)) {
    Write-Host "Creating .env from .env.example..."

    Copy-Item `
        -Path $EnvExample `
        -Destination $EnvFile
    $EnvCreated = $true

    Write-Host ".env: created"
}
else {
    Write-Host ".env: already exists"
}

# The read-only ClickHouse user eMondrian connects as, for a .env written before it existed.
$Lines = @(Get-Content -Path $EnvFile)
if (-not ($Lines | Where-Object { $_ -match "^\s*EMONDRIAN_SRC_CLICKHOUSE_USER=\S" })) {
    if ($Lines | Where-Object { $_ -match "^\s*EMONDRIAN_SRC_CLICKHOUSE_USER=" }) {
        $Lines = $Lines | ForEach-Object { if ($_ -match "^\s*EMONDRIAN_SRC_CLICKHOUSE_USER=") { "EMONDRIAN_SRC_CLICKHOUSE_USER=emondrian_reader" } else { $_ } }
    }
    else {
        $Lines += "EMONDRIAN_SRC_CLICKHOUSE_USER=emondrian_reader"
    }
    Set-Content -Path $EnvFile -Value $Lines
    Write-Host ".env: EMONDRIAN_SRC_CLICKHOUSE_USER set"
}

# The ClickHouse and synthetic users' passwords: random, filled in once, kept afterwards.
foreach ($Key in @("CLICKHOUSE_ADMIN_PASSWORD", "EMONDRIAN_SRC_CLICKHOUSE_PASSWORD", "EMONDRIAN_SYN_WRITER_PASSWORD", "EMONDRIAN_SYN_READER_PASSWORD")) {
    $Lines = @(Get-Content -Path $EnvFile)
    if (-not ($Lines | Where-Object { $_ -match "^\s*$Key=\S" })) {
        $Bytes = New-Object byte[] 48
        [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($Bytes)
        $Value = (([Convert]::ToBase64String($Bytes)) -replace '[^A-Za-z0-9]', '').Substring(0, 24)
        if ($Lines | Where-Object { $_ -match "^\s*$Key=" }) {
            $Lines = $Lines | ForEach-Object { if ($_ -match "^\s*$Key=") { "$Key=$Value" } else { $_ } }
        }
        else {
            $Lines += "$Key=$Value"
        }
        Set-Content -Path $EnvFile -Value $Lines
        Write-Host ".env: $Key set"
    }
}

# A .env written by hand often has only the line someone needed. Compose fills in
# the service switches it lacks, but say which settings are missing, so a value
# left out on purpose and one forgotten are not confused.
$EnvLines = Get-Content -Path $EnvFile
$MissingEnvKeys = @()

foreach ($ExampleLine in (Get-Content -Path $EnvExample)) {
    if ($ExampleLine -notmatch '^([A-Z_]+)=') {
        continue
    }

    $Key = $Matches[1]

    # ENABLE_SERVICE_WEB_OLAP_CLIENT is the older name of ENABLE_SERVICE_OLAP_CLIENT.
    if (
        $Key -eq "ENABLE_SERVICE_OLAP_CLIENT" -and
        ($EnvLines -match '^\s*ENABLE_SERVICE_WEB_OLAP_CLIENT\s*=')
    ) {
        continue
    }

    if (-not ($EnvLines -match "^\s*$Key\s*=")) {
        $MissingEnvKeys += $Key
    }
}

if ($MissingEnvKeys.Count -gt 0) {
    Write-Host ""
    Write-Host "WARNING: .env does not set: $($MissingEnvKeys -join ' ')"
    Write-Host "Their defaults from .env.example apply. To change one, copy its line"
    Write-Host "from .env.example into .env."
}

# ============================================================
# Web front door port
# ============================================================

# Shell environment wins over .env, matching how Docker Compose itself
# resolves ${EMONDRIAN_PORT}.
$EmondrianPort = $env:EMONDRIAN_PORT

if ([string]::IsNullOrWhiteSpace($EmondrianPort) -and (Test-Path $EnvFile)) {
    $PortLine = Select-String -Path $EnvFile -Pattern '^\s*EMONDRIAN_PORT\s*=' |
        Select-Object -Last 1

    if ($null -ne $PortLine) {
        $EmondrianPort = ($PortLine.Line -split "=", 2)[1].Trim().Trim('"').Trim("'")
    }
}

if ([string]::IsNullOrWhiteSpace($EmondrianPort)) {
    $EmondrianPort = "80"
}

$PortNumber = 0

if (
    -not [int]::TryParse($EmondrianPort, [ref]$PortNumber) -or
    $PortNumber -lt 1 -or
    $PortNumber -gt 65535
) {
    Fail "EMONDRIAN_PORT must be a port number, got: $EmondrianPort"
}

# Compose reads .env by itself; exporting this makes an EMONDRIAN_PORT passed
# in the environment reach Compose as well.
$env:EMONDRIAN_PORT = $PortNumber

$WebUrl = "http://localhost:$PortNumber/"

if ($PortNumber -eq 80) {
    $WebBase = "http://localhost"
}
else {
    $WebBase = "http://localhost:$PortNumber"
}

Write-Host "Web front door port: $PortNumber"

# ============================================================
# Authentication
# ============================================================

# The authentication gateway and Keycloak run from the start, with authentication OFF
# (open_access in auth/identity.yml): everybody gets in without logging in. Switching it on
# later needs no restart: .\auth\scripts\authentication.ps1 on. What auth/scripts/init.sh
# --open --no-start does on Linux; values already in .env and an existing identity.yml are kept.

Write-Header "Preparing authentication"

function New-RandomHex([int]$Count) {
    $Bytes = New-Object byte[] $Count
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($Bytes)
    return -join ($Bytes | ForEach-Object { $_.ToString("x2") })
}

function Set-EnvDefault([string]$Key, [string]$Value) {
    $Lines = @(Get-Content -Path $EnvFile)
    if ($Lines | Where-Object { $_ -match "^$Key=\S" }) {
        Write-Host ".env: $Key kept"
        return
    }
    $Lines = @($Lines | Where-Object { $_ -notmatch "^$Key=" }) + "$Key=$Value"
    Set-Content -Path $EnvFile -Value $Lines
    Write-Host ".env: $Key set"
}

if (-not (Select-String -Path $EnvFile -Pattern '^# --- Authentication' -Quiet)) {
    Add-Content -Path $EnvFile -Value @("", "# --- Authentication (windows-setup.ps1) ---")
}
Set-EnvDefault "PUBLIC_URL" $WebBase
# HTTPS is off without a certificate; its port is published on a random free one (0)
Set-EnvDefault "EMONDRIAN_TLS_PORT" "0"
Set-EnvDefault "COMPOSE_PROFILES" "keycloak"
# A plain "docker compose ..." in this directory then includes the authentication overlay
Set-EnvDefault "COMPOSE_PATH_SEPARATOR" ":"
Set-EnvDefault "COMPOSE_FILE" "docker-compose.yml:docker-compose.auth.yml"
foreach ($Key in @("OIDC_CLIENT_SECRET", "SESSION_SECRET", "KEYCLOAK_DB_PASSWORD", "EMONDRIAN_FORWARDED_SECRET")) {
    Set-EnvDefault $Key (New-RandomHex 32)
}
Set-EnvDefault "KEYCLOAK_ADMIN_PASSWORD" (New-RandomHex 16)
# Keycloak's admin console: this machine and private networks (Docker Desktop forwards from them)
Set-EnvDefault "KEYCLOAK_ADMIN_ALLOW" "127.0.0.1 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16"

foreach ($Dir in @("logs", "auth/secrets/tls", "auth/secrets/truststore", "auth/secrets/kerberos", "auth/state")) {
    New-Item -ItemType Directory -Force -Path (Join-Path $ScriptDir $Dir) | Out-Null
}

$IdentityFile = Join-Path $ScriptDir "auth/identity.yml"
if (Test-Path $IdentityFile) {
    Write-Host "auth/identity.yml: already exists, kept"
}
else {
    # The administrator's first password goes to a file in the secrets directory; it must be
    # changed at the first login. Same content as auth/scripts/init.sh --open writes.
    [System.IO.File]::WriteAllText((Join-Path $ScriptDir "auth/secrets/initial-admin-password"), "0")
    $Identity = @"
# Quick start (windows-setup.ps1): users kept in Keycloak itself. Add users in Keycloak's admin
# console ($WebBase/auth/admin/, realm "emondrian", user "admin" with KEYCLOAK_ADMIN_PASSWORD
# from .env) and put them into the groups below; what each group may do on the server is set in
# auth/security/security.properties. For your Active Directory, see
# auth/identity.example.yml.
sources:
  - name: local
    type: local
    groups: [emondrian-admins, emondrian-editors, emondrian-viewers]
    users:
      - username: admin
        groups: [emondrian-admins]
        initial_password_file: initial-admin-password   # temporary: changed at the first login

# Authentication off: everybody who reaches the server gets in without logging in, as the user
# below in the groups below. Switch with auth/scripts/authentication.ps1 on|off (no restart).
open_access:
  enabled: true
  user: guest
  groups: [emondrian-admins]
"@
    [System.IO.File]::WriteAllText($IdentityFile, (($Identity -replace "`r`n", "`n") + "`n"))
    # The switch the gateway reads on each request (MCP set_open_access and authentication.ps1 write it too)
    $State = "{`n  ""enabled"": true,`n  ""changed_by"": ""windows-setup.ps1"",`n  ""changed_at"": ""$((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))""`n}`n"
    [System.IO.File]::WriteAllText((Join-Path $ScriptDir "auth/state/open_access.json"), $State)
    Write-Host "auth/identity.yml: written (local administrator admin, authentication OFF)"
}

# Server rights live in auth/security/security.properties only (-Demondrian.security.file). Created
# once, never overwritten. Until 2026.11.16 they were mondrian.security.* lines in
# auth/emondrian/mondrian.properties: the first run after the update moves them over, from
# mondrian.properties.mine when git pull stopped on local changes (CHANGELOG), else from the file.
# Same as auth/scripts/init.sh on Linux.
$SecurityFile = Join-Path $ScriptDir "auth/security/security.properties"
$SecurityExample = Join-Path $ScriptDir "auth/security/security.properties.example"
$RightPattern = '^\s*mondrian\.security\.'
if (Test-Path $SecurityFile) {
    Write-Host "auth/security/security.properties: already exists, kept"
}
else {
    New-Item -ItemType Directory -Force -Path (Join-Path $ScriptDir "auth/security") | Out-Null
    $MigrateFrom = $null
    foreach ($Candidate in @("auth/emondrian/mondrian.properties.mine", "auth/emondrian/mondrian.properties")) {
        $CandidatePath = Join-Path $ScriptDir $Candidate
        if ((Test-Path $CandidatePath) -and (Select-String -Path $CandidatePath -Pattern $RightPattern -Quiet)) {
            $MigrateFrom = $Candidate
            break
        }
    }
    if ($MigrateFrom) {
        $Header = @(Get-Content $SecurityExample | Where-Object { $_ -match '^#' })
        # trustForwardedUser is a start-up option, not a right: in this file it would deny every right
        $Rights = @(Get-Content (Join-Path $ScriptDir $MigrateFrom) |
            Where-Object { $_ -match $RightPattern -and $_ -notmatch 'mondrian\.security\.trustForwardedUser' })
        $Lines = $Header + @("#", "# Moved here from $MigrateFrom by windows-setup.ps1 on $((Get-Date).ToUniversalTime().ToString('yyyy-MM-dd')).") + $Rights
        [System.IO.File]::WriteAllText($SecurityFile, (($Lines -join "`n") + "`n"))
        Write-Host "auth/security/security.properties: your server rights, moved from ${MigrateFrom}:"
        $Rights | ForEach-Object { Write-Host "    $_" }
        if ($MigrateFrom -eq "auth/emondrian/mondrian.properties") {
            Write-Host "    the mondrian.security.* lines left in $MigrateFrom are ignored from now on"
        }
    }
    else {
        Copy-Item $SecurityExample $SecurityFile
        Write-Host "auth/security/security.properties: written from the example (the default rights per group)"
    }
}
# Dashboard administrators: a file from before has no dashboard.manage line, and without it nobody
# administers dashboards. Added once, to /emondrian-admins; edit or empty it as you like.
if (-not (Select-String -Path $SecurityFile -Pattern '^\s*mondrian\.security\.dashboard\.manage\s*[=:]' -Quiet)) {
    $Added = "`n# Added by windows-setup.ps1 on $((Get-Date).ToUniversalTime().ToString('yyyy-MM-dd')): who administers every dashboard (see the example).`nmondrian.security.dashboard.manage=/emondrian-admins`n"
    [System.IO.File]::AppendAllText($SecurityFile, $Added)
    Write-Host "auth/security/security.properties: added mondrian.security.dashboard.manage=/emondrian-admins (dashboard administrators)"
}

$AuthState = (& (Join-Path $ScriptDir "auth/scripts/authentication.ps1") status | Out-String).Trim()

# ============================================================
# Network access
# ============================================================

# Without authentication everybody who reaches the server has all rights. A new install therefore
# listens on this computer only (EMONDRIAN_BIND=127.0.0.1) until authentication is on. An existing
# .env is left as it is.
function Get-EnvValue([string]$Key) {
    $Line = Select-String -Path $EnvFile -Pattern "^\s*$Key=" | Select-Object -Last 1
    if ($Line) { return $Line.Line.Substring($Line.Line.IndexOf("=") + 1) }
    return ""
}
function Set-EnvValue([string]$Key, [string]$Value) {
    $Lines = @(Get-Content -Path $EnvFile | Where-Object { $_ -notmatch "^\s*$Key=" }) + "$Key=$Value"
    Set-Content -Path $EnvFile -Value $Lines
}

$AuthTurnOn = $false
$OpenNetworkWarning = $false
if (-not (Get-EnvValue "EMONDRIAN_BIND") -and $AuthState -eq "off") {
    if ($EnvCreated) {
        $Url = Get-EnvValue "PUBLIC_URL"
        $Remote = -not ($Url -eq "" -or $Url -like "http://localhost*" -or $Url -like "https://localhost*" -or $Url -like "http://127.0.0.1*" -or $Url -like "https://127.0.0.1*")
        $Choice = "3"
        if ($Remote -and [Environment]::UserInteractive) {
            Write-Host ""
            Write-Host "Authentication is off: without a login everybody who reaches this server has all rights."
            Write-Host "Who will use this server?"
            Write-Host "  1) People on the network, with logins: switch authentication on now (recommended)"
            Write-Host "  2) People on the network, without logins: everybody gets all rights"
            Write-Host "  3) Only this computer (http://localhost)"
            $Choice = Read-Host "Choose 1, 2 or 3 [1]"
            if (-not $Choice) { $Choice = "1" }
        }
        switch ($Choice) {
            "1" { Set-EnvValue "EMONDRIAN_BIND" "0.0.0.0"; $AuthTurnOn = $true }
            "2" { Set-EnvValue "EMONDRIAN_BIND" "0.0.0.0" }
            default { Set-EnvValue "EMONDRIAN_BIND" "127.0.0.1" }
        }
        Write-Host ".env: EMONDRIAN_BIND=$(Get-EnvValue 'EMONDRIAN_BIND')"
    }
    else {
        $OpenNetworkWarning = $true
    }
}

# ============================================================
# WSL
# ============================================================

Ensure-Wsl

# ============================================================
# Docker Desktop
# ============================================================

Ensure-DockerDesktop
Start-DockerDesktopAndWait
Ensure-DockerCompose

# ============================================================
# Validate Docker Compose
# ============================================================

Write-Header "Checking Docker Compose configuration"

& docker compose config *> $null

if ($LASTEXITCODE -ne 0) {
    Fail "docker-compose.yml is invalid."
}

Write-Host "Docker Compose configuration: OK"

# ============================================================
# Download OnTime sample
# ============================================================

Write-Header "Preparing OnTime sample dataset"

$OnTimeNote = ""
if ($SkipOnTime) {
    Write-Host "Skipped (-SkipOnTime): the OnTime catalog will be empty."
    $OnTimeNote = "skipped"
}
else {
    try {
        $global:LASTEXITCODE = 0
        & $OnTimeSetup -Sample
        if ($LASTEXITCODE -ne 0) { throw "setup-ontime.ps1 exited with $LASTEXITCODE" }
    }
    catch {
        Write-Host ""
        Write-Host "WARNING: The OnTime sample data could not be downloaded (the BTS site may be"
        Write-Host "unreachable): $($_.Exception.Message)"
        Write-Host "Setup continues; the OnTime catalog will be empty, FoodMart is not affected."
        Write-Host "To load it later:"
        Write-Host "  .\clickhouse\scripts\setup-ontime.ps1 -Sample; docker compose up ontime-init"
        $OnTimeNote = "download failed"
    }
}

# ============================================================
# Start containers
# ============================================================

Write-Header "Starting containers"

# Refuse early if something else holds the port. Without this the failure
# arrives as a raw compose bind error, or later as a timeout that blames the
# wrong thing. A container of ours already on it is just a re-run - compare the
# published binding, not merely whether the container is up, because with a
# changed port it is up on the old one.
$PortInUse = $false

try {
    $TcpClient = New-Object System.Net.Sockets.TcpClient
    $PortInUse = $TcpClient.ConnectAsync("127.0.0.1", $PortNumber).Wait(1000)
    $TcpClient.Close()
}
catch {
    $PortInUse = $false
}

if ($PortInUse) {
    $OwnBinding = ""

    try {
        $OwnBinding = (& docker compose port auth_gateway 80 | Out-String).Trim()
    }
    catch {
        $OwnBinding = ""
    }

    if ($OwnBinding -notmatch ":$PortNumber$") {
        Fail @"
Port $PortNumber is already in use by another program.

Free it, or pick a different port by setting EMONDRIAN_PORT in .env:

    EMONDRIAN_PORT=8081

Then run this script again.
"@
    }
}

# The first run builds the authentication images (a few minutes); later runs reuse them
& docker compose up -d --build

if ($LASTEXITCODE -ne 0) {
    Write-Host ""
    Write-Host "Docker Compose failed."

    Write-Host ""
    Write-Host "ClickHouse logs:"
    & docker compose logs --tail=50 clickhouse

    Write-Host ""
    Write-Host "OnTime initialization logs:"
    & docker compose logs ontime-init

    Write-Host ""
    Write-Host "eMondrian logs:"
    & docker compose logs --tail=50 eMondrian

    Write-Host ""
    Write-Host "Authentication logs:"
    & docker compose logs --tail=30 keycloak auth-config auth_gateway

    Fail "Failed to start eMondrian Community."
}

# ============================================================
# Verify ClickHouse
# ============================================================

Write-Header "Checking ClickHouse"

& docker compose exec -T clickhouse `
    clickhouse-client `
    --query="SELECT 1" `
    *> $null

if ($LASTEXITCODE -ne 0) {
    & docker compose logs --tail=50 clickhouse

    Fail "ClickHouse is not available."
}

Write-Host "ClickHouse: OK"

# ============================================================
# Verify OnTime initialization
# ============================================================

Write-Host "Checking OnTime initialization..."

$OnTimeInitContainer = (
    & docker compose ps -aq ontime-init
).Trim()

if ([string]::IsNullOrWhiteSpace($OnTimeInitContainer)) {
    Fail "OnTime initialization container was not created."
}

# The server no longer waits for it, so "compose up -d" can return while it is still loading.
for ($i = 0; $i -lt 1800; $i++) {
    $State = (& docker inspect --format='{{.State.Status}}' $OnTimeInitContainer).Trim()
    if ($State -eq "exited") { break }
    Start-Sleep -Seconds 1
}

$OnTimeExitCode = (
    & docker inspect `
        --format='{{.State.ExitCode}}' `
        $OnTimeInitContainer
).Trim()

if ($OnTimeExitCode -ne "0") {
    Write-Host ""

    & docker compose logs ontime-init

    Fail "OnTime initialization failed with exit code $OnTimeExitCode."
}

Write-Host "OnTime initialization: OK"

# ============================================================
# Verify OnTime data
# ============================================================

$OnTimeRows = (
    & docker compose exec -T clickhouse `
        clickhouse-client `
        --query="SELECT count() FROM ontime"
).Trim()

if ([string]::IsNullOrWhiteSpace($OnTimeRows)) {
    Fail "Could not read the OnTime row count."
}

$OnTimeRowCount = [long]$OnTimeRows

if ($OnTimeRowCount -eq 0) {
    if ([string]::IsNullOrEmpty($OnTimeNote)) {
        Fail "OnTime table does not contain any rows."
    }
    Write-Host "OnTime table is empty ($OnTimeNote)."
}

Write-Host "OnTime rows: $($OnTimeRowCount.ToString('N0'))"

# ============================================================
# Wait for eMondrian
# ============================================================

Write-Header "Waiting for eMondrian"

$MaxAttempts = 120

for ($Attempt = 1; $Attempt -le $MaxAttempts; $Attempt++) {
    $EmondrianContainer = (
        & docker compose ps -aq eMondrian
    ).Trim()

    if ([string]::IsNullOrWhiteSpace($EmondrianContainer)) {
        & docker compose logs --tail=100 eMondrian

        Fail "eMondrian container was not created."
    }

    $Health = (
        & docker inspect `
            --format='{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' `
            $EmondrianContainer
    ).Trim()

    if ($Health -eq "healthy") {
        break
    }

    if (
        $Health -eq "unhealthy" -or
        $Health -eq "exited" -or
        $Health -eq "dead"
    ) {
        Write-Host ""

        & docker compose logs --tail=100 eMondrian

        Fail "eMondrian failed to start. Status: $Health."
    }

    if ($Attempt -eq $MaxAttempts) {
        Write-Host ""

        & docker compose logs --tail=100 eMondrian

        Fail "eMondrian did not become healthy after $MaxAttempts seconds."
    }

    Start-Sleep -Seconds 1
}

Write-Host "eMondrian: healthy"

# ============================================================
# Wait for the web front door
# ============================================================

Write-Header "Waiting for the web interface"

$MaxAttempts = 60
$WebReady = $false

for ($Attempt = 1; $Attempt -le $MaxAttempts; $Attempt++) {
    try {
        Invoke-WebRequest `
            -Uri $WebUrl `
            -UseBasicParsing `
            -TimeoutSec 5 | Out-Null

        $WebReady = $true
        break
    }
    catch {
        Start-Sleep -Seconds 1
    }
}

if (-not $WebReady) {
    Write-Host ""

    & docker compose logs --tail=50 emondrian_entry

    Write-Host ""
    Write-Host "The engine is running, but $WebUrl is not responding."
    Write-Host "Common causes: the web container failed to start (see its log above),"
    Write-Host "or another program is already using port $PortNumber."

    Fail "The web interface did not come up after $MaxAttempts seconds."
}

Write-Host "Web interface: OK"

# The main page answers even when .env turns the server's routes off, so check
# /xmla itself: a 404 there means BI tools cannot connect.
$XmlaStatus = 0

try {
    $XmlaStatus = (Invoke-WebRequest `
        -Uri "$WebBase/xmla" `
        -UseBasicParsing `
        -TimeoutSec 10).StatusCode
}
catch {
    if ($null -ne $_.Exception.Response) {
        $XmlaStatus = [int]$_.Exception.Response.StatusCode
    }
}

if ($XmlaStatus -eq 404 -or $XmlaStatus -eq 0) {
    Write-Host ""

    & docker compose logs --tail=50 emondrian_entry

    Fail "$WebBase/xmla is not available (HTTP $XmlaStatus).
Check ENABLE_SERVICE_EMONDRIAN in .env: it must be true, or left out.
Then run the setup script again."
}

Write-Host "XMLA endpoint: OK"

# ============================================================
# Finished
# ============================================================

Write-Header "eMondrian Community is ready"

Write-Host "Web interface:"
Write-Host "  $WebBase"
Write-Host ""

Write-Host "XMLA endpoint:"
Write-Host "  $WebBase/xmla"
Write-Host ""

Write-Host "Available catalogs:"
Write-Host "  - FoodMart"
Write-Host "  - OnTime"
Write-Host ""

Write-Host "OnTime rows:"
if ($OnTimeNote -and $OnTimeRowCount -eq 0) {
    Write-Host "  0 - sample data $OnTimeNote. To load it:"
    Write-Host "  .\clickhouse\scripts\setup-ontime.ps1 -Sample; docker compose up ontime-init"
}
else {
    Write-Host "  $($OnTimeRowCount.ToString('N0'))"
}
Write-Host ""

if ($AuthTurnOn) {
    & (Join-Path $ScriptDir "auth/scripts/authentication.ps1") on | Out-Null
    $AuthState = "on"
    Write-Host "Authentication: switched ON, as you chose. Log in as admin, first password 0"
    Write-Host "(you choose a new one at once)."
    Write-Host ""
}

if ($AuthState -eq "off") {
    Write-Host "Authentication: OFF - everybody who reaches this server gets in without"
    Write-Host "logging in, with all rights. Excel: Windows authentication, no password."
    Write-Host "  Switch it on (no restart):  .\auth\scripts\authentication.ps1 on"
    Write-Host "  Then log in as admin, first password 0 (you choose a new one at once)."
    if ((Get-EnvValue "EMONDRIAN_BIND") -eq "127.0.0.1") {
        Write-Host ""
        Write-Host "Network access: this computer only (http://localhost), because authentication is off."
        Write-Host "  For other computers: .\auth\scripts\authentication.ps1 on (recommended), or set"
        Write-Host "  EMONDRIAN_BIND=0.0.0.0 in .env and run docker compose up -d (everybody on the"
        Write-Host "  network then gets all rights)."
    }
    elseif ($OpenNetworkWarning -or (Get-EnvValue "EMONDRIAN_BIND") -eq "0.0.0.0") {
        Write-Host ""
        Write-Host "WARNING: this server is open to the network without logins: everybody who reaches"
        Write-Host "  it has all rights. Switch authentication on (.\auth\scripts\authentication.ps1 on),"
        Write-Host "  or set EMONDRIAN_BIND=127.0.0.1 in .env and run docker compose up -d to keep it to"
        Write-Host "  this computer."
    }
}
else {
    Write-Host "Authentication: ON - log in with your user name and password."
    Write-Host "  Switch it off (no restart): .\auth\scripts\authentication.ps1 off"
    $PublicUrl = ""
    if (Test-Path ".env") {
        $Line = Select-String -Path ".env" -Pattern '^PUBLIC_URL=' | Select-Object -Last 1
        if ($Line) { $PublicUrl = $Line.Line.Substring("PUBLIC_URL=".Length) }
    }
    if ($PublicUrl -like "http://*" -and $PublicUrl -notlike "http://localhost*" -and $PublicUrl -notlike "http://127.0.0.1*") {
        Write-Host "  MCP agents that log in with OAuth from other machines need HTTPS: auth\README.md, HTTPS."
    }
}
Write-Host ""

Write-Host "Containers:"
& docker compose ps
Write-Host ""

if ($DockerInstalledByScript) {
    Write-Host "Docker Desktop was installed automatically."
    Write-Host ""
}