#Requires -Version 7.2
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..' '_lib' 'Functions.psm1') -Force
if ($env:INPUT_OUTCOME -ne 'success' -or $env:INPUT_ARTIFACT_ID -notmatch '^[1-9][0-9]*$') { $env:INPUT_OUTCOME = 'failure' }
& (Join-Path $PSScriptRoot '..' 'artifact-result' 'artifact-result.ps1')
if ($env:INPUT_OUTCOME -eq 'success') {
    Set-ActionOutput 'run-attempt' $env:GITHUB_RUN_ATTEMPT
    Set-ActionOutput 'classification' $env:INPUT_CLASSIFICATION
}
