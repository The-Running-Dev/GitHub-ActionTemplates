# Stands in for a repository's own check of the packages it built: runs on every runner, after
# packaging, from the repository root.
$ErrorActionPreference = 'Stop'

$extension = if ($IsWindows) { 'exe' } elseif ($IsLinux) { 'AppImage' } else { 'dmg' }
$package = Join-Path $PSScriptRoot 'out' "Fixture-1.0.0.$extension"
if (-not (Test-Path -LiteralPath $package -PathType Leaf)) { throw "The package $package was not built." }
Write-Host "Checked $package"
