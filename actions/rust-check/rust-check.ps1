#Requires -Version 7.2
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Import-Module (Join-Path $PSScriptRoot '..' '_lib' 'Functions.psm1') -Force

$workspace = [System.IO.Path]::GetFullPath($(if ($env:GITHUB_WORKSPACE) { $env:GITHUB_WORKSPACE } else { (Get-Location).Path }))
$project = Get-ActionInput 'path' '.'
$toolchain = Get-ActionInput 'toolchain' 'stable'

# The name becomes a `+<toolchain>` argument of cargo.
if ($toolchain -notmatch '^[A-Za-z0-9._-]+$') { throw "The toolchain '$toolchain' is not a rustup toolchain name." }
$path = Resolve-WorkspacePath $project $workspace 'path' -AllowRoot
if (-not (Test-Path -LiteralPath (Join-Path $path 'Cargo.toml') -PathType Leaf)) { throw "The path '$project' has no Cargo.toml." }

rustup toolchain install $toolchain --profile minimal --component clippy
Push-Location -LiteralPath $path
try {
    cargo "+$toolchain" build --release
    cargo "+$toolchain" test
    cargo "+$toolchain" clippy --all-targets '--' -D warnings
}
finally { Pop-Location }

Add-ActionSummary "Built, tested and linted ``$project`` with Rust ``$toolchain``."
