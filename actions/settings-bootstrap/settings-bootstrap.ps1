#Requires -Version 7.2
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..' '_lib' 'Functions.psm1') -Force

$token = Get-ActionInput 'token'
$apiKey = Get-ActionInput 'api-key'
$accessId = Get-ActionInput 'access-client-id'
$accessSecret = Get-ActionInput 'access-client-secret'
# Masked before anything else can print them.
foreach ($secret in $token, $apiKey, $accessId, $accessSecret) { if ($secret) { Write-Host "::add-mask::$secret" } }

$portainerUrl = (Get-ActionInput 'portainer-url').TrimEnd('/')
$stackId = Get-ActionInput 'stack-id'
$stackName = Get-ActionInput 'stack-name'
$plainNames = @(Split-ActionList (Get-ActionInput 'plain-names'))
$skipNames = @(Split-ActionList (Get-ActionInput 'skip-names'))
$requiredSecrets = @(Split-ActionList (Get-ActionInput 'required-secrets'))
$settingsFile = Get-ActionInput 'settings-file' 'deploy/production.tfvars.json'
$secretName = Get-ActionInput 'secret-name' 'STACK_SECRETS'
$environment = Get-ActionInput 'environment' 'infrastructure'
$approval = Get-ActionInput 'approval-environment' 'infrastructure-approval'
$reviewerText = Get-ActionInput 'reviewer-id'
$branch = Get-ActionInput 'branch' 'main'
$write = (Get-ActionInput 'write' 'false') -eq 'true'
$pushBranch = Get-ActionInput 'push-branch'
$repository = $env:GITHUB_REPOSITORY

# Plain HTTP is accepted only for a loopback test server: the API key travels in a header.
if ($portainerUrl -notmatch '^https://[^/\s]+$' -and $portainerUrl -notmatch '^http://(127\.0\.0\.1|localhost)(:\d+)?$') {
    throw "The portainer-url '$portainerUrl' must be an https:// base URL without a path."
}
if ($stackId -notmatch '^\d+$') { throw "The stack-id '$stackId' must be a number." }
if (-not $stackName) { throw 'The stack-name input is required.' }
if (-not $apiKey) { throw 'The api-key input is required.' }
if ($plainNames.Count -eq 0) { throw 'The plain-names input is required: list the settings that may be public.' }
foreach ($name in $environment, $approval, $secretName) {
    if ($name -notmatch '^[A-Za-z0-9_.-]+$') { throw "The name '$name' has characters GitHub does not allow." }
}
if ($write) {
    if ($reviewerText -notmatch '^\d+$') { throw "The reviewer-id '$reviewerText' must be a GitHub user ID." }
    if (-not $token) { throw 'The token input is required to write.' }
    if (-not $repository) { throw 'GITHUB_REPOSITORY is not set.' }
    if ($pushBranch -and ($pushBranch -notmatch '^[A-Za-z0-9._/-]+$' -or $pushBranch -match '\.\.|^[-/]|/$')) { throw "The push-branch '$pushBranch' is not a usable branch name." }
}
$workspace = if ($env:GITHUB_WORKSPACE) { $env:GITHUB_WORKSPACE } else { (Get-Location).Path }
$settingsPath = Resolve-WorkspacePath $settingsFile -Workspace $workspace -Name 'settings-file'

# Read the stack. Every value is masked before the names are listed.
$headers = @{ 'X-API-Key' = $apiKey }
if ($accessId) {
    $headers['CF-Access-Client-Id'] = $accessId
    $headers['CF-Access-Client-Secret'] = $accessSecret
}
try {
    $stack = Invoke-RestMethod -Headers $headers -Uri "$portainerUrl/api/stacks/$stackId" -TimeoutSec 30
}
catch {
    # The response body could echo a setting, so only the status is reported.
    $status = if ($_.Exception.Response) { [int] $_.Exception.Response.StatusCode } else { 'no answer' }
    throw "Reading stack $stackId failed ($status)."
}
if ($stack.Name -cne $stackName) { throw "Stack $stackId is '$($stack.Name)', not '$stackName'." }

$looksSecret = 'PASSWORD|SECRET|TOKEN|PRIVATE|_KEY$'
$plain = [ordered]@{}
$secrets = [ordered]@{}
foreach ($entry in @($stack.Env | Sort-Object name)) {
    $name = [string] $entry.name
    $value = [string] $entry.value
    if ($skipNames -contains $name) { continue }
    if ($plainNames -ccontains $name -and $name -notmatch $looksSecret) {
        $plain[$name] = $value
    }
    else {
        if ($value) { foreach ($line in $value -split "`r?`n") { if ($line) { Write-Host "::add-mask::$line" } } }
        $secrets[$name] = $value
    }
}
$missing = @($requiredSecrets | Where-Object { -not $secrets.Contains($_) })
if ($missing.Count) { throw "Stack $stackId has no $($missing -join ', ') among its secrets." }

Set-ActionOutput 'plain-count' "$($plain.Count)"
Set-ActionOutput 'secret-count' "$($secrets.Count)"
$listed = @(
    "Public, written to ``$settingsFile`` ($($plain.Count)): $($plain.Keys -join ', ')"
    "Secret, stored as ``$secretName`` in ``$environment`` ($($secrets.Count)): $($secrets.Keys -join ', ')"
    "Skipped: $($skipNames -join ', ')"
)
$listed | ForEach-Object { Write-Host $_ }
Add-ActionSummary (($listed | ForEach-Object { "- $_" }) -join "`n")

if (-not $write) {
    Write-Host 'Names only; nothing written. Run again with write to store them.'
    Add-ActionSummary "`nNames only; nothing written. Run again with **write** to store them."
    return
}

$gh = if ($env:GHAT_GH) { $env:GHAT_GH } else { 'gh' }
$env:GH_TOKEN = $token

function Invoke-GitHub([string] $Method, [string] $Path, $Body) {
    $Body | ConvertTo-Json -Depth 5 -Compress | & $gh api -X $Method "repos/$repository/$Path" --input - | Out-Null
    if ($LASTEXITCODE) { throw "gh api $Method $Path failed." }
}

function Set-BranchOnly([string] $Name) {
    $existing = @(& $gh api "repos/$repository/environments/$Name/deployment-branch-policies" --jq '.branch_policies[].name')
    if ($LASTEXITCODE) { throw "Could not read the branch policies of $Name." }
    if ($existing -notcontains $branch) {
        Invoke-GitHub POST "environments/$Name/deployment-branch-policies" @{ name = $branch; type = 'branch' }
    }
}

# The credentials environment must exist already (it holds them); only its branch policy is checked.
& $gh api "repos/$repository/environments/$environment" --jq '.name' | Out-Null
if ($LASTEXITCODE) { throw "The $environment environment does not exist. Set its credentials first." }

$branchOnly = @{ protected_branches = $false; custom_branch_policies = $true }
Invoke-GitHub PUT "environments/$approval" @{
    deployment_branch_policy = $branchOnly
    prevent_self_review      = $false # the owner pushes and approves
    reviewers                = @(@{ type = 'User'; id = [int64] $reviewerText })
}
Set-BranchOnly $approval

$secrets | ConvertTo-Json -Depth 2 -Compress | & $gh secret set $secretName --env $environment --repo $repository
if ($LASTEXITCODE) { throw "Setting $secretName failed." }

$json = (@{ env = $plain } | ConvertTo-Json -Depth 3) -replace "`r`n", "`n"
New-Item -ItemType Directory -Path (Split-Path -Parent $settingsPath) -Force | Out-Null
Set-Content -LiteralPath $settingsPath -Value "$json`n" -Encoding utf8NoBOM -NoNewline

$done = "``$approval`` created ($branch only, reviewer $reviewerText); ``$secretName`` set; ``$settingsFile`` written."
Write-Host $done
Add-ActionSummary "`n$done"

if ($pushBranch) {
    $git = if ($env:GHAT_GIT) { $env:GHAT_GIT } else { 'git' }
    function Invoke-Git { & $git -C $workspace @args; if ($LASTEXITCODE) { throw "git $($args[0]) failed." } }
    Invoke-Git config user.name 'github-actions[bot]'
    Invoke-Git config user.email '41898282+github-actions[bot]@users.noreply.github.com'
    Invoke-Git checkout -B $pushBranch
    Invoke-Git add -- $settingsPath
    & $git -C $workspace diff --cached --quiet
    if ($LASTEXITCODE -eq 0) {
        Write-Host "$settingsFile already matches the stack; nothing to push."
        Add-ActionSummary "`n``$settingsFile`` already matches the stack; nothing to push."
        return
    }
    Invoke-Git commit -m 'Commit the plain production settings'
    Invoke-Git push --force origin "HEAD:refs/heads/$pushBranch"
    $compare = "$($env:GITHUB_SERVER_URL)/$repository/compare/$($branch)...$($pushBranch)?expand=1"
    Set-ActionOutput 'compare-url' $compare
    Add-ActionSummary "`nOpen a pull request: $compare"
}
