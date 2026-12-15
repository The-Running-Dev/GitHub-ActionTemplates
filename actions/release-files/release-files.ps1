#Requires -Version 7.2
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..' '_lib' 'Functions.psm1') -Force

$workspace = [System.IO.Path]::GetFullPath($(if ($env:GITHUB_WORKSPACE) { $env:GITHUB_WORKSPACE } else { (Get-Location).Path }))
$path = Get-ActionInput 'path'
$expected = Get-ActionInput 'count'
$metadata = Split-ActionList (Get-ActionInput 'metadata')
$version = Get-ActionInput 'version'
$tagPrefix = Get-ActionInput 'tag-prefix' 'v'

if (-not $path) { throw "Set 'path' to the folder with the release files." }
$folder = Resolve-WorkspacePath $path $workspace 'path'
if (-not (Test-Path -LiteralPath $folder -PathType Container)) { throw "The path '$path' does not exist." }

if (-not $version) {
    if ($env:GITHUB_REF_TYPE -ne 'tag') { throw "Set 'version', or run on a tag push." }
    $tag = $env:GITHUB_REF_NAME
    $version = if ($tagPrefix -and $tag.StartsWith($tagPrefix)) { $tag.Substring($tagPrefix.Length) } else { $tag }
}

$files = @(Get-ChildItem -LiteralPath $folder -File -Recurse)
Write-Host "Files in ${path}:"
$files | ForEach-Object { Write-Host "  $([System.IO.Path]::GetRelativePath($folder, $_.FullName).Replace('\', '/')) ($($_.Length) bytes)" }

if ($expected -and [int] $expected -gt 0 -and $files.Count -ne [int] $expected) {
    throw "Expected $expected file(s) in '$path', found $($files.Count)."
}

# `version: 1.2.3` at the start of a line; electron-builder writes it unquoted.
foreach ($name in $metadata) {
    $file = Resolve-WorkspacePath (Join-Path $path $name) $workspace 'metadata'
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "The metadata file '$name' is not in '$path'." }

    $line = @(Get-Content -LiteralPath $file | Where-Object { $_ -match '^version:\s*' }) | Select-Object -First 1
    $named = if ($line) { ($line -replace '^version:\s*', '').Trim().Trim('"', "'") } else { '' }
    if ($named -ne $version) {
        $found = if ($named) { "'$named'" } else { 'no version' }
        Write-Host "::error file=$($file.Replace('\', '/'))::$name names $found, not '$version'."
        throw "The metadata file '$name' names $found, not '$version'."
    }
}

Set-ActionOutput 'count' "$($files.Count)"
Set-ActionOutput 'version' $version
$checked = if ($metadata) { ", metadata for $version" } else { '' }
Add-ActionSummary "Release files: $($files.Count) file(s)$checked."
