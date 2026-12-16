#Requires -Version 7.2
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..' '_lib' 'Functions.psm1') -Force
Import-Module (Join-Path $PSScriptRoot '..' '_lib' 'ArtifactCleanup.psm1') -Force

if ($env:GITHUB_API_URL -cne 'https://api.github.com' -or -not $env:INPUT_TOKEN) {
    throw 'Cleanup requires GitHub.com and the current repository Actions token.'
}
$headers = @{
    Authorization = "Bearer $env:INPUT_TOKEN"
    Accept = 'application/vnd.github+json'
    'X-GitHub-Api-Version' = '2022-11-28'
}
$api = {
    param([string] $Method, [string] $Endpoint)
    $response = Invoke-WebRequest -Method $Method -Uri "https://api.github.com/$Endpoint" -Headers $headers `
        -MaximumRedirection 0 -TimeoutSec 30 -SkipHttpErrorCheck
    @{
        Status = [int] $response.StatusCode
        Body = if ($response.StatusCode -eq 200) { ConvertFrom-Json -InputObject $response.Content -AsHashtable -Depth 30 } else { $null }
    }
}
$audit = {
    param([long] $Id, [string] $State)
    Write-Host "Artifact $Id $State."
    Add-ActionSummary "- Artifact ``$Id`` $State."
}
try {
    Invoke-ArtifactCleanup -Api $api -Audit $audit -Repository $env:GITHUB_REPOSITORY -RepositoryId $env:GITHUB_REPOSITORY_ID `
        -RunId $env:GITHUB_RUN_ID -Attempt $env:GITHUB_RUN_ATTEMPT -HeadSha $env:GITHUB_SHA -PolicyJson $env:INPUT_MANAGED_POLICY `
        -ContractJson $env:INPUT_CONTRACT -ReceiptJson $env:INPUT_RECEIPTS -Confirm:$false
}
catch {
    Add-ActionSummary 'Handoff cleanup stopped. Consult the error and per-ID audit for the verified state.'
    throw
}
