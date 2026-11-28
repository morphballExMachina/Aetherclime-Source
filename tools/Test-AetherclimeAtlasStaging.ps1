<# Alpha-36 optional Windows PowerShell 5.1 smoke test; touches temporary files only. #>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$root = Join-Path ([System.IO.Path]::GetTempPath()) ('Aetherclime-AtlasTest-' + [guid]::NewGuid().ToString('N'))
$checker = Join-Path $PSScriptRoot 'Test-AetherclimeAtlas.ps1'
$template = Join-Path $PSScriptRoot '..\Data\SKSE\Plugins\Aetherclime\config.json'
$pilot = Join-Path $PSScriptRoot 'AtlasPilot-Alpha36.json'
try {
    [void][System.IO.Directory]::CreateDirectory($root)
    $original = Join-Path $root 'original.json'
    $preview = Join-Path $root 'preview.json'
    $blocked = Join-Path $root 'blocked.json'
    Copy-Item -LiteralPath $template -Destination $original
    $hash = (Get-FileHash -LiteralPath $original -Algorithm SHA256).Hash
    powershell -NoProfile -ExecutionPolicy Bypass -File $checker -ConfigPath $original -ProposalPath $pilot -PreviewConfigPath $preview -TreatWarningsAsErrors
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $preview -PathType Leaf)) { throw 'Valid pilot staging failed.' }
    $before = ConvertFrom-Json ([System.IO.File]::ReadAllText($original))
    $after = ConvertFrom-Json ([System.IO.File]::ReadAllText($preview))
    if ($after.geography.atlasZones.Count -ne ($before.geography.atlasZones.Count + 4) -or
        $after.settings.geographicAtlasEnabled -ne $true -or
        $after.settings.geographicContinuityEnabled -ne $before.settings.geographicContinuityEnabled -or
        $after.geography.anchors.Count -ne $before.geography.anchors.Count) { throw 'Staged output has unexpected settings or counts.' }
    $previewHash = (Get-FileHash -LiteralPath $preview -Algorithm SHA256).Hash
    powershell -NoProfile -ExecutionPolicy Bypass -File $checker -ConfigPath $original -ProposalPath $pilot -PreviewConfigPath $preview
    if ($LASTEXITCODE -eq 0 -or (Get-FileHash -LiteralPath $preview -Algorithm SHA256).Hash -ne $previewHash) { throw 'Existing staging file was not protected.' }
    powershell -NoProfile -ExecutionPolicy Bypass -File $checker -ConfigPath $preview -ProposalPath $pilot -PreviewConfigPath $blocked
    if ($LASTEXITCODE -eq 0 -or (Test-Path -LiteralPath $blocked)) { throw 'Duplicate pilot was not rejected.' }
    $conflict = Join-Path $root 'conflict.json'
    @'
{"atlasZones":[{"label":"Opposing anchor test","regionKey":"eastmarch","worldspaceFormId":60,"minXRaw":3900,"maxXRaw":4000,"minYRaw":0,"maxYRaw":100}]}
'@ | Set-Content -LiteralPath $conflict -Encoding UTF8
    powershell -NoProfile -ExecutionPolicy Bypass -File $checker -ConfigPath $original -ProposalPath $conflict -PreviewConfigPath $blocked
    if ($LASTEXITCODE -eq 0 -or (Test-Path -LiteralPath $blocked)) { throw 'Opposing anchor overlap was not rejected.' }
    if ((Get-FileHash -LiteralPath $original -Algorithm SHA256).Hash -ne $hash) { throw 'Original config changed.' }
    Write-Host '[OK] Alpha-36 staging smoke test passed. Expected failures above are intentional.' -ForegroundColor Green
    exit 0
} catch {
    Write-Host "[FAIL] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
} finally {
    if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
}
