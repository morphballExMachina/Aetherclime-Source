<#
.SYNOPSIS
  One-command Aetherclime SKSE configure, build, and CTest run.
.DESCRIPTION
  Run from ordinary Windows PowerShell; does not require Visual Studio IDE.
  Place this file in C:\Dev\Aetherclime\tools\.
  It initializes the Visual Studio 2026 x64 environment in this process,
  validates compiler/LIB paths, fixes misleading ZIP timestamps on Git-changed
  files, configures the EXISTING build directory, builds, then runs CTest.
  Does not edit source contents or make Git commits. Optional -Deploy installs ONLY after tests succeed.
  Deployment adds missing JSON defaults without overwriting user settings.
  -SkipConfigSync deploys the DLL only.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\Build-Aetherclime.ps1
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\Build-Aetherclime.ps1 -SkipTimestampRefresh
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\Build-Aetherclime.ps1 -Deploy
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\Build-Aetherclime.ps1 -Deploy -SkipConfigSync
#>
[CmdletBinding()]
param(
    [ValidateRange(1, 64)]
    [int]$Jobs = 8,

    [string]$BuildDirectory = 'build-skse-static-02',

    [switch]$SkipTimestampRefresh,

    [switch]$Deploy,

    [switch]$SkipConfigSync
)

$ErrorActionPreference = 'Stop'
$projectRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$devShell = 'C:\Program Files\Microsoft Visual Studio\18\Community\Common7\Tools\Launch-VsDevShell.ps1'
$preflight = Join-Path $PSScriptRoot 'Check-WindowsBuildEnvironment.ps1'
$refresh = Join-Path $PSScriptRoot 'Refresh-ChangedSourceTimes.ps1'
$deployScript = Join-Path $PSScriptRoot 'Deploy-Aetherclime.ps1'
$winPowerShell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'

function Assert-NativeSuccess([string]$step) {
    if ($LASTEXITCODE -ne 0) {
        throw "$step failed (exit code $LASTEXITCODE)."
    }
}

$exitStatus = 0
Push-Location $projectRoot
try {
    Write-Host ''
    Write-Host '=== AETHERCLIME: ONE-COMMAND BUILD AND TEST ===' -ForegroundColor Cyan
    Write-Host "Project: $projectRoot"
    Write-Host "Build directory: $BuildDirectory"

    if (-not (Test-Path -LiteralPath '.git' -PathType Container) -or
        -not (Test-Path -LiteralPath 'CMakeLists.txt' -PathType Leaf)) {
        throw 'Aetherclime project root not found beside tools/.'
    }
    if (-not (Test-Path -LiteralPath $devShell -PathType Leaf)) {
        throw "Visual Studio Developer Shell not found at: $devShell"
    }
    if (-not (Test-Path -LiteralPath $preflight -PathType Leaf)) {
        throw "Missing required sanity check: $preflight"
    }
    if (-not (Test-Path -LiteralPath $winPowerShell -PathType Leaf)) {
        throw "Windows PowerShell not found at: $winPowerShell"
    }

    # Protect the project's existing static-md vcpkg cache and triplet.
    $cacheFile = Join-Path $BuildDirectory 'CMakeCache.txt'
    if (-not (Test-Path -LiteralPath $cacheFile -PathType Leaf)) {
        throw "Existing CMake cache not found: $cacheFile. Do not auto-create a different build configuration."
    }

    Write-Host '[1/5] Initialize VS 2026 x64 compiler environment...' -ForegroundColor Yellow
    & $devShell -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
    if (-not $?) {
        throw 'Visual Studio Developer Shell initialization failed.'
    }

    Write-Host '[2/5] Check x64 compiler and SDK library paths...' -ForegroundColor Yellow
    & $winPowerShell -NoProfile -ExecutionPolicy Bypass -File $preflight
    Assert-NativeSuccess 'Environment preflight'

    if (-not $SkipTimestampRefresh) {
        if (-not (Test-Path -LiteralPath $refresh -PathType Leaf)) {
            throw "Missing timestamp helper: $refresh"
        }
        Write-Host '[3/5] Refresh Git-changed source timestamps after ZIP overlays...' -ForegroundColor Yellow
        & $winPowerShell -NoProfile -ExecutionPolicy Bypass -File $refresh
        Assert-NativeSuccess 'Source timestamp refresh'
    } else {
        Write-Host '[3/5] Source timestamp refresh skipped (-SkipTimestampRefresh).' -ForegroundColor DarkGray
    }

    Write-Host '[4/5] Configure and build Aetherclime SKSE (x64)...' -ForegroundColor Yellow
    & cmake -S . -B $BuildDirectory
    Assert-NativeSuccess 'CMake configure'
    & cmake --build $BuildDirectory --parallel $Jobs
    Assert-NativeSuccess 'CMake build'

    # Alpha-24: refuse an incomplete source overlay before deploying an old DLL.
    Write-Host '[pretest] Verify Alpha-50 registered test count (56)...' -ForegroundColor Yellow
    $testListing = & ctest --test-dir $BuildDirectory -N
    Assert-NativeSuccess 'CTest test discovery'
    $testListText = $testListing | Out-String
    if ($testListText -notmatch '(?m)^\s*Total Tests:\s*56\s*$') {
        throw 'Expected exactly 56 registered Alpha-50 tests. Check that the ZIP inner folder and root CMakeLists.txt were overlaid correctly.'
    }
    Write-Host '[OK] Found all 56 registered Alpha-50 tests.' -ForegroundColor Green

    Write-Host '[5/5] Run CTest...' -ForegroundColor Yellow
    & ctest --test-dir $BuildDirectory --output-on-failure
    Assert-NativeSuccess 'CTest'

    $dll = Join-Path $BuildDirectory 'Aetherclime.dll'
    if (Test-Path -LiteralPath $dll -PathType Leaf) {
        $dllFile = Get-Item -LiteralPath $dll
        $marker = 'AETHERCLIME_BUILD_ALPHA50_RELEASE_READINESS'
        $binaryText = [System.Text.Encoding]::ASCII.GetString([System.IO.File]::ReadAllBytes($dllFile.FullName))
        if (-not ($binaryText.Contains($marker))) {
            throw 'Compiled DLL does not contain the Alpha-50 milestone marker. Follow docs/BUILD_RECOVERY.md before deployment.'
        }
        Write-Host "[OK] SKSE DLL contains Alpha-50 marker: $($dllFile.FullName)" -ForegroundColor Green
    } elseif ($Deploy) {
        throw 'Build/test passed, but DLL is missing: refusing requested deployment.'
    } else {
        Write-Host '[WARN] No DLL at build root. Inspect CMake before deploying.' -ForegroundColor Yellow
    }
    $probeDll = Join-Path $BuildDirectory 'AetherclimeApiProbe.dll'
    if (-not (Test-Path -LiteralPath $probeDll -PathType Leaf)) {
        throw 'Independent API consumer DLL is missing. Check the Alpha-49 CMake overlay.'
    }
    $probeText = [System.Text.Encoding]::ASCII.GetString([System.IO.File]::ReadAllBytes((Get-Item -LiteralPath $probeDll).FullName))
    if (-not ($probeText.Contains('AETHERCLIME_API_CONSUMER_PROBE_ALPHA50'))) {
        throw 'API consumer DLL has the wrong milestone marker.'
    }
    Write-Host '[OK] Independent API consumer DLL built; runtime probe remains opt-in.' -ForegroundColor Green
    if ($Deploy) {
        if (-not (Test-Path -LiteralPath $deployScript -PathType Leaf)) {
            throw "Deployment helper not found: $deployScript"
        }
        Write-Host '[DEPLOY] Tests passed. Deploying verified DLL to MO2...' -ForegroundColor Yellow
        if ($SkipConfigSync) {
            & $winPowerShell -NoProfile -ExecutionPolicy Bypass -File $deployScript -BuiltDllPath $dllFile.FullName -SkipConfigSync
        } else {
            & $winPowerShell -NoProfile -ExecutionPolicy Bypass -File $deployScript -BuiltDllPath $dllFile.FullName
        }
        Assert-NativeSuccess 'MO2 DLL deployment'
    } else {
        Write-Host 'MO2 deployment skipped (default). Use -Deploy after exiting Skyrim.' -ForegroundColor Cyan
    }
    Write-Host '=== SUCCESS: BUILD, TESTS, AND OPTIONAL DEPLOY COMPLETED ===' -ForegroundColor Green
} catch {
    $exitStatus = 1
    Write-Host "[FAIL] $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'No Git commit performed. Deployment is attempted only after passing tests.' -ForegroundColor Yellow
} finally {
    Pop-Location
}
exit $exitStatus
