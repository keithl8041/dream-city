# Copies the screensaver to your profile and makes it the active one (current user only, no admin).
# To undo: pick another screensaver in Windows Settings, then delete the folder below.
$ErrorActionPreference = 'Stop'
$src = Join-Path $PSScriptRoot 'build\Release\DreamCity.scr'
if (-not (Test-Path $src)) { throw 'Run build.ps1 first' }
$dir = Join-Path $env:LOCALAPPDATA 'DreamCity'
New-Item -ItemType Directory -Force $dir | Out-Null
$dst = Join-Path $dir 'DreamCity.scr'
Copy-Item $src $dst -Force
$k = 'HKCU:\Control Panel\Desktop'
"Previous screensaver: $((Get-ItemProperty $k).'SCRNSAVE.EXE')"
Set-ItemProperty $k 'SCRNSAVE.EXE' $dst
Set-ItemProperty $k 'ScreenSaveActive' '1'
"Installed: $dst"
Start-Process control.exe 'desk.cpl,,@screensaver'
