param(
    [string]$OutputDir = (Join-Path $env:USERPROFILE "sky-royal-agent\bundles\SkyRoyal-Desktop")
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "pg-common.ps1")
Import-SkyRoyalPath

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
Set-Location $repoRoot

Write-Host "=== Sky Royal Desktop App-Image Build ==="

$javaExe = Resolve-SkyRoyalJava
$jdkBin = Split-Path $javaExe -Parent
$jpackageExe = Join-Path $jdkBin "jpackage.exe"
$jdepsExe = Join-Path $jdkBin "jdeps.exe"

if (-not (Test-Path $jpackageExe)) {
    throw "jpackage.exe not found in $jdkBin. Install JDK 17 or newer (Temurin JDK 17+)."
}
if (-not (Test-Path $jdepsExe)) {
    throw "jdeps.exe not found in $jdkBin. Install JDK 17 or newer (Temurin JDK 17+)."
}

$mvnCmd = Resolve-SkyRoyalMaven -RepoRoot $repoRoot

if ([string]::IsNullOrWhiteSpace($env:MAVEN_OPTS)) {
    $env:MAVEN_OPTS = "-Xms64m -Xmx384m -XX:ReservedCodeCacheSize=96m"
}

Write-Host "[1/6] Building core and desktop modules with -Pdist..."
& $mvnCmd -pl desktop -am -Pdist -DskipTests package
if ($LASTEXITCODE -ne 0) {
    throw "Maven build failed (exit code $LASTEXITCODE)."
}

$distDir = Join-Path $repoRoot "desktop\target\dist"
$inputDir = Join-Path $distDir "input"
$stageDestDir = Join-Path $distDir "image"

if (-not (Test-Path $inputDir)) {
    throw "Expected dependency staging directory not found: $inputDir"
}

Write-Host "[2/6] Staging desktop jar and stripping any local app.json from core jar..."
$desktopJar = Get-ChildItem (Join-Path $repoRoot "desktop\target\desktop-*.jar") |
    Where-Object { $_.Name -notlike "*-sources.jar" -and $_.Name -notlike "*-javadoc.jar" -and $_.Name -notlike "original-*.jar" } |
    Select-Object -First 1
if (-not $desktopJar) {
    throw "Built desktop jar not found in desktop\target."
}
Copy-Item -Path $desktopJar.FullName -Destination (Join-Path $inputDir $desktopJar.Name) -Force

# Strip core's local app.json (gitignored credentials) from staged core-*.jar so no secret enters the bundle
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$coreJars = Get-ChildItem (Join-Path $inputDir "core-*.jar")
foreach ($cj in $coreJars) {
    $zip = [System.IO.Compression.ZipFile]::Open($cj.FullName, [System.IO.Compression.ZipArchiveMode]::Update)
    try {
        $entry = $zip.GetEntry("com/group2/flightres/app.json")
        if ($entry) {
            $entry.Delete()
            Write-Host "[SAFE] Removed local app.json from staged $($cj.Name)"
        }
    } finally {
        $zip.Dispose()
    }
}

Write-Host "[3/6] Computing required Java modules with jdeps..."
$allJars = Get-ChildItem $inputDir -Filter "*.jar" | Select-Object -ExpandProperty FullName
$cpArg = ($allJars -join ";")
$prevPref = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$jdepsRaw = & $jdepsExe --ignore-missing-deps --multi-release 17 --print-module-deps --class-path $cpArg (Join-Path $inputDir $desktopJar.Name) ($coreJars | Select-Object -First 1 -ExpandProperty FullName) 2>&1
$jdepsCode = $LASTEXITCODE
$ErrorActionPreference = $prevPref

$moduleSet = New-Object System.Collections.Generic.HashSet[string]
if ($jdepsCode -eq 0) {
    $lastLine = ($jdepsRaw | ForEach-Object { $_.ToString().Trim() } | Where-Object { $_ -match '^[a-zA-Z0-9._,]+$' } | Select-Object -Last 1)
    if ($lastLine) {
        foreach ($m in ($lastLine -split ',')) {
            $tm = $m.Trim()
            if ($tm) { [void]$moduleSet.Add($tm) }
        }
    }
} else {
    Write-Warning "jdeps returned exit code $jdepsCode; supplementing with known required runtime modules."
}

# Ensure runtime-loaded / service-loaded / JDBC / HikariCP / OpenPDF / ZXing / JavaFX modules are included
foreach ($requiredMod in @(
    "java.base",
    "java.desktop",
    "java.logging",
    "java.management",
    "java.naming",
    "java.net.http",
    "java.prefs",
    "java.scripting",
    "java.security.jgss",
    "java.security.sasl",
    "java.sql",
    "java.xml",
    "jdk.crypto.ec",
    "jdk.unsupported"
)) {
    [void]$moduleSet.Add($requiredMod)
}
$modulesCsv = ($moduleSet | Sort-Object) -join ","
Write-Host "[OK] Modules: $modulesCsv"

Write-Host "[4/6] Running jpackage (--type app-image --name SkyRoyal)..."
if (Test-Path $stageDestDir) {
    Remove-Item -Path $stageDestDir -Recurse -Force
}
New-Item -ItemType Directory -Path $stageDestDir -Force | Out-Null

$jpackageArgs = @(
    "--type", "app-image",
    "--name", "SkyRoyal",
    "--app-version", "1.0.0",
    "--vendor", "Sky Royal",
    "--input", $inputDir,
    "--dest", $stageDestDir,
    "--main-jar", $desktopJar.Name,
    "--main-class", "com.group2.flightres.Launcher",
    "--add-modules", $modulesCsv,
    "--java-options", "-Xms64m",
    "--java-options", "-Xmx512m"
)

& $jpackageExe @jpackageArgs
if ($LASTEXITCODE -ne 0) {
    throw "jpackage failed (exit code $LASTEXITCODE)."
}

$builtAppImage = Join-Path $stageDestDir "SkyRoyal"
if (-not (Test-Path (Join-Path $builtAppImage "SkyRoyal.exe"))) {
    throw "Expected SkyRoyal.exe was not produced in $builtAppImage."
}

Write-Host "[5/6] Assembling final bundle at $OutputDir..."
if (Test-Path $OutputDir) {
    Remove-Item -Path $OutputDir -Recurse -Force
}
New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null

# Copy app-image contents (SkyRoyal.exe, app\, runtime\)
Copy-Item -Path (Join-Path $builtAppImage "*") -Destination $OutputDir -Recurse -Force

# Copy config template (never any local properties file)
$bundleConfigDir = Join-Path $OutputDir "config"
New-Item -ItemType Directory -Path $bundleConfigDir -Force | Out-Null
Copy-Item -Path (Join-Path $repoRoot "config\skyroyal.local.properties.example") -Destination (Join-Path $bundleConfigDir "skyroyal.local.properties.example") -Force

# Copy SQL files from single source of truth core\sql
$bundleSqlDir = Join-Path $OutputDir "sql"
New-Item -ItemType Directory -Path $bundleSqlDir -Force | Out-Null
Copy-Item -Path (Join-Path $repoRoot "core\sql\*.sql") -Destination $bundleSqlDir -Force

# Copy helper scripts and README-FIRST.txt
$distResDir = Join-Path $repoRoot "desktop\dist-resources"
Copy-Item -Path (Join-Path $distResDir "Setup-Database.cmd") -Destination (Join-Path $OutputDir "Setup-Database.cmd") -Force
Copy-Item -Path (Join-Path $distResDir "Reseed.cmd") -Destination (Join-Path $OutputDir "Reseed.cmd") -Force
Copy-Item -Path (Join-Path $distResDir "README-FIRST.txt") -Destination (Join-Path $OutputDir "README-FIRST.txt") -Force

Write-Host "[6/6] Verifying no secrets exist in bundle..."
$leakedLocalProps = Join-Path $bundleConfigDir "skyroyal.local.properties"
if (Test-Path $leakedLocalProps) {
    Remove-Item $leakedLocalProps -Force
}
$bundledCoreJar = Get-ChildItem (Join-Path $OutputDir "app\core-*.jar") | Select-Object -First 1
if ($bundledCoreJar) {
    $z = [System.IO.Compression.ZipFile]::OpenRead($bundledCoreJar.FullName)
    try {
        if ($z.GetEntry("com/group2/flightres/app.json")) {
            throw "SECURITY CHECK FAILED: app.json found inside bundled $($bundledCoreJar.Name)!"
        }
    } finally {
        $z.Dispose()
    }
}

Write-Host ""
Write-Host "[OK] Sky Royal Desktop app-image bundle created at:"
Write-Host "     $OutputDir"
