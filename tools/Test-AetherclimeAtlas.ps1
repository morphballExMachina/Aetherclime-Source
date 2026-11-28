<#
.SYNOPSIS
  Alpha-36 preflight and optional staging for Aetherclime provisional geographic atlas data.
.DESCRIPTION
  Requires only Windows PowerShell 5.1. Does NOT load Skyrim, modify JSON,
  alter the MO2 mod, or replace the C++ config and runtime safety checks.
  -ProposalPath checks a proposed array in combination with the current config.
  -PreviewConfigPath writes a NEW staged JSON file with the atlas enabled, never
  overwriting any existing file. Installation remains a separate manual action.
  Opposing atlas/atlas or atlas/survey overlaps are errors for content authors;
  the native runtime already rejects such areas as ambiguous if encountered.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\Test-AetherclimeAtlas.ps1
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\Test-AetherclimeAtlas.ps1 -ConfigPath 'D:\TES5_Hexrim\mods\[NoDelete] Aetherclime - Climate and Weather System\SKSE\Plugins\Aetherclime\config.json'
#>
[CmdletBinding()]
param(
    [string]$ConfigPath = $null,
    [switch]$TreatWarningsAsErrors,
    [string]$ProposalPath,
    [string]$PreviewConfigPath
)
$ErrorActionPreference = 'Stop'

# Resolve the default only after parameter binding; PSScriptRoot is now available.
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path -Path $PSScriptRoot -ChildPath '..\Data\SKSE\Plugins\Aetherclime\config.json'
}
$issues = New-Object 'System.Collections.Generic.List[object]'
function Add-Issue([string]$level, [string]$message) {
    [void]$issues.Add([pscustomobject]@{ Level=$level; Message=$message })
}
function Get-Field([object]$obj, [string]$name) {
    if ($null -eq $obj) { return $null }
    $property = $obj.PSObject.Properties[$name]
    if ($null -eq $property) { return $null }
    # Prevent PowerShell from unrolling a single-item JSON array into a scalar.
    return ,$property.Value
}
function Get-Text([object]$obj, [string]$key, [string]$path) {
    $value = Get-Field $obj $key
    if (-not ($value -is [string]) -or [string]::IsNullOrWhiteSpace($value)) {
        Add-Issue 'ERROR' "$path.$key must be a nonempty string."
        return $null
    }
    if ($value.Length -gt 96) { Add-Issue 'ERROR' "$path.$key must be <= 96 characters." }
    return [string]$value
}
function Get-Number([object]$obj, [string]$key, [string]$path) {
    $value = Get-Field $obj $key
    if (($null -eq $value) -or ($value -is [bool]) -or
        -not ($value -is [byte] -or $value -is [int] -or $value -is [long] -or
              $value -is [double] -or $value -is [single] -or $value -is [decimal])) {
        Add-Issue 'ERROR' "$path.$key must be a JSON number."
        return $null
    }
    $number = [double]$value
    if ([double]::IsInfinity($number) -or [double]::IsNaN($number)) {
        Add-Issue 'ERROR' "$path.$key must be finite."
        return $null
    }
    return $number
}
function Read-Zones([object[]]$items, [object]$profileKeys) {
    $valid = New-Object 'System.Collections.Generic.List[object]'
    if ($items.Count -gt 32) { Add-Issue 'ERROR' 'geography.atlasZones exceeds 32 entries.' }
    for ($i = 0; $i -lt $items.Count; $i++) {
        $obj = $items[$i]
        $path = "geography.atlasZones[$i]"
        if (-not ($obj -is [pscustomobject])) {
            Add-Issue 'ERROR' "$path must be an object."
            continue
        }
        $label = Get-Text $obj 'label' $path
        $region = Get-Text $obj 'regionKey' $path
        $world = Get-Number $obj 'worldspaceFormId' $path
        $x0 = Get-Number $obj 'minXRaw' $path
        $x1 = Get-Number $obj 'maxXRaw' $path
        $y0 = Get-Number $obj 'minYRaw' $path
        $y1 = Get-Number $obj 'maxYRaw' $path
        if ($null -eq $label -or $null -eq $region -or $null -eq $world -or
            $null -eq $x0 -or $null -eq $x1 -or $null -eq $y0 -or $null -eq $y1) { continue }
        if (-not $profileKeys.Contains($region)) {
            Add-Issue 'ERROR' "$path has unconfigured regionKey '$region'."
            continue
        }
        if ($world -lt 1 -or $world -gt 4294967295 -or [math]::Truncate($world) -ne $world -or
            [math]::Abs($x0) -gt 10000000 -or [math]::Abs($x1) -gt 10000000 -or
            [math]::Abs($y0) -gt 10000000 -or [math]::Abs($y1) -gt 10000000 -or
            $x0 -ge $x1 -or $y0 -ge $y1 -or $x1 - $x0 -gt 12288 -or $y1 - $y0 -gt 12288) {
            Add-Issue 'ERROR' "$path has invalid worldspace, coordinate bounds, or exceeds the 12,288-unit axis limit."
            continue
        }
        [void]$valid.Add([pscustomobject]@{Label=$label;Region=$region;World=$world;
            MinX=$x0;MaxX=$x1;MinY=$y0;MaxY=$y1})
    }
    return @($valid.ToArray())
}
function Read-Samples([object[]]$items, [object]$profileKeys, [string]$arrayName, [int]$maxCount, [double]$maxRadius) {
    $valid = New-Object 'System.Collections.Generic.List[object]'
    if ($items.Count -gt $maxCount) { Add-Issue 'ERROR' "geography.$arrayName exceeds $maxCount entries." }
    for ($i = 0; $i -lt $items.Count; $i++) {
        $obj = $items[$i]
        $path = "geography.$arrayName[$i]"
        if (-not ($obj -is [pscustomobject])) {
            Add-Issue 'ERROR' "$path must be an object."
            continue
        }
        $label=Get-Text $obj 'label' $path
        $region=Get-Text $obj 'regionKey' $path
        $world=Get-Number $obj 'worldspaceFormId' $path
        $x=Get-Number $obj 'xRaw' $path
        $y=Get-Number $obj 'yRaw' $path
        $radius=Get-Number $obj 'radiusRawUnits' $path
        if ($null -eq $label -or $null -eq $region -or $null -eq $world -or
            $null -eq $x -or $null -eq $y -or $null -eq $radius) { continue }
        if (-not $profileKeys.Contains($region)) {
            Add-Issue 'ERROR' "$path has unconfigured regionKey '$region'."
            continue
        }
        if ($world -lt 1 -or $world -gt 4294967295 -or [math]::Truncate($world) -ne $world -or
            [math]::Abs($x) -gt 10000000 -or [math]::Abs($y) -gt 10000000 -or
            $radius -le 0 -or $radius -gt $maxRadius) {
            Add-Issue 'ERROR' "$path has invalid worldspace, XY, or survey radius."
            continue
        }
        [void]$valid.Add([pscustomobject]@{Label=$label;Region=$region;World=$world;
            X=$x;Y=$y;Radius=$radius})
    }
    return @($valid.ToArray())
}

try {
    $fullPath = [System.IO.Path]::GetFullPath($ConfigPath)
    Write-Host '=== AETHERCLIME ALPHA-36: GEOGRAPHIC ATLAS PREFLIGHT ===' -ForegroundColor Cyan
    Write-Host "Config: $fullPath"
    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        throw "No configuration at: $fullPath"
    }
    $doc = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($fullPath)) -ErrorAction Stop
    if (-not ($doc -is [pscustomobject]) -or (Get-Field $doc 'schemaVersion') -ne 1) {
        throw 'Expected Aetherclime config object with schemaVersion 1.'
    }
    $geo = Get-Field $doc 'geography'
    if ($null -eq $geo) { $geo = [pscustomobject]@{} }
    if (-not ($geo -is [pscustomobject])) { throw 'geography must be a JSON object.' }
    $atlas = Get-Field $geo 'atlasZones'
    $survey = Get-Field $geo 'provisionalSamples'
    $anchors = Get-Field $geo 'anchors'
    $hasProposal = -not [string]::IsNullOrWhiteSpace($ProposalPath)
    $stage = -not [string]::IsNullOrWhiteSpace($PreviewConfigPath)
    if ($stage -and -not $hasProposal) { throw '-PreviewConfigPath requires -ProposalPath.' }
    if ($hasProposal) {
        # Missing arrays inherit native defaults, not empty coverage. Refuse a
        # potentially misleading merge; use the synced, complete MO2 config.
        if (-not ($atlas -is [array]) -or -not ($survey -is [array]) -or -not ($anchors -is [array])) {
            throw 'Proposal preflight requires explicit geography.anchors, provisionalSamples and atlasZones arrays in the current config. Run deployment config sync first.'
        }
        $proposal = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText([System.IO.Path]::GetFullPath($ProposalPath))) -ErrorAction Stop
        if (-not ($proposal -is [pscustomobject])) { throw 'Expected a proposal JSON object.' }
        $newZones = Get-Field $proposal 'atlasZones'
        if (-not ($newZones -is [array]) -or $newZones.Count -eq 0) { throw 'Proposal atlasZones must be a nonempty array.' }
        $atlas = @($atlas) + @($newZones)
        Write-Host "Proposed additions: $($newZones.Count) (combined geometry checked below)"
    }
    if ($null -eq $anchors) { $anchors = @() }
    if (-not ($anchors -is [array])) { throw 'geography.anchors must be an array.' }
    if ($null -eq $atlas) { $atlas = @() }
    if ($null -eq $survey) { $survey = @() }
    if (-not ($atlas -is [array]) -or -not ($survey -is [array])) {
        throw 'geography.atlasZones and geography.provisionalSamples must be arrays.'
    }
    $profileKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    # Mirrors the built-in DefaultConfig region keys; custom JSON regions extend it.
    foreach ($key in @('temperate','whiterun','falkreath','rift','eastmarch',
        'winterhold','pale','reach','haafingar','hjaalmarch')) { [void]$profileKeys.Add($key) }
    $custom = Get-Field $doc 'regions'
    if ($null -ne $custom -and -not ($custom -is [pscustomobject])) { throw 'regions must be an object.' }
    if ($null -ne $custom) {
        foreach ($property in $custom.PSObject.Properties) { [void]$profileKeys.Add($property.Name) }
    }
    $zones = @(Read-Zones $atlas $profileKeys)
    $samples = @(Read-Samples $survey $profileKeys 'provisionalSamples' 16 12288)
    $anchorPoints = @(Read-Samples $anchors $profileKeys 'anchors' 64 65536)
    for ($i = 0; $i -lt $zones.Count; $i++) {
        $a = $zones[$i]
        for ($j = $i + 1; $j -lt $zones.Count; $j++) {
            $b = $zones[$j]
            if ($a.World -ne $b.World) { continue }
            if ([string]::Equals($a.Label, $b.Label, [StringComparison]::Ordinal)) {
                 $duplicateLevel = if ($hasProposal) {'ERROR'} else {'WARNING'}
                Add-Issue $duplicateLevel "Duplicate atlas label '$($a.Label)' in worldspace $($a.World); diagnostics may be confusing."
            }
            # Runtime boundaries are INCLUSIVE. Shared edges/corners overlap.
            if ($a.MinX -le $b.MaxX -and $b.MinX -le $a.MaxX -and
                $a.MinY -le $b.MaxY -and $b.MinY -le $a.MaxY) {
                if ($a.Region -cne $b.Region) {
                    Add-Issue 'ERROR' "Conflicting atlas profiles: '$($a.Label)' [$($a.Region)] vs '$($b.Label)' [$($b.Region)]; affected points become ambiguous."
                } else {
                    Add-Issue 'INFO' "Same-region atlas overlap: '$($a.Label)' / '$($b.Label)' [$($a.Region)]."
                }
            }
        }
        foreach ($point in $anchorPoints) {
            if ($a.World -ne $point.World -or $a.Region -ceq $point.Region) { continue }
            $cx = [math]::Max($a.MinX, [math]::Min($point.X, $a.MaxX))
            $cy = [math]::Max($a.MinY, [math]::Min($point.Y, $a.MaxY))
            $distance = [math]::Sqrt([math]::Pow($point.X - $cx, 2) + [math]::Pow($point.Y - $cy, 2))
            if ($distance -le $point.Radius) {
                Add-Issue 'ERROR' "Conflicting atlas/anchor coverage: '$($a.Label)' [$($a.Region)] vs '$($point.Label)' [$($point.Region)]; anchor priority would hide proposed coverage."
            }
        }
        foreach ($point in $samples) {
            if ($a.World -ne $point.World -or $a.Region -ceq $point.Region) { continue }
            $cx = [math]::Max($a.MinX, [math]::Min($point.X, $a.MaxX))
            $cy = [math]::Max($a.MinY, [math]::Min($point.Y, $a.MaxY))
            $distance = [math]::Sqrt([math]::Pow($point.X - $cx, 2) + [math]::Pow($point.Y - $cy, 2))
            if ($distance -le $point.Radius) {
                Add-Issue 'ERROR' "Conflicting atlas/survey coverage: '$($a.Label)' [$($a.Region)] vs '$($point.Label)' [$($point.Region)]; affected points become ambiguous."
            }
        }
    }
    foreach ($issue in $issues) {
        $color = if ($issue.Level -eq 'ERROR') {'Red'} elseif ($issue.Level -eq 'WARNING') {'Yellow'} else {'DarkGray'}
        Write-Host "[$($issue.Level)] $($issue.Message)" -ForegroundColor $color
    }
    $errors = @($issues | Where-Object {$_.Level -eq 'ERROR'}).Count
    $warnings = @($issues | Where-Object {$_.Level -eq 'WARNING'}).Count
    Write-Host "Atlas: $($zones.Count) valid patches; surveys: $($samples.Count) valid samples; anchors: $($anchorPoints.Count) checked; errors: $errors; warnings: $warnings"
    if ($errors -gt 0 -or ($TreatWarningsAsErrors -and $warnings -gt 0)) {
        Write-Host '[FAIL] Fix the atlas data before distributing a coverage pack.' -ForegroundColor Red
        exit 1
    }
    if ($stage) {
        $settings = Get-Field $doc 'settings'
        if (-not ($settings -is [pscustomobject])) { throw 'Staging requires an explicit settings object.' }
        $fallbackFlag = Get-Field $settings 'geographicFallbackEnabled'
        if (-not ($fallbackFlag -is [bool]) -or -not $fallbackFlag) {
            throw 'Staging requires geographicFallbackEnabled=true in the current config. Do not silently enable it.'
        }
        $geo.atlasZones = $atlas
        if ($null -eq $settings.PSObject.Properties['geographicAtlasEnabled']) {
            $settings | Add-Member -NotePropertyName 'geographicAtlasEnabled' -NotePropertyValue $true
        } else { $settings.geographicAtlasEnabled = $true }
        $stagedPath = [System.IO.Path]::GetFullPath($PreviewConfigPath)
        $json = ConvertTo-Json -InputObject $doc -Depth 100
        # CreateNew is atomic for collision detection; never replace a source,
        # an existing staged file, or an active MO2 config by accident.
        $stream = [System.IO.File]::Open($stagedPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write)
        try {
            $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes($json + [Environment]::NewLine)
            $stream.Write($bytes, 0, $bytes.Length)
        } finally { $stream.Dispose() }
        Write-Host "[OK] Staged atlas-enabled config: $stagedPath. Active config was not changed." -ForegroundColor Green
    } else {
        Write-Host '[OK] Atlas data preflight passed. No file was changed.' -ForegroundColor Green
    }
    exit 0
} catch {
    Write-Host "[FAIL] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
