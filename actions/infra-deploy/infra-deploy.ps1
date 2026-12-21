#Requires -Version 7.2
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..' '_lib' 'Functions.psm1') -Force

$token = Get-ActionInput 'token'
# Masked before anything else can print it.
if ($token) { Write-Host "::add-mask::$token" }

$app = Get-ActionInput 'app'
$digest = Get-ActionInput 'digest'
$imagesText = Get-ActionInput 'images'
$revision = (Get-ActionInput 'revision' $env:GITHUB_SHA).ToLowerInvariant()
$repository = Get-ActionInput 'infra-repository' 'The-Running-Dev/SubZeroDev.Infra'
$workflow = Get-ActionInput 'workflow' 'deploy.yml'
$ref = Get-ActionInput 'ref' 'main'
$apiUrl = (Get-ActionInput 'api-url' 'https://api.github.com').TrimEnd('/')

function Get-Number([string] $Name, [string] $Default, [int] $Minimum) {
    $text = Get-ActionInput $Name $Default
    if ($text -notmatch '^\d+$' -or [int] $text -lt $Minimum) { throw "The $Name '$text' must be a whole number of at least $Minimum." }
    return [int] $text
}
$requestTimeout = Get-Number 'timeout' '30' 1
$findTimeout = Get-Number 'find-timeout' '120' 1
$startTimeout = Get-Number 'start-timeout' '1800' 1
$runTimeout = Get-Number 'run-timeout' '900' 1
$healthUrl = Get-ActionInput 'health-url'
$interval = Get-Number 'poll-interval' '5' 1

if (-not $token) { throw 'The token is not set: pass the Infra dispatch token from a secret.' }
if ($app -cnotmatch '^[a-z0-9][a-z0-9-]*$') { throw "The app '$app' must be lowercase letters, digits and hyphens." }
# One digest for an app with one image, or `images` (`repository@sha256:digest`, one per line)
# for an app whose stack runs several. The Infra workflow maps each repository to its variable.
$images = [System.Collections.Generic.List[string]]::new()
if ($imagesText) {
    if ($digest) { throw 'Set digest or images, not both.' }
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($line in $imagesText -split '\r?\n') {
        $entry = $line.Trim()
        if (-not $entry) { continue }
        if ($entry -cnotmatch '^([a-z0-9][a-z0-9._/-]*(:\d+)?(/[a-z0-9._-]+)*)@sha256:[a-f0-9]{64}$') { throw "The images line '$entry' must be repository@sha256:digest, with a lowercase repository and no tag; tags are not deployed." }
        if (-not $seen.Add($Matches[1])) { throw "The image '$($Matches[1])' is listed twice." }
        $images.Add($entry)
    }
    if ($images.Count -eq 0) { throw 'The images input has no entries.' }
}
elseif ($digest -cnotmatch '^sha256:[a-f0-9]{64}$') { throw 'The digest must be a sha256 digest (sha256: and 64 hex characters); tags are not deployed.' }
if ($revision -notmatch '^[0-9a-f]{40}([0-9a-f]{24})?$') { throw "The revision '$revision' must be a full commit SHA." }
if ($repository -notmatch '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$') { throw "The infra-repository '$repository' must be owner/name." }
if ($workflow -notmatch '^[A-Za-z0-9._-]+\.ya?ml$') { throw "The workflow '$workflow' must be a workflow file name." }
if ($healthUrl -and $healthUrl -notmatch '^https://[^/\s]+\S*$' -and $healthUrl -notmatch '^http://(127\.0\.0\.1|localhost)(:\d+)?(/\S*)?$') { throw "The health-url '$healthUrl' must be an https URL." }
if ($ref -notmatch '^[A-Za-z0-9._/-]+$') { throw "The ref '$ref' is not a branch name." }
# The token travels in a header: plain HTTP is accepted only for a loopback test server.
if ($apiUrl -notmatch '^https://[^/\s]+$' -and $apiUrl -notmatch '^http://(127\.0\.0\.1|localhost)(:\d+)?$') { throw "The api-url '$apiUrl' must be https://host with no path." }

$correlation = [guid]::NewGuid().ToString('N')
$title = "deploy $app $correlation"
Set-ActionOutput 'correlation' $correlation

$handler = [System.Net.Http.SocketsHttpHandler]::new()
$handler.AllowAutoRedirect = $false
$client = [System.Net.Http.HttpClient]::new($handler)
$client.Timeout = [System.Threading.Timeout]::InfiniteTimeSpan

# A status listed in -Tolerate is returned to the caller instead of thrown.
function Invoke-GitHub([string] $Method, [string] $Path, [string] $Body, [string] $What, [int[]] $Tolerate = @()) {
    $request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::new($Method), "$apiUrl$Path")
    [void] $request.Headers.TryAddWithoutValidation('Authorization', "Bearer $token")
    [void] $request.Headers.TryAddWithoutValidation('Accept', 'application/vnd.github+json')
    [void] $request.Headers.TryAddWithoutValidation('X-GitHub-Api-Version', '2022-11-28')
    [void] $request.Headers.TryAddWithoutValidation('User-Agent', 'infra-deploy-action')
    if ($Body) { $request.Content = [System.Net.Http.StringContent]::new($Body, [System.Text.Encoding]::UTF8, 'application/json') }
    $cancel = [System.Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds($requestTimeout))
    try { $response = $client.SendAsync($request, $cancel.Token).GetAwaiter().GetResult() }
    catch {
        if ($cancel.IsCancellationRequested) { throw "GitHub did not answer within $requestTimeout s while $What." }
        throw "GitHub is unreachable while $What ($($_.Exception.GetBaseException().GetType().Name))."
    }
    finally { $request.Dispose(); $cancel.Dispose() }
    $code = [int] $response.StatusCode
    $text = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
    $response.Dispose()
    if (($code -lt 200 -or $code -ge 300) -and $code -notin $Tolerate) {
        $hint = switch ($code) {
            401 { ' The token is not accepted.' }
            403 { ' The token may lack Actions write on the Infra repository.' }
            404 { ' The workflow, branch or repository was not found, or the token cannot see it.' }
            422 { ' The workflow rejected the inputs or the branch.' }
            default { '' }
        }
        throw "GitHub answered HTTP $code while $What.$hint"
    }
    return [pscustomobject]@{ Code = $code; Text = $text }
}

$deploying = if ($images.Count) { $images -join ', ' } else { $digest }
Write-Host "Dispatching $workflow in $repository for $app ($deploying, revision $($revision.Substring(0, 12)))."
# The workflow input carries the images on one line, separated by spaces.
$inputs = if ($images.Count) { [ordered]@{ app = $app; images = $images -join ' '; revision = $revision; correlation = $correlation } }
else { [ordered]@{ app = $app; digest = $digest; revision = $revision; correlation = $correlation } }
$payload = ConvertTo-Json @{
    ref                = $ref
    inputs             = $inputs
    return_run_details = $true
} -Depth 4 -Compress
$dispatch = Invoke-GitHub POST "/repos/$repository/actions/workflows/$workflow/dispatches" $payload 'dispatching the deploy'

# A plan that returns the run id needs no search; otherwise the run is found by its title.
$runId = $null
if ($dispatch.Text) {
    try {
        $answer = $dispatch.Text | ConvertFrom-Json -ErrorAction Stop
        if ($answer.workflow_run_id) { $runId = [string] $answer.workflow_run_id }
    }
    catch { Write-Verbose 'The dispatch answer was not JSON.' }
}

$watch = [System.Diagnostics.Stopwatch]::StartNew()
while (-not $runId) {
    $list = Invoke-GitHub GET "/repos/$repository/actions/workflows/$workflow/runs?event=workflow_dispatch&branch=$([uri]::EscapeDataString($ref))&per_page=30" '' 'looking for the deploy run'
    $match = @(($list.Text | ConvertFrom-Json).workflow_runs | Where-Object { $_.display_title -ceq $title }) | Select-Object -First 1
    if ($match) { $runId = [string] $match.id; break }
    if ($watch.Elapsed.TotalSeconds -ge $findTimeout) { throw "No run titled '$title' appeared within $findTimeout s; check the Infra repository's Actions tab, then run again." }
    Start-Sleep -Seconds $interval
}
if ($runId -notmatch '^\d+$') { throw 'GitHub returned a run id that is not a number.' }

$runUrl = "https://github.com/$repository/actions/runs/$runId"
Set-ActionOutput 'run-url' $runUrl
Write-Host "Infra run: $runUrl"

# What the app's health endpoint reports as its revision, or $null when it cannot be read. It only
# informs the message when the run did not finish; it never turns a failed run green.
function Get-HealthRevision {
    if (-not $healthUrl) { return $null }
    try {
        $answer = Invoke-WebRequest -Uri $healthUrl -SkipHttpErrorCheck -TimeoutSec $requestTimeout -ErrorAction Stop
        if ([int] $answer.StatusCode -ne 200) { return $null }
        $reported = ("$($answer.Content)" | ConvertFrom-Json -ErrorAction Stop).revision
        if ($reported) { return "$reported".ToLowerInvariant() }
    }
    catch { Write-Verbose "The health endpoint could not be read: $_" }
    return $null
}

# A run that has been dispatched but has no job running yet: waiting for a runner (queued), for
# the environment (waiting) or for the concurrency group (pending). None of that is the deploy.
$notStarted = 'queued', 'waiting', 'pending', 'requested'

function Get-Seconds($Watch) { [int] $Watch.Elapsed.TotalSeconds }

# Waits for the run in two phases with their own budgets: to start (start-timeout), then to
# finish (run-timeout, counted from the moment it started). A 404 on a run id the dispatch has
# just returned is waited out for up to find-timeout and is fatal only after that.
$notFound = [System.Diagnostics.Stopwatch]::StartNew()
$phaseWatch = [System.Diagnostics.Stopwatch]::new()
$phase = 'start'
$phaseWatch.Start()
$lastNote = -60
$run = $null
$failure = $null
while ($true) {
    $read = Invoke-GitHub GET "/repos/$repository/actions/runs/$runId" '' 'reading the deploy run' -Tolerate 404
    if ($read.Code -eq 404) {
        if ($notFound.Elapsed.TotalSeconds -ge $findTimeout) { throw "GitHub answered HTTP 404 for $findTimeout s while reading the deploy run $runUrl. The run was not found, or the token cannot see it." }
        Start-Sleep -Seconds $interval
        continue
    }
    $notFound.Restart()
    $run = $read.Text | ConvertFrom-Json
    if ($run.status -eq 'completed') { break }

    if ($phase -eq 'start' -and $run.status -notin $notStarted) {
        Write-Host "The Infra run started after $(Get-Seconds $phaseWatch) s in the queue."
        $phase = 'run'
        $phaseWatch.Restart()
        $lastNote = -60
    }
    $spent = Get-Seconds $phaseWatch
    if ($spent -ge $lastNote + 60) {
        Write-Host ($phase -eq 'start' ? "Waiting to start for $spent s (run status '$($run.status)')." : "Deploying for $spent s (run status '$($run.status)').")
        $lastNote = $spent
    }
    $budget = $phase -eq 'start' ? $startTimeout : $runTimeout
    if ($spent -ge $budget) { $failure = $phase; break }
    Start-Sleep -Seconds $interval
}

if ($failure) {
    # The wait is over, but the run may have finished while the last answer was in flight, and the
    # deploy may be live: look once more before saying anything, and say what each source reports.
    $read = Invoke-GitHub GET "/repos/$repository/actions/runs/$runId" '' 'reading the deploy run after the timeout' -Tolerate 404
    if ($read.Code -eq 200) { $run = $read.Text | ConvertFrom-Json }
    if ($run.status -ne 'completed') {
        $observed = Get-HealthRevision
        $live = if (-not $healthUrl) { '' } elseif ($observed -ceq $revision) { " $healthUrl reports revision $($revision.Substring(0, 12)), so the deploy may already be live." } elseif ($observed) { " $healthUrl still reports $($observed.Substring(0, [math]::Min(12, $observed.Length)))." } else { " $healthUrl could not be read." }
        $where = if ($failure -eq 'start') { "The Infra run had not started after $startTimeout s waiting (status '$($run.status)'): it is queued for a runner, an environment approval or the app's concurrency group, and nothing was deployed by it yet." }
        else { "The Infra run started but did not finish within $runTimeout s of deploying (status '$($run.status)')." }
        $client.Dispose()
        throw "$where$live It may still finish, so check $runUrl before running again."
    }
    Write-Host "The Infra run finished just after the $failure wait ended."
}
$client.Dispose()
if ($run.conclusion -ne 'success') { throw "The Infra deploy run ended '$($run.conclusion)': $runUrl" }

Write-Host "Infra deploy succeeded: $runUrl"
Add-ActionSummary "Deployed ``$app`` (``$deploying``) through the Infra deploy workflow: [run]($runUrl)."
