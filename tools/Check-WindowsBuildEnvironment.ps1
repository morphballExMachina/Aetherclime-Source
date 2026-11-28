# Run from any PowerShell session AFTER Launch-VsDevShell.ps1 -Arch amd64 -HostArch amd64.
# Read-only preflight. Exit nonzero on the x86/x64 mismatch seen in Alpha-4.
$ErrorActionPreference = 'Stop'

function Fail([string]$reason) {
    Write-Host "[FAIL] $reason" -ForegroundColor Red
    exit 1
}

$compiler = Get-Command cl.exe -ErrorAction SilentlyContinue
if (-not $compiler) {
    Fail 'MSVC cl.exe not found. Initialize the x64 Visual Studio Developer Shell first.'
}
if ($compiler.Source -notmatch '[\\/]x64[\\/]cl\.exe$') {
    Fail "Compiler does not target x64: $($compiler.Source)"
}

if ($env:VSCMD_ARG_TGT_ARCH -and $env:VSCMD_ARG_TGT_ARCH -ne 'x64') {
    Fail "Visual Studio target architecture is '$env:VSCMD_ARG_TGT_ARCH', expected x64."
}

$libPaths = @($env:LIB -split ';' | Where-Object { $_ -and $_.Trim() })
if ($libPaths.Count -eq 0) {
    Fail 'LIB is empty. Initialize the Visual Studio Developer Shell first.'
}
$wrong = @($libPaths | Where-Object { $_ -match '[\\/]lib[\\/]x86(?:[\\/]|$)' -or $_ -match '[\\/]um[\\/]x86(?:[\\/]|$)' })
if ($wrong.Count -gt 0) {
    $wrong | ForEach-Object { Write-Host "  x86: $_" -ForegroundColor Red }
    Fail 'x86 library paths detected in x64 build environment.'
}
$good = @($libPaths | Where-Object { $_ -match '[\\/]lib[\\/]x64(?:[\\/]|$)' -or $_ -match '[\\/]um[\\/]x64(?:[\\/]|$)' })
if ($good.Count -eq 0) {
    Fail 'No x64 library paths detected. Verify Developer Shell initialization.'
}
Write-Host "[OK] x64 MSVC compiler: $($compiler.Source)" -ForegroundColor Green
Write-Host '[OK] x64 libraries detected; no x86 library paths in LIB.' -ForegroundColor Green
Write-Host '[INFO] Preflight checks environment paths only; actual linking is verified by the build.' -ForegroundColor Cyan
exit 0
