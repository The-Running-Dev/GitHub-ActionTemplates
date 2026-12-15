#Requires -Version 7.2
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Import-Module (Join-Path $PSScriptRoot '..' '_lib' 'Functions.psm1') -Force

$tag = Get-ActionInput 'tag'
if (-not $tag) {
    if ($env:GITHUB_REF_TYPE -ne 'tag') { throw "Set 'tag', or run on a tag push." }
    $tag = $env:GITHUB_REF_NAME
}
if (-not $env:GITHUB_REPOSITORY) { throw 'GITHUB_REPOSITORY is not set.' }

$repository = @('--repo', $env:GITHUB_REPOSITORY)

# Does nothing to a release that is already public.
gh release edit $tag @repository --draft=false | Out-Host
$url = (gh release view $tag @repository --json url --jq .url) -join ''

Set-ActionOutput 'url' $url
Add-ActionSummary "Published release [$tag]($url)."
