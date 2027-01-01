param([string]$Config = 'Release')
$ErrorActionPreference = 'Stop'
$vw = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$cmake = & $vw -all -products * -find 'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe' | Select-Object -First 1
if (-not $cmake) { throw 'CMake not found in any Visual Studio installation' }
$sdk = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\fxc.exe" | Sort-Object FullName | Select-Object -Last 1
$env:FXC_DIR = $sdk.DirectoryName
$b = Join-Path $PSScriptRoot 'build'
& $cmake -S $PSScriptRoot -B $b -A x64; if ($LASTEXITCODE) { exit 1 }
& $cmake --build $b --config $Config; if ($LASTEXITCODE) { exit 1 }
# Windows starts a .scr with its own arguments, so the developer commands need a plain .exe
Copy-Item "$b\$Config\DreamCity.scr" "$b\$Config\DreamCity.exe" -Force
"Built: $b\$Config\DreamCity.scr"
