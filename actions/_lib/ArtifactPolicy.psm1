#Requires -Version 7.2

Set-StrictMode -Version Latest

$classModes = [ordered]@{
    OptionalBuild = 'OptIn'
    IntermediateHandoff = 'Required'
    Diagnostics = 'Failure'
    TestResults = 'WhenRequested'
    AcceptanceEvidence = 'Preserve'
    ReleaseAcceptanceEvidence = 'Preserve'
    SignedReleaseStaging = 'Required'
    DeploymentEvidence = 'Preserve'
    DockerBuildRecord = 'OptIn'
}

function Assert-UniqueJsonKey([System.Text.Json.JsonElement] $Element) {
    if ($Element.ValueKind -eq 'Object') {
        $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($property in $Element.EnumerateObject()) {
            if (-not $seen.Add($property.Name)) { throw 'Artifact policy contains a duplicate key.' }
            Assert-UniqueJsonKey $property.Value
        }
    }
    elseif ($Element.ValueKind -eq 'Array') {
        foreach ($child in $Element.EnumerateArray()) { Assert-UniqueJsonKey $child }
    }
}

function ConvertFrom-ArtifactJson([string] $Json, [int] $Limit = 49152) {
    if ([Text.Encoding]::UTF8.GetByteCount($Json) -gt $Limit) { throw 'Artifact policy JSON exceeds its size limit.' }
    try { $document = [System.Text.Json.JsonDocument]::Parse($Json) }
    catch { throw 'Artifact policy must be valid JSON.' }
    try {
        if ($document.RootElement.ValueKind -ne 'Object') { throw 'Artifact policy must be a JSON object.' }
        Assert-UniqueJsonKey $document.RootElement
        ConvertFrom-Json -InputObject $Json -AsHashtable -Depth 20 -NoEnumerate
    }
    finally { $document.Dispose() }
}

function Assert-ArtifactField($Value, [string[]] $Fields, [switch] $Sparse) {
    if ($Value -isnot [System.Collections.IDictionary]) { throw 'Artifact policy field must be an object.' }
    foreach ($key in $Value.get_Keys()) {
        if ($key -cnotin $Fields) { throw 'Artifact policy contains an unknown field or class.' }
    }
    if (-not $Sparse -and $Value.get_Count() -ne $Fields.Count) { throw 'Artifact policy is missing a required field.' }
}

function Test-ArtifactInteger($Value) {
    $Value -is [long] -or $Value -is [int] -or ($Value -is [double] -and $Value -eq [Math]::Truncate($Value))
}

function Assert-ArtifactRetention($Value) {
    if (-not (Test-ArtifactInteger $Value) -or $Value -lt 1 -or $Value -gt 90) {
        throw 'Artifact retention must be an integer from 1 to 90 days.'
    }
}

function ConvertTo-SortedArtifactObject($Value) {
    if ($Value -isnot [System.Collections.IDictionary]) { return $Value }
    [string[]] $keys = @($Value.Keys)
    [Array]::Sort($keys, [StringComparer]::Ordinal)
    $result = [ordered]@{}
    foreach ($key in $keys) { $result[$key] = ConvertTo-SortedArtifactObject $Value[$key] }
    $result
}

function Get-ArtifactPolicyDigest($Document) {
    $compact = ConvertTo-Json -InputObject (ConvertTo-SortedArtifactObject $Document) -Depth 20 -Compress
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($compact))).ToLowerInvariant()
}

function Read-ArtifactPolicy {
    [CmdletBinding()]
    param([string] $PolicyJson, [string] $OverrideJson, [string] $Repository, [string] $RepositoryId)

    $policy = ConvertFrom-ArtifactJson $PolicyJson
    Assert-ArtifactField $policy @('SchemaVersion', 'Repository', 'Classes')
    Assert-ArtifactRetention $policy.SchemaVersion
    if ($policy.SchemaVersion -ne 1) { throw 'Unsupported artifact policy schema.' }
    $policy.SchemaVersion = 1
    Assert-ArtifactField $policy.Repository @('FullName', 'Id')
    if ($policy.Repository.FullName -isnot [string] -or $policy.Repository.FullName -cne $Repository -or
        -not (Test-ArtifactInteger $policy.Repository.Id) -or $policy.Repository.Id -le 0 -or $policy.Repository.Id -gt 9007199254740991 -or
        [string] [long] $policy.Repository.Id -cne $RepositoryId) { throw 'Artifact policy belongs to a different repository.' }
    $policy.Repository.Id = [long] $policy.Repository.Id
    Assert-ArtifactField $policy.Classes @($classModes.Keys)
    foreach ($class in $classModes.Keys) {
        $entry = $policy.Classes[$class]
        Assert-ArtifactField $entry @('Mode', 'RetentionDays', 'MinimumDays', 'MaximumDays')
        if ($entry.Mode -isnot [string] -or $entry.Mode -cne $classModes[$class]) { throw 'Artifact policy class mode is invalid.' }
        foreach ($field in 'RetentionDays', 'MinimumDays', 'MaximumDays') {
            Assert-ArtifactRetention $entry[$field]
            $entry[$field] = [int] $entry[$field]
        }
        if ($entry.MinimumDays -gt $entry.RetentionDays -or $entry.RetentionDays -gt $entry.MaximumDays) {
            throw 'Artifact policy class has inconsistent retention bounds.'
        }
    }

    $digest = Get-ArtifactPolicyDigest $policy
    $overrides = @{}
    if ($PSBoundParameters.ContainsKey('OverrideJson')) {
        $local = ConvertFrom-ArtifactJson $OverrideJson
        Assert-ArtifactField $local @('SchemaVersion', 'Classes')
        Assert-ArtifactRetention $local.SchemaVersion
        if ($local.SchemaVersion -ne 1) { throw 'Unsupported artifact override schema.' }
        Assert-ArtifactField $local.Classes @($classModes.Keys) -Sparse
        foreach ($class in $local.Classes.Keys) {
            $entry = $local.Classes[$class]
            Assert-ArtifactField $entry @('RetentionDays') -Sparse
            if (-not $entry.Count) { continue }
            Assert-ArtifactRetention $entry.RetentionDays
            $approved = $policy.Classes[$class]
            if ($entry.RetentionDays -lt $approved.MinimumDays -or $entry.RetentionDays -gt $approved.MaximumDays) {
                throw 'Repository artifact override is outside the centrally approved bounds.'
            }
            $approved.RetentionDays = [int] $entry.RetentionDays
            $overrides[$class] = [int] $entry.RetentionDays
        }
    }

    @{ Classes = $policy.Classes; Digest = $digest; EffectiveDigest = (Get-ArtifactPolicyDigest $policy); Overrides = $overrides }
}

function Get-GovernedArtifactDecision {
    [CmdletBinding()]
    param(
        [string] $Classification, [string] $Status, [string] $EventName,
        [bool] $Requested, [bool] $Managed = $true, $Policy, [int] $LegacyRetentionDays = 1
    )
    if ($Classification -cnotin @($classModes.Keys)) { throw 'Unknown artifact classification.' }
    if ($Status -cnotin @('success', 'failure', 'cancelled', 'skipped')) { throw 'Unknown artifact producer status.' }
    if ($Managed -and -not $Policy) { throw 'Managed artifact policy variable is missing.' }
    if (-not $Policy) { Assert-ArtifactRetention $LegacyRetentionDays }
    $mode = $classModes[$Classification]
    $upload = switch ($mode) {
        'Required' { $Status -eq 'success' }
        'Failure' { $Status -eq 'failure' }
        'OptIn' { $Requested -and $Status -eq 'success' -and (-not $Managed -or $EventName -ceq 'workflow_dispatch') }
        'WhenRequested' { $Requested -and $Status -in @('success', 'failure') }
        'Preserve' { $Status -in @('success', 'failure') }
    }
    $days = if ($Policy) { $Policy.Classes[$Classification].RetentionDays } else { $LegacyRetentionDays }
    @{ Upload = $upload; Required = ($mode -eq 'Required'); RetentionDays = $days }
}

Export-ModuleMember -Function Read-ArtifactPolicy, Get-GovernedArtifactDecision, ConvertFrom-ArtifactJson, Assert-ArtifactField
