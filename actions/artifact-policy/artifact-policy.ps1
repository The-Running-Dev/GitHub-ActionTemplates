#Requires -Version 7.2
[CmdletBinding()]
param([switch] $RequireClassification, [string] $LegacyRetentionDays)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..' '_lib' 'Functions.psm1') -Force

$classification = Get-ActionInput 'classification'
if ($RequireClassification -and -not $classification) { throw 'Artifact classification is required.' }
if ($classification) {
    Import-Module (Join-Path $PSScriptRoot '..' '_lib' 'ArtifactPolicy.psm1') -Force
    Import-Module (Join-Path $PSScriptRoot '..' '_lib' 'ArtifactPaths.psm1') -Force
    $raw = $env:INPUT_MANAGED_POLICY
    $managed = Get-ActionInput 'managed' 'true'
    $requested = Get-ActionInput 'requested' 'false'
    if ($managed -cnotin @('true', 'false') -or $requested -cnotin @('true', 'false')) { throw 'managed and requested must be true or false.' }
    $managedRepository = $env:GITHUB_REPOSITORY -match '^(The-Running-Dev|AbsoluteZeroDev)/SubZeroDev\.' -or
        $env:GITHUB_REPOSITORY -eq 'The-Running-Dev/GitHub-ActionTemplates'
    $policy = $null
    if ($raw) {
        $arguments = @{ PolicyJson = $raw; Repository = $env:GITHUB_REPOSITORY; RepositoryId = $env:GITHUB_REPOSITORY_ID }
        $override = Get-ArtifactOverrideFile $env:GITHUB_WORKSPACE
        if ($override) { $arguments.OverrideJson = Get-Content -LiteralPath $override -Raw -Encoding utf8 }
        $policy = Read-ArtifactPolicy @arguments
        $provenance = if ($policy.Overrides.ContainsKey($classification)) { 'repository override' } else { 'central policy' }
        Add-ActionSummary "Artifact policy schema 1. Central: ``$($policy.Digest)``. Effective: ``$($policy.EffectiveDigest)``. Class: ``$classification`` ($provenance)."
        Set-ActionOutput 'policy-digest' $policy.Digest
        Set-ActionOutput 'effective-policy-digest' $policy.EffectiveDigest
    }
    else {
        if ($managedRepository -or $managed -ceq 'true') { throw 'Managed artifact policy variable is missing.' }
        if (Get-ArtifactOverrideFile $env:GITHUB_WORKSPACE) { throw 'Repository artifact overrides require a valid managed policy.' }
        Add-ActionSummary 'Artifact policy: external legacy compatibility settings.'
    }
    if (-not $PSBoundParameters.ContainsKey('LegacyRetentionDays')) { $LegacyRetentionDays = Get-ActionInput 'retention-days' '1' }
    $days = if ($policy) { 1 } else { (Get-ArtifactPolicy -RetentionDays $LegacyRetentionDays).RetentionDays }
    $decision = Get-GovernedArtifactDecision -Classification $classification -Status (Get-ActionInput 'status' 'success') `
        -Requested ($requested -ceq 'true') -Managed ([bool] $policy -or $managed -ceq 'true') -EventName $env:GITHUB_EVENT_NAME `
        -Policy $policy -LegacyRetentionDays $days
    Set-ActionOutput 'upload' $decision.Upload.ToString().ToLowerInvariant()
    Set-ActionOutput 'required' $decision.Required.ToString().ToLowerInvariant()
    Set-ActionOutput 'retention-days' "$($decision.RetentionDays)"
    return
}

$required = Get-ActionInput 'required' 'false'
if ($required -notin @('true', 'false')) { throw "required must be true or false." }
$decision = Get-ArtifactPolicy -Policy (Get-ActionInput 'policy' 'never') `
    -Required ($required -eq 'true') -Status (Get-ActionInput 'status' 'success') `
    -RetentionDays (Get-ActionInput 'retention-days' '1') `
    -RequiredRetentionDays (Get-ActionInput 'required-retention-days' '1')

Set-ActionOutput 'upload' $decision.Upload.ToString().ToLowerInvariant()
Set-ActionOutput 'required' $decision.Required.ToString().ToLowerInvariant()
Set-ActionOutput 'retention-days' "$($decision.RetentionDays)"
Add-ActionSummary "Artifact policy: ``$($decision.Policy)``; upload: **$($decision.Upload)**; required: **$($decision.Required)**; retention: **$($decision.RetentionDays) day(s)**."
