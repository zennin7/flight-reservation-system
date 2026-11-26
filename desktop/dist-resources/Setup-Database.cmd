@echo off
setlocal
set "SR_SCRIPT_FILE=%~f0"
set "SR_BUNDLE_DIR=%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$src = [System.IO.File]::ReadAllText($env:SR_SCRIPT_FILE); $idx = $src.LastIndexOf('#__PS_START__'); Invoke-Expression $src.Substring($idx + 13)"
set "RC=%ERRORLEVEL%"
if not "%SKY_ROYAL_NONINTERACTIVE%"=="1" pause
exit /b %RC%
#__PS_START__
$ErrorActionPreference = "Stop"

function Read-LocalProperties([string]$bundleDir) {
    $map = @{}
    $propsPath = Join-Path $bundleDir "config\skyroyal.local.properties"
    if (Test-Path $propsPath) {
        foreach ($line in Get-Content $propsPath) {
            $trimmed = $line.Trim()
            if ($trimmed.Length -eq 0 -or $trimmed.StartsWith("#") -or $trimmed.StartsWith("!")) { continue }
            $sep = $trimmed.IndexOf("=")
            if ($sep -lt 1) { continue }
            $k = $trimmed.Substring(0, $sep).Trim()
            $v = $trimmed.Substring($sep + 1).Trim()
            $map[$k] = $v
        }
    }
    return $map
}

function Find-Psql {
    $cmd = Get-Command psql -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -and (Test-Path $cmd.Source)) {
        return $cmd.Source
    }
    $found = Get-ChildItem "C:\Program Files\PostgreSQL\*\bin\psql.exe" -ErrorAction SilentlyContinue |
        Sort-Object {
            if ($_.FullName -match '\\PostgreSQL\\(\d+)\\') { [int]$Matches[1] } else { 0 }
        } -Descending |
        Select-Object -First 1 -ExpandProperty FullName
    if ($found -and (Test-Path $found)) {
        return $found
    }
    throw "psql not found, install PostgreSQL 18 from https://www.postgresql.org/download/windows/ and try again."
}

function Test-PortOpen([string]$targetHost, [int]$port) {
    if ($port -lt 1 -or $port -gt 65535) { return $false }
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect($targetHost, $port, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne(1500, $false)) { return $false }
        $client.EndConnect($async)
        return $true
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

function Find-PgPort([string]$targetHost, [int]$configuredPort) {
    $candidates = New-Object System.Collections.Generic.List[int]
    if ($configuredPort -ge 1 -and $configuredPort -le 65535) {
        $candidates.Add($configuredPort)
    }
    foreach ($p in @(5432, 5433)) {
        if (-not $candidates.Contains($p)) { $candidates.Add($p) }
    }
    Write-Host "[INFO] Probing PostgreSQL on ${targetHost} (ports: $($candidates -join ', '))..."
    foreach ($p in $candidates) {
        if (Test-PortOpen -targetHost $targetHost -port $p) {
            Write-Host "[OK] PostgreSQL answered on ${targetHost}:${p}"
            return $p
        }
    }
    throw "port closed: PostgreSQL did not answer on ${targetHost} (ports $($candidates -join ', ')). Open Windows Services, start postgresql-x64-18, and try again."
}

function Invoke-Psql([string]$psqlExe, [string[]]$argsList) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $output = & $psqlExe @argsList 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }
    $text = ($output | ForEach-Object { $_.ToString() }) -join "`n"
    if ($code -ne 0) {
        if ($text -match 'password authentication failed|no password supplied') {
            throw "wrong password: PostgreSQL rejected the password for user '$dbUser' on ${dbHost}:${dbPort}."
        }
        if ($text -match 'could not connect to server|Connection refused|Is the server running') {
            throw "port closed: could not connect to PostgreSQL on ${dbHost}:${dbPort}. Start postgresql-x64-18 in Windows Services."
        }
        throw "PostgreSQL error: $($text.Trim())"
    }
    return $text
}

try {
    $bundleDir = $env:SR_BUNDLE_DIR.TrimEnd('\')
    $sqlDir = Join-Path $bundleDir "sql"
    if (-not (Test-Path $sqlDir)) {
        throw "Missing sql\ folder next to Setup-Database.cmd. Unzip the entire SkyRoyal-Desktop archive before running."
    }

    Write-Host "=== Sky Royal Database Setup ==="
    $psqlExe = Find-Psql
    Write-Host "[OK] psql found: $psqlExe"

    $props = Read-LocalProperties $bundleDir
    $dbHost = if ($props.ContainsKey("db.host") -and $props["db.host"]) { $props["db.host"] } else { "127.0.0.1" }
    $cfgPort = 0
    if ($props.ContainsKey("db.port") -and $props["db.port"]) {
        [void][int]::TryParse($props["db.port"], [ref]$cfgPort)
    }
    $dbUser = if ($props.ContainsKey("db.username") -and $props["db.username"]) { $props["db.username"] }
              elseif ($props.ContainsKey("db.user") -and $props["db.user"]) { $props["db.user"] }
              else { "postgres" }

    # Hard-wired to flight_reservation for teammates; overridable only via test hook env var
    $dbName = "flight_reservation"
    if (-not [string]::IsNullOrWhiteSpace($env:SKY_ROYAL_TEST_DB_NAME)) {
        $dbName = $env:SKY_ROYAL_TEST_DB_NAME.Trim()
    }
    if ($dbName -notmatch '^[A-Za-z_][A-Za-z0-9_]*$') {
        throw "Invalid database name '$dbName'."
    }

    $dbPort = Find-PgPort -targetHost $dbHost -configuredPort $cfgPort

    if ($env:SKY_ROYAL_NONINTERACTIVE -eq "1" -and -not [string]::IsNullOrEmpty($env:SKY_ROYAL_DB_PASSWORD)) {
        $dbPass = $env:SKY_ROYAL_DB_PASSWORD
    } else {
        $sec = Read-Host "Enter PostgreSQL password for user '$dbUser'" -AsSecureString
        $dbPass = [System.Net.NetworkCredential]::new("", $sec).Password
    }
    if ([string]::IsNullOrEmpty($dbPass)) {
        throw "wrong password: password cannot be empty."
    }

    $env:PGPASSWORD = $dbPass
    try {
        [void](Invoke-Psql $psqlExe @("-w", "-h", $dbHost, "-p", "$dbPort", "-U", $dbUser, "-d", "postgres", "-tAc", "SELECT 1;"))

        $exists = (Invoke-Psql $psqlExe @("-w", "-h", $dbHost, "-p", "$dbPort", "-U", $dbUser, "-d", "postgres", "-tAc", "SELECT 1 FROM pg_database WHERE datname = '$dbName';")).Trim()
        if ($exists -ne "1") {
            Write-Host "[CREATE] Creating database '$dbName'..."
            [void](Invoke-Psql $psqlExe @("-w", "-h", $dbHost, "-p", "$dbPort", "-U", $dbUser, "-d", "postgres", "-v", "ON_ERROR_STOP=1", "-c", "CREATE DATABASE `"$dbName`";"))
        } else {
            Write-Host "[OK] Database '$dbName' already exists."
        }

        function Run-Sql([string]$fileName) {
            $path = Join-Path $sqlDir $fileName
            if (-not (Test-Path $path)) {
                throw "Required SQL file missing: $path"
            }
            Write-Host "[SQL] Applying $fileName..."
            [void](Invoke-Psql $psqlExe @("-w", "-h", $dbHost, "-p", "$dbPort", "-U", $dbUser, "-d", $dbName, "-v", "ON_ERROR_STOP=1", "-f", $path))
        }

        $hasSchema = (Invoke-Psql $psqlExe @("-w", "-h", $dbHost, "-p", "$dbPort", "-U", $dbUser, "-d", $dbName, "-tAc", "SELECT CASE WHEN to_regclass('public.airports') IS NULL THEN 0 ELSE 1 END;")).Trim()
        if ($hasSchema -eq "0") {
            Run-Sql "schema.sql"
        } else {
            Write-Host "[SKIP] schema.sql (schema already initialized)."
        }

        $hasTz = (Invoke-Psql $psqlExe @("-w", "-h", $dbHost, "-p", "$dbPort", "-U", $dbUser, "-d", $dbName, "-tAc", "SELECT COUNT(*) FROM information_schema.columns WHERE table_schema='public' AND table_name='airports' AND column_name='timezone';")).Trim()
        if ($hasTz -eq "0") {
            Run-Sql "migration_airports_timezone.sql"
        } else {
            Write-Host "[SKIP] migration_airports_timezone.sql (already applied)."
        }

        Run-Sql "migration_payments_card_meta.sql"
        Run-Sql "migration_users_email_ci.sql"
        Run-Sql "migration_p2_holds_payments_refund.sql"
        Run-Sql "migration_flight_prefix_sr.sql"
        Run-Sql "seed_auth_data.sql"

        $hasAircraft = (Invoke-Psql $psqlExe @("-w", "-h", $dbHost, "-p", "$dbPort", "-U", $dbUser, "-d", $dbName, "-tAc", "SELECT COUNT(*) FROM aircraft_types;")).Trim()
        if ($hasAircraft -eq "0") {
            Run-Sql "seed_flights_data.sql"
        } else {
            Write-Host "[SKIP] seed_flights_data.sql (aircraft_types already populated)."
        }

        Run-Sql "seed_flights_relative.sql"
        Run-Sql "seed_destinations_relative.sql"

        Write-Host ""
        Write-Host "[OK] Sky Royal database '$dbName' is ready on ${dbHost}:${dbPort}!"
        Write-Host "You can now launch SkyRoyal.exe."
    } finally {
        Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
    }
} catch {
    Write-Host ""
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
