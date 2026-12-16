#Requires -Version 7.2

Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'ArtifactPolicy.psm1')

function Assert-CleanupLabel($Value) {
    if ($Value -isnot [string] -or [string]::IsNullOrWhiteSpace($Value) -or $Value -match '[\x00-\x1f]') {
        throw 'Cleanup names must be nonempty exact strings.'
    }
}

function Get-CleanupId($Value) {
    $number = 0L
    if (($Value -isnot [string] -and $Value -isnot [long] -and $Value -isnot [int]) -or
        [string] $Value -cnotmatch '^[1-9][0-9]*$' -or -not [long]::TryParse([string] $Value, [ref] $number)) {
        throw 'Cleanup requires a positive exact numeric identity.'
    }
    $number
}

function New-CleanupNameMap {
    ,([System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal))
}

function Read-CleanupContract([string] $ContractJson) {
    $contract = ConvertFrom-ArtifactJson $ContractJson
    Assert-ArtifactField $contract @('Handoffs')
    if ($contract.Handoffs -isnot [array] -or -not $contract.Handoffs.Count) {
        throw 'Cleanup requires an explicit, nonempty handoff contract.'
    }
    $handoffs = New-CleanupNameMap
    $evidence = New-CleanupNameMap
    $jobs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($handoff in $contract.Handoffs) {
        Assert-ArtifactField $handoff @('Name', 'Producer', 'Consumers')
        Assert-CleanupLabel $handoff.Name
        Assert-CleanupLabel $handoff.Producer
        if ($handoff.Consumers -isnot [array] -or -not $handoff.Consumers.Count) {
            throw 'Every handoff must declare its complete set of consumer jobs.'
        }
        $handoffs.Add($handoff.Name, $handoff)
        $null = $jobs.Add($handoff.Producer)
        $consumerNames = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($consumer in $handoff.Consumers) {
            Assert-ArtifactField $consumer @('Job', 'Evidence')
            Assert-CleanupLabel $consumer.Job
            if ($consumer.Job -ceq $handoff.Producer -or -not $consumerNames.Add($consumer.Job) -or
                $consumer.Evidence -isnot [array] -or -not $consumer.Evidence.Count) {
                throw 'Each distinct downstream consumer must declare its own durable evidence.'
            }
            $null = $jobs.Add($consumer.Job)
            $names = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            foreach ($item in $consumer.Evidence) {
                Assert-ArtifactField $item @('Name', 'Classification')
                Assert-CleanupLabel $item.Name
                if (-not $names.Add($item.Name) -or $item.Classification -isnot [string] -or
                    $item.Classification -cnotin @('AcceptanceEvidence', 'ReleaseAcceptanceEvidence', 'DeploymentEvidence')) {
                    throw 'Cleanup consumer evidence must have a unique name and a durable classification.'
                }
                if ($evidence.ContainsKey($item.Name) -and
                    ($evidence[$item.Name].Producer -cne $consumer.Job -or $evidence[$item.Name].Classification -cne $item.Classification)) {
                    throw 'Cleanup evidence has conflicting producers or classifications.'
                }
                $evidence[$item.Name] = @{ Producer = $consumer.Job; Classification = $item.Classification }
            }
        }
    }
    foreach ($name in $handoffs.Keys) {
        if ($evidence.ContainsKey($name)) { throw 'Cleanup cannot treat durable evidence as a disposable handoff.' }
    }
    @{ Handoffs = $handoffs; Evidence = $evidence; Jobs = $jobs }
}

function Read-CleanupReceipt($Contract, [string] $ReceiptJson, [long] $Attempt, $Policy) {
    $receipts = ConvertFrom-ArtifactJson $ReceiptJson
    Assert-ArtifactField $receipts @('Artifacts', 'Downloads')
    Assert-ArtifactField $receipts.Artifacts (@($Contract.Handoffs.Keys) + @($Contract.Evidence.Keys))
    Assert-ArtifactField $receipts.Downloads @($Contract.Handoffs.Keys)
    $ids = [System.Collections.Generic.HashSet[long]]::new()
    $resolved = New-CleanupNameMap
    foreach ($name in $receipts.Artifacts.get_Keys()) {
        $receipt = $receipts.Artifacts[$name]
        Assert-ArtifactField $receipt @('Id', 'Attempt', 'Classification', 'PolicyDigest', 'EffectivePolicyDigest')
        $classification = if ($Contract.Handoffs.ContainsKey($name)) { 'IntermediateHandoff' } else { $Contract.Evidence[$name].Classification }
        $id = Get-CleanupId $receipt.Id
        if (-not $ids.Add($id) -or (Get-CleanupId $receipt.Attempt) -ne $Attempt -or
            $receipt.Classification -isnot [string] -or $receipt.Classification -cne $classification -or
            $receipt.PolicyDigest -isnot [string] -or $receipt.PolicyDigest -cne $Policy.Digest -or
            $receipt.EffectivePolicyDigest -isnot [string] -or $receipt.EffectivePolicyDigest -cne $Policy.EffectiveDigest) {
            throw 'Cleanup has a duplicate, stale, misclassified or policy-mismatched artifact receipt.'
        }
        $resolved.Add($name, $id)
    }
    foreach ($name in $Contract.Handoffs.Keys) {
        $downloads = $receipts.Downloads[$name]
        Assert-ArtifactField $downloads @($Contract.Handoffs[$name].Consumers | ForEach-Object Job)
        foreach ($job in $downloads.get_Keys()) {
            $receipt = $downloads[$job]
            Assert-ArtifactField $receipt @('Id', 'Attempt')
            if ((Get-CleanupId $receipt.Id) -ne $resolved[$name] -or (Get-CleanupId $receipt.Attempt) -ne $Attempt) {
                throw 'A cleanup consumer did not verify downloading the exact current-attempt handoff.'
            }
        }
    }
    ,$resolved
}

function Get-CleanupResponse([scriptblock] $Api, [string] $Endpoint) {
    $response = & $Api 'GET' $Endpoint
    if ($response.Status -ne 200 -or $response.Body -isnot [System.Collections.IDictionary]) {
        throw "Cleanup API could not verify $Endpoint. HTTP $($response.Status)."
    }
    $response.Body
}

function Get-CleanupInventory([scriptblock] $Api, [string] $Endpoint, [string] $Property) {
    $items = [System.Collections.Generic.Dictionary[long, object]]::new()
    $total = $null
    for ($page = 1; $page -le 100; $page++) {
        $body = Get-CleanupResponse $Api "${Endpoint}?per_page=100&page=$page"
        $count = $body.total_count
        if (($count -isnot [int] -and $count -isnot [long]) -or $count -lt 0 -or $count -gt 10000 -or
            $body[$Property] -isnot [array] -or ($null -ne $total -and $total -ne $count) -or
            $body[$Property].Count -ne [Math]::Min(100, $count - $items.Count)) {
            throw 'Cleanup inventory was incomplete or changed while paging.'
        }
        $total = $count
        foreach ($item in $body[$Property]) { $items.Add((Get-CleanupId $item.id), $item) }
        if ($items.Count -eq $total) { return ,$items }
    }
    throw 'Cleanup inventory could not be enumerated completely.'
}

function Get-CleanupTimestamp($Value) {
    if ($Value -is [DateTime] -and $Value.Kind -eq [DateTimeKind]::Utc) { return [DateTimeOffset] $Value }
    $instant = [DateTimeOffset]::MinValue
    if ($Value -isnot [string] -or $Value -cnotmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z$' -or
        -not [DateTimeOffset]::TryParse($Value, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref] $instant)) {
        throw 'Cleanup API returned an invalid UTC timestamp.'
    }
    $instant
}

function Get-CurrentCleanupAttempt([scriptblock] $Api, [string] $RepoPath, [string] $Repository, [long] $RepositoryId, [long] $RunId, [long] $Attempt, [string] $HeadSha) {
    $repo = Get-CleanupResponse $Api $RepoPath
    $runPath = "$RepoPath/actions/runs/$RunId"
    $run = Get-CleanupResponse $Api $runPath
    $currentAttempt = Get-CleanupResponse $Api "$runPath/attempts/$Attempt"
    foreach ($entry in @($run, $currentAttempt)) {
        if ($repo.full_name -cne $Repository -or (Get-CleanupId $repo.id) -ne $RepositoryId -or
            $entry.repository.full_name -cne $Repository -or (Get-CleanupId $entry.repository.id) -ne $RepositoryId -or
            (Get-CleanupId $entry.id) -ne $RunId -or (Get-CleanupId $entry.run_attempt) -ne $Attempt -or
            $entry.status -cne 'in_progress' -or $HeadSha -cnotmatch '^[0-9a-f]{40}$' -or $entry.head_sha -cne $HeadSha) {
            throw 'Cleanup API could not establish the active exact repository, run and attempt.'
        }
    }
    Get-CleanupTimestamp $currentAttempt.run_started_at
}

function Get-CleanupTreeEntry([scriptblock] $Api, [string] $RepoPath, [string] $Sha, [string] $Name) {
    if ($Sha -cnotmatch '^[0-9a-f]{40}$') { throw 'Cleanup policy tree has an invalid Git identity.' }
    $tree = Get-CleanupResponse $Api "$RepoPath/git/trees/$Sha"
    if ($tree.sha -cne $Sha -or $tree.truncated -isnot [bool] -or $tree.truncated -or $tree.tree -isnot [array]) {
        throw 'Cleanup could not verify the complete committed policy tree.'
    }
    $entries = @($tree.tree | Where-Object { $_.path -ceq $Name })
    if ($entries.Count -gt 1) { throw 'Cleanup policy path is ambiguous.' }
    if ($entries.Count -eq 1) { $entries[0] }
}

function Get-CleanupOverride([scriptblock] $Api, [string] $RepoPath, [string] $HeadSha) {
    $commit = Get-CleanupResponse $Api "$RepoPath/git/commits/$HeadSha"
    if ($commit.sha -cne $HeadSha) { throw 'Cleanup policy commit has the wrong Git identity.' }
    $directory = Get-CleanupTreeEntry $Api $RepoPath $commit.tree.sha '.github'
    if ($null -eq $directory) { return }
    if ($directory.type -cne 'tree' -or $directory.mode -cne '040000') { throw 'Cleanup requires a real committed .github directory.' }
    $file = Get-CleanupTreeEntry $Api $RepoPath $directory.sha 'artifact-policy.json'
    if ($null -eq $file) { return }
    if ($file.type -cne 'blob' -or $file.mode -cnotin @('100644', '100755') -or $file.sha -cnotmatch '^[0-9a-f]{40}$') {
        throw 'Cleanup requires a regular committed override file.'
    }
    $blob = Get-CleanupResponse $Api "$RepoPath/git/blobs/$($file.sha)"
    if ($blob.sha -cne $file.sha -or $blob.encoding -cne 'base64' -or $blob.size -lt 1 -or $blob.size -gt 49152 -or
        $blob.content -isnot [string] -or $blob.content.Length -gt 70000) { throw 'Cleanup could not verify the override blob.' }
    $bytes = [Convert]::FromBase64String($blob.content)
    if ($bytes.Length -ne $blob.size) { throw 'Cleanup override blob size did not match.' }
    ([Text.UTF8Encoding]::new($false, $true)).GetString($bytes).TrimStart([char] 0xfeff)
}

function Assert-CleanupInventory($Inventory, $Ids, $Contract, $Jobs, $Policy, $Deleted, [DateTimeOffset] $Start, [long] $RunId, [long] $RepositoryId) {
    $now = [DateTimeOffset]::UtcNow
    foreach ($name in $Ids.Keys) {
        $id = $Ids[$name]
        if ($Deleted.Contains($id)) {
            if ($Inventory.ContainsKey($id)) { throw "Verified deleted artifact $id reappeared." }
            continue
        }
        $artifact = $Inventory[$id]
        if ($null -eq $artifact -or $artifact.name -cne $name -or $artifact.expired -isnot [bool] -or $artifact.expired -or
            (Get-CleanupId $artifact.workflow_run.id) -ne $RunId -or (Get-CleanupId $artifact.workflow_run.repository_id) -ne $RepositoryId) {
            throw "Artifact $id is missing, expired or has the wrong identity."
        }
        $expires = Get-CleanupTimestamp $artifact.expires_at
        $created = Get-CleanupTimestamp $artifact.created_at
        $handoff = $Contract.Handoffs[$name]
        $producer = if ($handoff) { $handoff.Producer } else { $Contract.Evidence[$name].Producer }
        if ($expires -le $now -or $created -le $Start -or $created -lt $Jobs[$producer].Start -or $created -gt $Jobs[$producer].End -or
            @($Inventory.Values | Where-Object { $_.name -ceq $name -and (Get-CleanupTimestamp $_.created_at) -gt $Start }).Count -ne 1) {
            throw "Artifact $id is expired, stale, ambiguous or outside its producer's job."
        }
        if (-not $handoff) {
            $classification = $Contract.Evidence[$name].Classification
            # REST timestamps can round to seconds. Check the actual effective retention.
            if ($expires -lt $created.AddDays($Policy.Classes[$classification].RetentionDays).AddSeconds(-1)) {
                throw "Evidence artifact $id has less than its governed retention."
            }
        }
    }
}

function Invoke-ArtifactCleanup {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string] $Repository, [Parameter(Mandatory)][string] $RepositoryId,
        [Parameter(Mandatory)][string] $RunId, [Parameter(Mandatory)][string] $Attempt,
        [Parameter(Mandatory)][string] $HeadSha,
        [Parameter(Mandatory)][string] $PolicyJson, [Parameter(Mandatory)][string] $ContractJson,
        [Parameter(Mandatory)][string] $ReceiptJson, [Parameter(Mandatory)][scriptblock] $Api,
        [Parameter(Mandatory)][scriptblock] $Audit
    )

    if ($Repository -cnotmatch '^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+$' -or $Repository.Split('/')[1] -in '.', '..') {
        throw 'Cleanup requires an exact GitHub repository full name.'
    }
    $repoId = Get-CleanupId $RepositoryId
    $runNumber = Get-CleanupId $RunId
    $attemptNumber = Get-CleanupId $Attempt
    $repoPath = "repos/$Repository"
    $runPath = "$repoPath/actions/runs/$runNumber"
    $start = Get-CurrentCleanupAttempt $Api $repoPath $Repository $repoId $runNumber $attemptNumber $HeadSha
    $arguments = @{ PolicyJson = $PolicyJson; Repository = $Repository; RepositoryId = $RepositoryId }
    $override = Get-CleanupOverride $Api $repoPath $HeadSha
    if ($null -ne $override) { $arguments.OverrideJson = $override }
    $policy = Read-ArtifactPolicy @arguments
    $contract = Read-CleanupContract $ContractJson
    $ids = Read-CleanupReceipt $contract $ReceiptJson $attemptNumber $policy
    $jobInventory = Get-CleanupInventory $Api "$runPath/attempts/$attemptNumber/jobs" 'jobs'
    $jobs = New-CleanupNameMap
    foreach ($job in $jobInventory.Values) {
        if (-not $contract.Jobs.Contains($job.name)) { continue }
        if ($job.status -cne 'completed' -or $job.conclusion -cne 'success' -or
            (Get-CleanupId $job.run_id) -ne $runNumber -or (Get-CleanupId $job.run_attempt) -ne $attemptNumber) {
            throw 'A cleanup producer or consumer did not succeed in this attempt.'
        }
        $jobs.Add($job.name, @{ Start = Get-CleanupTimestamp $job.started_at; End = Get-CleanupTimestamp $job.completed_at })
    }
    if ($jobs.Count -ne $contract.Jobs.Count) { throw 'A declared producer or consumer job was missing from this attempt.' }

    foreach ($handoff in $contract.Handoffs.Values) {
        foreach ($consumer in $handoff.Consumers) {
            if ($jobs[$consumer.Job].Start -lt $jobs[$handoff.Producer].End) {
                throw 'A declared consumer started before its handoff producer completed.'
            }
        }
    }

    # Keep the entire allowlist local to this invocation and stop at the first uncertain result.
    $deletedIds = [System.Collections.Generic.HashSet[long]]::new()
    $pending = [System.Collections.Generic.List[long]]::new()
    foreach ($name in $contract.Handoffs.Keys) { $pending.Add($ids[$name]) }
    for ($index = 0; $index -lt $pending.Count; $index++) {
        $id = $pending[$index]
        $state = 'not attempted'
        try {
            if ((Get-CurrentCleanupAttempt $Api $repoPath $Repository $repoId $runNumber $attemptNumber $HeadSha) -ne $start) {
                throw 'Cleanup attempt changed after preflight.'
            }
            $inventory = Get-CleanupInventory $Api "$runPath/artifacts" 'artifacts'
            Assert-CleanupInventory $inventory $ids $contract $jobs $policy $deletedIds $start $runNumber $repoId
            if (-not $PSCmdlet.ShouldProcess("$Repository run $runNumber attempt $attemptNumber artifact $id", 'Delete verified handoff')) { continue }
            $endpoint = "$repoPath/actions/artifacts/$id"
            $state = 'deletion unverified'
            $delete = & $Api 'DELETE' $endpoint
            if ($delete.Status -ne 204) { throw "Cleanup delete returned HTTP $($delete.Status) for artifact $id." }
            $readback = & $Api 'GET' $endpoint
            $remaining = Get-CleanupInventory $Api "$runPath/artifacts" 'artifacts'
            if ($readback.Status -ne 404 -or $remaining.ContainsKey($id)) { throw "Cleanup could not verify absence of artifact $id." }
            $null = $deletedIds.Add($id)
            $state = 'deleted and verified'
            Assert-CleanupInventory $remaining $ids $contract $jobs $policy $deletedIds $start $runNumber $repoId
        }
        catch {
            & $Audit $id $state
            for ($later = $index + 1; $later -lt $pending.Count; $later++) { & $Audit $pending[$later] 'not attempted' }
            throw
        }
        & $Audit $id $state
    }
}

Export-ModuleMember -Function Invoke-ArtifactCleanup
