# Builds and packages Headroom for Windows into dist\Headroom\ and
# dist\Headroom-windows-x64.zip, including the Swift runtime DLLs so the app
# runs on any Windows 10/11 machine without Swift installed.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts\build-windows.ps1 [-Version v1.2.3] [-SkipTests]
param(
    [string]$Version = "dev",
    [switch]$SkipTests
)

$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Set-Location $RepoRoot

# Ensure Swift and MSVC tools are on PATH.
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
if ($userPath -or $machinePath) {
    $env:Path = "$userPath;$machinePath;$env:Path"
}
if (-not $env:SDKROOT) {
    $sdk = [Environment]::GetEnvironmentVariable('SDKROOT', 'User')
    if (-not $sdk) { $sdk = [Environment]::GetEnvironmentVariable('SDKROOT', 'Machine') }
    if ($sdk) { $env:SDKROOT = $sdk }
}

$vsInstaller = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer"
if (Test-Path $vsInstaller) {
    $env:Path = "$vsInstaller;$env:Path"
}
$vswhere = Join-Path $vsInstaller 'vswhere.exe'
$vcvars = $null
if (Test-Path $vswhere) {
    $vsPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1
    if ($vsPath) {
        $candidate = Join-Path $vsPath 'VC\Auxiliary\Build\vcvars64.bat'
        if (Test-Path $candidate) { $vcvars = $candidate }
    }
}
if (-not $vcvars) {
    throw "Could not locate Visual Studio C++ build tools (vcvars64.bat)."
}

function Invoke-VsCmd([string]$Command) {
    $full = "call `"$vcvars`" >NUL && $Command"
    & cmd.exe /c $full
    if ($LASTEXITCODE -ne 0) {
        throw "Command failed with exit code ${LASTEXITCODE}: $Command"
    }
}

# Locate Swift runtime DLL directory.
function Find-SwiftRuntimeDir {
    if ($env:SWIFT_RUNTIME_DIR -and (Test-Path (Join-Path $env:SWIFT_RUNTIME_DIR 'swiftCore.dll'))) {
        return $env:SWIFT_RUNTIME_DIR
    }
    foreach ($entry in ($env:Path -split ';')) {
        $dir = $entry.Trim()
        if ($dir -and (Test-Path (Join-Path $dir 'swiftCore.dll'))) {
            return $dir
        }
    }
    foreach ($root in @("$env:LOCALAPPDATA\Programs\Swift\Runtimes", "${env:ProgramFiles}\Swift\Runtimes")) {
        if (Test-Path $root) {
            $match = Get-ChildItem $root -Recurse -Filter 'swiftCore.dll' -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($match) { return $match.DirectoryName }
        }
    }
    throw "Could not locate Swift runtime DLLs (swiftCore.dll). Set SWIFT_RUNTIME_DIR."
}

$runtimeDir = Find-SwiftRuntimeDir
Write-Host "Swift runtime dir: $runtimeDir"

# Stamp version temporarily into Sources/HeadroomWin/Version.swift if requested.
# WriteAllText, as Set-Content in Windows PowerShell 5.1 would add a BOM.
$versionFile = Join-Path $RepoRoot 'Sources\HeadroomWin\Version.swift'
$originalVersionContent = Get-Content -Raw -Path $versionFile
try {
    if ($Version -ne 'dev') {
        $stamped = $originalVersionContent -replace 'public let windowsAppVersion = "dev"', "public let windowsAppVersion = `"$Version`""
        if ($stamped -eq $originalVersionContent) {
            throw "Failed to stamp version $Version into $versionFile"
        }
        [IO.File]::WriteAllText($versionFile, $stamped)
    }

    if (-not $SkipTests) {
        Write-Host "Running swift test..."
        Invoke-VsCmd "swift test"
    }

    New-Item -ItemType Directory -Force (Join-Path $RepoRoot '.build') | Out-Null
    $resFile = Join-Path $RepoRoot '.build\AppIcon.res'
    Write-Host "Compiling AppIcon.rc..."
    Invoke-VsCmd "rc /nologo /fo `"$resFile`" `"Sources\HeadroomWindows\AppIcon.rc`""

    Write-Host "Building HeadroomWindows (release, GUI subsystem)..."
    Invoke-VsCmd "swift build -c release --product HeadroomWindows -Xlinker `"$resFile`" -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup"

    Write-Host "Building headroom-cli (release)..."
    Invoke-VsCmd "swift build -c release --product headroom-cli"
} finally {
    if ($Version -ne 'dev') {
        [IO.File]::WriteAllText($versionFile, $originalVersionContent)
    }
}

$binDir = Join-Path $RepoRoot '.build\release'
$distDir = Join-Path $RepoRoot 'dist'
$stageDir = Join-Path $distDir 'Headroom'
$zipPath = Join-Path $distDir 'Headroom-windows-x64.zip'

if (Test-Path $stageDir) { Remove-Item -Recurse -Force $stageDir }
New-Item -ItemType Directory -Force $stageDir | Out-Null

Copy-Item (Join-Path $binDir 'HeadroomWindows.exe') (Join-Path $stageDir 'Headroom.exe')
Copy-Item (Join-Path $binDir 'headroom-cli.exe') (Join-Path $stageDir 'headroom-cli.exe')
Copy-Item (Join-Path $RepoRoot 'scripts\uninstall-windows.ps1') (Join-Path $stageDir 'uninstall.ps1')
[IO.File]::WriteAllText((Join-Path $stageDir 'version.txt'), "$Version`n")

# Locate dumpbin.exe directly so we don't re-run vcvars64.bat for every DLL.
$dumpbin = Get-ChildItem (Join-Path $vsPath 'VC\Tools\MSVC') -Recurse -Filter 'dumpbin.exe' -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match 'Hostx64\\x64\\dumpbin\.exe$' } |
    Select-Object -First 1 -ExpandProperty FullName
if (-not $dumpbin) { throw "Could not locate dumpbin.exe" }

# Copy the transitive closure of required DLLs from Swift runtime dir using dumpbin.
$queue = New-Object System.Collections.Generic.Queue[string]
$seen = New-Object System.Collections.Generic.HashSet[string]([StringComparer]::OrdinalIgnoreCase)
$queue.Enqueue((Join-Path $stageDir 'Headroom.exe'))
$queue.Enqueue((Join-Path $stageDir 'headroom-cli.exe'))

while ($queue.Count -gt 0) {
    $current = $queue.Dequeue()
    $output = & $dumpbin /nologo /dependents $current
    foreach ($line in $output) {
        if ($line -match '^\s+([A-Za-z0-9._-]+\.dll)\s*$') {
            $dll = $Matches[1]
            if (-not $seen.Add($dll)) { continue }
            $src = Join-Path $runtimeDir $dll
            if (Test-Path $src) {
                $dst = Join-Path $stageDir $dll
                Copy-Item $src $dst
                $queue.Enqueue($dst)
            }
        }
    }
}

# Remove any stale zip and package dist\Headroom-windows-x64.zip.
if (Test-Path $zipPath) { Remove-Item -Force $zipPath }
$tar = Join-Path $env:SystemRoot 'System32\tar.exe'
& $tar -a -c -f $zipPath -C $distDir Headroom
if ($LASTEXITCODE -ne 0) { throw "tar packaging failed" }

$sizeMB = [math]::Round((Get-Item $zipPath).Length / 1MB, 1)
Write-Host "Packaged $zipPath ($sizeMB MB)"
