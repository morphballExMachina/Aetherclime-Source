# Update timestamps on Git-modified and Git-untracked files only.
# Useful when copying a ZIP over an existing incremental CMake/Ninja tree.
# Does not edit file contents, tracked Git history, or build artifacts.
$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath '.git')) {
    throw 'Run this from the Aetherclime project root (the folder containing .git).'
}
$changed = @(git ls-files --modified --others --exclude-standard)
if ($LASTEXITCODE -ne 0) { throw 'git ls-files failed.' }
$staged = @(git diff --cached --name-only)
if ($LASTEXITCODE -ne 0) { throw 'git diff --cached failed.' }
$changed = @($changed + $staged | Sort-Object -Unique)
$stamp = Get-Date
$count = 0
foreach ($path in $changed) {
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        (Get-Item -LiteralPath $path).LastWriteTime = $stamp
        $count++
    }
}
Write-Host "[OK] Refreshed timestamps for $count changed/untracked source files." -ForegroundColor Green
