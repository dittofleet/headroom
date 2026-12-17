# Uninstalls Headroom on Windows (invoked by Add/Remove Programs or manually).
param([switch]$KeepData)

& {
    $InstallDir = $PSScriptRoot

    if (-not (Test-Path (Join-Path $InstallDir 'Headroom.exe'))) {
        Write-Host "Refusing to uninstall: Headroom.exe was not found in '$InstallDir'. Run the installed uninstall.ps1, not the one inside a source checkout." -ForegroundColor Red
        return
    }

    $ErrorActionPreference = 'SilentlyContinue'

    # Ask running Headroom.exe to quit cleanly via WM_CLOSE on its tray window,
    # then wait up to 5s before falling back to Stop-Process.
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
    Get-Process -Name 'Headroom', 'HeadroomWindows' -ErrorAction SilentlyContinue | Stop-Process -Force

    # Remove Start at login entry.
    Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'Headroom' -ErrorAction SilentlyContinue

    # Remove Add/Remove Programs entry.
    Remove-Item -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Headroom' -Recurse -Force -ErrorAction SilentlyContinue

    # Remove Start Menu shortcut.
    $shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) 'Headroom.lnk'
    if (Test-Path $shortcut) { Remove-Item -Force $shortcut }

    # Remove managed CLI shims in ~\.local\bin (only if created by Headroom).
    $binDir = Join-Path $HOME '.local\bin'
    foreach ($name in @('headroom.cmd', 'headroom')) {
        $file = Join-Path $binDir $name
        if (Test-Path $file) {
            $text = Get-Content -Raw -Path $file -ErrorAction SilentlyContinue
            if ($text -and $text.Contains('Managed by Headroom')) {
                Remove-Item -Force $file
            }
        }
    }

    if (-not $KeepData) {
        $dataDir = Join-Path $env:LOCALAPPDATA 'headroom'
        if (Test-Path $dataDir) {
            # Only remove cache/preferences/accounts if not equal to InstallDir (case-insensitive on Windows).
            if ($dataDir.TrimEnd('\') -ine $InstallDir.TrimEnd('\')) {
                Remove-Item -Recurse -Force $dataDir
            }
        }
    }

    # Schedule deletion of the install folder after this script exits.
    $escaped = $InstallDir.Replace("'", "''")
    Start-Process -WindowStyle Hidden -FilePath 'powershell.exe' -ArgumentList @(
        '-NoProfile', '-NonInteractive', '-Command',
        "Start-Sleep -Seconds 1; Remove-Item -Recurse -Force -LiteralPath '$escaped' -ErrorAction SilentlyContinue"
    )
    Write-Host "Uninstalled Headroom."
}
