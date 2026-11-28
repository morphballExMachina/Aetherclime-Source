<#
.SYNOPSIS
  Deploy Aetherclime.dll to MO2 and safely synchronize missing config defaults.
.DESCRIPTION
  Designed for the Alpha-11 project layout. With default options it copies the
  compiled DLL and merges ONLY MISSING JSON keys from the repository template
  into the active MO2 config. Existing values, custom regions, and month mappings
  are preserved. If the file changes, an automatic timestamped backup is kept.
  The script refuses deployment while Skyrim is running or if JSON is malformed.
  Run directly or through Build-Aetherclime.ps1 -Deploy (after passing CTest).
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\Deploy-Aetherclime.ps1
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\Deploy-Aetherclime.ps1 -SkipConfigSync
#>
[CmdletBinding()]
param(
    [switch]$SkipConfigSync,
    [string]$BuiltDllPath
)

$ErrorActionPreference = 'Stop'

function Read-JsonObject([string]$path) {
    try {
        $content = [System.IO.File]::ReadAllText($path)
        $parsed = ConvertFrom-Json -InputObject $content -ErrorAction Stop
    } catch {
        throw "Invalid JSON at '$path': $($_.Exception.Message)"
    }
    if ($null -eq $parsed -or -not ($parsed -is [pscustomobject])) {
        throw "Expected a JSON object at '$path'."
    }
    if ($null -eq $parsed.PSObject.Properties['schemaVersion'] -or
        [string]$parsed.PSObject.Properties['schemaVersion'].Value -ne '1') {
        throw "Config schemaVersion must be 1 at '$path'. A schema migration needs manual review."
    }
    if ($null -eq $parsed.PSObject.Properties['settings'] -or
        -not ($parsed.PSObject.Properties['settings'].Value -is [pscustomobject])) {
        throw "Missing or invalid settings object at '$path'."
    }
    return $parsed
}

function Merge-MissingKeys {
    param(
        [Parameter(Mandatory)] [pscustomobject]$Existing,
        [Parameter(Mandatory)] [pscustomobject]$Template,
        [AllowEmptyString()] [string]$Prefix = '',
        # Do not make this parameter Mandatory: an empty List[string] is valid on the initial merge call.
        [ValidateNotNull()] [System.Collections.Generic.List[string]]$Added
    )
    if ($null -eq $Added) { throw 'Merge-MissingKeys requires an Added list.' }
    foreach ($entry in $Template.PSObject.Properties) {
        $key = $entry.Name
        $property = $Existing.PSObject.Properties[$key]
        if ($null -eq $property) {
            Add-Member -InputObject $Existing -MemberType NoteProperty -Name $key -Value $entry.Value
            [void]$Added.Add("$Prefix$key")
        } elseif (($property.Value -is [pscustomobject]) -and ($entry.Value -is [pscustomobject])) {
            Merge-MissingKeys -Existing $property.Value -Template $entry.Value -Prefix "$Prefix$key." -Added $Added
        }
        # Never replace an existing scalar, array, null, or custom setting.
    }
}

try {
    $projectRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
    $builtDll = if ([string]::IsNullOrWhiteSpace($BuiltDllPath)) { Join-Path $projectRoot 'build-skse-static-02\Aetherclime.dll' } else { $BuiltDllPath }
    $mo2Mod = 'D:\TES5_Hexrim\mods\[NoDelete] Aetherclime - Climate and Weather System'
    $mo2Plugins = Join-Path $mo2Mod 'SKSE\Plugins'
    $targetDll = Join-Path $mo2Plugins 'Aetherclime.dll'
    $templateConfig = Join-Path $projectRoot 'Data\SKSE\Plugins\Aetherclime\config.json'
    $activeConfig = Join-Path $mo2Plugins 'Aetherclime\config.json'

    Write-Host '=== AETHERCLIME: SAFE MO2 DEPLOYMENT ===' -ForegroundColor Cyan

    if (Get-Process -Name 'SkyrimSE', 'SkyrimVR' -ErrorAction SilentlyContinue) {
        throw 'Skyrim is running. Exit the game before deploying Aetherclime.'
    }
    if (-not (Test-Path -LiteralPath $builtDll -PathType Leaf)) {
        throw "Compiled DLL missing: $builtDll`nRun Build-Aetherclime.ps1 first."
    }
    if (-not (Test-Path -LiteralPath $mo2Plugins -PathType Container)) {
        throw "MO2 plugin folder not found: $mo2Plugins"
    }

    $marker = 'AETHERCLIME_BUILD_ALPHA50_RELEASE_READINESS'
    $builtDll = (Get-Item -LiteralPath $builtDll -ErrorAction Stop).FullName
    $binaryText = [System.Text.Encoding]::ASCII.GetString([System.IO.File]::ReadAllBytes($builtDll))
    if (-not ($binaryText.Contains($marker))) {
        throw 'Refusing deployment of DLL without the Alpha-50 milestone marker.'
    }
    # Preflight BOTH binaries before changing any MO2 file.
    $builtProbe = Join-Path (Split-Path -Path $builtDll -Parent) 'AetherclimeApiProbe.dll'
    $probeDirectory = Join-Path $mo2Plugins 'Aetherclime\Diagnostics'
    $targetProbe = Join-Path $probeDirectory 'AetherclimeApiProbe.dll'
    if (-not (Test-Path -LiteralPath $builtProbe -PathType Leaf)) {
        throw "Independent API consumer DLL missing: $builtProbe"
    }
    $probeText = [System.Text.Encoding]::ASCII.GetString([System.IO.File]::ReadAllBytes($builtProbe))
    if (-not ($probeText.Contains('AETHERCLIME_API_CONSUMER_PROBE_ALPHA50'))) {
        throw 'Independent API consumer DLL has the wrong milestone marker.'
    }
    # Preflight the JSON before changing any MO2 file.
    $configStatus = 'skipped'
    $template = $null
    $existing = $null
    $added = New-Object 'System.Collections.Generic.List[string]'
    $configExists = Test-Path -LiteralPath $activeConfig -PathType Leaf
    if (-not $SkipConfigSync) {
        if (-not (Test-Path -LiteralPath $templateConfig -PathType Leaf)) {
            throw "Repository template config missing: $templateConfig"
        }
        $template = Read-JsonObject $templateConfig
        if ($configExists) {
            $existing = Read-JsonObject $activeConfig
            Merge-MissingKeys -Existing $existing -Template $template -Prefix '' -Added $added
            $configStatus = if ($added.Count -gt 0) { 'merge' } else { 'up-to-date' }
        } else {
            $configStatus = 'new'
        }
    }

    $sourceHash = (Get-FileHash -LiteralPath $builtDll -Algorithm SHA256).Hash
    Copy-Item -LiteralPath $builtDll -Destination $targetDll -Force -ErrorAction Stop
    $targetHash = (Get-FileHash -LiteralPath $targetDll -Algorithm SHA256).Hash
    if ($sourceHash -ne $targetHash) {
        throw 'DLL SHA-256 verification failed: source and deployed files differ.'
    }
    Write-Host "[OK] Deployed DLL: $targetDll" -ForegroundColor Green
    Write-Host "[OK] Matching SHA-256: $targetHash" -ForegroundColor Green

    [void][System.IO.Directory]::CreateDirectory($probeDirectory)
    $probeSourceHash = (Get-FileHash -LiteralPath $builtProbe -Algorithm SHA256).Hash
    Copy-Item -LiteralPath $builtProbe -Destination $targetProbe -Force -ErrorAction Stop
    $probeTargetHash = (Get-FileHash -LiteralPath $targetProbe -Algorithm SHA256).Hash
    if ($probeSourceHash -ne $probeTargetHash) { throw 'API consumer DLL SHA-256 mismatch after deployment.' }
    Write-Host "[OK] Independent API consumer deployed and hash verified: $targetProbe" -ForegroundColor Green

    if ($SkipConfigSync) {
        Write-Host '[SKIP] Config sync disabled by -SkipConfigSync.' -ForegroundColor Yellow
    } elseif ($configStatus -eq 'new') {
        $configDir = Split-Path -Path $activeConfig -Parent
        if (-not (Test-Path -LiteralPath $configDir -PathType Container)) {
            [void][System.IO.Directory]::CreateDirectory($configDir)
        }
        Copy-Item -LiteralPath $templateConfig -Destination $activeConfig -ErrorAction Stop
        [void](Read-JsonObject $activeConfig)
        Write-Host "[OK] Created active config from repository template: $activeConfig" -ForegroundColor Green
    } elseif ($configStatus -eq 'up-to-date') {
        Write-Host '[OK] Active JSON already contains all template keys; no file changed.' -ForegroundColor Green
    } elseif ($configStatus -eq 'merge') {
        $configDir = Split-Path -Path $activeConfig -Parent
        $timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
        $backup = "$activeConfig.bak-$timestamp"
        $temp = Join-Path $configDir ('.config-json-deploy-' + [guid]::NewGuid().ToString('N') + '.tmp')
        try {
            $serialized = ConvertTo-Json -InputObject $existing -Depth 100
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($temp, $serialized + [Environment]::NewLine, $utf8NoBom)
            [void](Read-JsonObject $temp)
            # Atomic replacement on the same volume; preserves the original as backup.
            [System.IO.File]::Replace($temp, $activeConfig, $backup)
        } finally {
            if (Test-Path -LiteralPath $temp -PathType Leaf) {
                Remove-Item -LiteralPath $temp -Force
            }
        }
        Write-Host "[OK] Added $($added.Count) missing JSON key(s); kept existing values." -ForegroundColor Green
        foreach ($name in $added) { Write-Host "      + $name" -ForegroundColor DarkGray }
        Write-Host "[BACKUP] $backup" -ForegroundColor Cyan
    }

    if (-not $SkipConfigSync) {
        $active = Read-JsonObject $activeConfig
        foreach ($flag in @('experimentalLiveMonitor', 'experimentalMovementProbe', 'experimentalBoundaryProbe', 'experimentalWeatherCorrelationProbe')) {
            $field = $active.settings.PSObject.Properties[$flag]
            if ($null -ne $field -and $field.Value -eq $true) {
                Write-Host "[WARN] $flag is TRUE in active config (opt-in development mode)." -ForegroundColor Yellow
            }
        }
    }
    Write-Host '=== SUCCESS: DLL VERIFIED; CONFIG HANDLED SAFELY ===' -ForegroundColor Green
} catch {
    Write-Host "[FAIL] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
