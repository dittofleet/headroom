# Installs the latest Headroom release for Windows into %LOCALAPPDATA%\Programs\Headroom,
# adds the Start Menu shortcut and Add/Remove Programs entry, turns on Start at
# login on fresh installs, and launches Headroom in the system tray.
#
#   irm https://raw.githubusercontent.com/dittofleet/headroom/HEAD/install.ps1 | iex
#
# Given a path to a local dist\Headroom folder or Headroom-windows-x64.zip,
# installs that instead (for testing local builds from scripts\build-windows.ps1).
#
# Runs in Windows PowerShell 5.1 as well as PowerShell 7. Wrapped in a script
# block so `irm ... | iex` never leaves $ErrorActionPreference modified in the
# caller's shell, and never calls exit (which would close the terminal).
param([string]$Source)

& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    $dest = if ($env:HEADROOM_INSTALL_DIR) { Join-Path $env:HEADROOM_INSTALL_DIR 'Headroom' } else { Join-Path $env:LOCALAPPDATA 'Programs\Headroom' }
    $wasInstalled = Test-Path (Join-Path $dest 'Headroom.exe')
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("headroom-install-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force $tmp | Out-Null

    try {
        $sourceDir = if ($Source) { (Resolve-Path $Source).Path }
        if (-not $sourceDir) {
            $url = 'https://github.com/dittofleet/headroom/releases/latest/download/Headroom-windows-x64.zip'
            $sourceDir = Join-Path $tmp 'Headroom-windows-x64.zip'
            Write-Host "Downloading $url..."
            Invoke-WebRequest -Uri $url -OutFile $sourceDir -UseBasicParsing
        }
        if (Test-Path -PathType Leaf $sourceDir) {
            & (Join-Path $env:SystemRoot 'System32\tar.exe') -xf $sourceDir -C $tmp
            if ($LASTEXITCODE -ne 0) { throw "Failed to unpack $sourceDir" }
            $sourceDir = Join-Path $tmp 'Headroom'
        }

        if (-not (Test-Path (Join-Path $sourceDir 'Headroom.exe'))) {
            throw "Source does not contain Headroom.exe: $sourceDir"
        }

        # Ask any running Headroom to quit cleanly via WM_CLOSE on its tray
        # window so it removes its tray icon before exiting.
        if (-not ([System.Management.Automation.PSTypeName]'HeadroomWin32').Type) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class HeadroomWin32 {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr FindWindowW(string lpClassName, string lpWindowName);
    [DllImport("user32.dll")]
    public static extern bool PostMessageW(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
}
'@
        }
        $trayHwnd = [HeadroomWin32]::FindWindowW('HeadroomTrayOwnerWindow', [NullString]::Value)
        if ($trayHwnd -ne [IntPtr]::Zero) {
            [void][HeadroomWin32]::PostMessageW($trayHwnd, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) # WM_CLOSE
            $deadline = (Get-Date).AddSeconds(5)
            while ((Get-Date) -lt $deadline -and (Get-Process -Name 'Headroom' -ErrorAction SilentlyContinue)) {
                Start-Sleep -Milliseconds 100
            }
        }
        Get-Process -Name 'Headroom' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 200

        New-Item -ItemType Directory -Force $dest | Out-Null
        # Clean up leftovers from earlier updates/installs.
        Get-ChildItem $dest -Filter '.headroom-old-*' -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        Get-ChildItem $dest -Filter '.headroom-stage-*' -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue

        # Move aside any still-locked files before copying the new ones in.
        $backup = Join-Path $dest ('.headroom-old-' + [guid]::NewGuid().ToString('N'))
        $backupCreated = $false
        foreach ($item in (Get-ChildItem $sourceDir -Force)) {
            $target = Join-Path $dest $item.Name
            if (Test-Path $target) {
                try {
                    Remove-Item -Recurse -Force $target -ErrorAction Stop
                } catch {
                    if (-not $backupCreated) {
                        New-Item -ItemType Directory -Force $backup | Out-Null
                        $backupCreated = $true
                    }
                    Move-Item -Force $target (Join-Path $backup $item.Name)
                }
            }
            Copy-Item -Recurse -Force $item.FullName $target
        }

        $exe = Join-Path $dest 'Headroom.exe'
        $version = 'dev'
        $versionFile = Join-Path $dest 'version.txt'
        if (Test-Path $versionFile) {
            $version = (Get-Content -Raw $versionFile).Trim()
        }

        # Create Start Menu shortcut.
        $programsDir = [Environment]::GetFolderPath('Programs')
        $shortcutPath = Join-Path $programsDir 'Headroom.lnk'
        $wsh = New-Object -ComObject WScript.Shell
        $sc = $wsh.CreateShortcut($shortcutPath)
        $sc.TargetPath = $exe
        $sc.WorkingDirectory = $HOME
        $sc.IconLocation = "$exe,0"
        $sc.Description = 'Usage limits for Claude, Codex, and Antigravity'
        $sc.Save()

        # Register Add/Remove Programs (Installed Apps) entry.
        $uninstallScript = Join-Path $dest 'uninstall.ps1'
        $regPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Headroom'
        New-Item -Path $regPath -Force | Out-Null
        Set-ItemProperty -Path $regPath -Name 'DisplayName' -Value 'Headroom'
        Set-ItemProperty -Path $regPath -Name 'DisplayVersion' -Value ($version -replace '^v', '')
        Set-ItemProperty -Path $regPath -Name 'Publisher' -Value 'dittofleet'
        Set-ItemProperty -Path $regPath -Name 'DisplayIcon' -Value "$exe,0"
        Set-ItemProperty -Path $regPath -Name 'InstallLocation' -Value $dest
        Set-ItemProperty -Path $regPath -Name 'NoModify' -Value 1 -Type DWord
        Set-ItemProperty -Path $regPath -Name 'NoRepair' -Value 1 -Type DWord
        if (Test-Path $uninstallScript) {
            Set-ItemProperty -Path $regPath -Name 'UninstallString' -Value "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$uninstallScript`""
        }

        # Turn on Start at login for fresh installs, and keep the existing choice on reinstall.
        if (-not $wasInstalled) {
            & $exe --login-item on | Out-Null
        }
        Start-Process -FilePath $exe -WorkingDirectory $HOME
        Write-Host "Installed Headroom ($version) to $dest. It is in the system tray."
    } finally {
        Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
    }
}
