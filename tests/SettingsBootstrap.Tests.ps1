#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
# Tests for actions/settings-bootstrap against a fake Portainer (a raw TCP server, as in the
# portainer-deploy tests), a stand-in gh (a PowerShell script named by GHAT_GH) that records its
# arguments and standard input, and a real git repository with a bare remote.

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $script:Script = Join-Path $PSScriptRoot '..' 'actions' 'settings-bootstrap' 'settings-bootstrap.ps1'
    $script:ApiKey = 'ptr_test-only-api-key-sentinel'
    $script:Token = 'ghs_test-only-app-token-sentinel'
    $script:StackEnv = @(
        [ordered]@{ name = 'SITE_URL'; value = 'https://app.example.test' }
        [ordered]@{ name = 'DB_PASSWORD'; value = 'db-password-sentinel' }
        [ordered]@{ name = 'MAIL_SMTP_PASSWORD'; value = 'smtp-password-sentinel' }
        [ordered]@{ name = 'OIDC_CLIENT_ID'; value = 'client-id' }
        [ordered]@{ name = 'NEW_UNLISTED'; value = 'unlisted-sentinel' }
        [ordered]@{ name = 'APP_IMAGE'; value = 'ghcr.io/owner/app@sha256:0' }
    )

    function Start-FakePortainer([string] $Name = 'app') {
        $stack = ConvertTo-Json @{ Id = 7; Name = $Name; Env = $StackEnv } -Depth 5
        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $listener.Start()
        $calls = [System.Collections.Concurrent.ConcurrentQueue[object]]::new()
        $job = Start-ThreadJob -ScriptBlock {
            $listener = $using:listener
            $calls = $using:calls
            $stack = $using:stack
            while ($true) {
                try { $client = $listener.AcceptTcpClient() } catch { break }
                try {
                    $stream = $client.GetStream()
                    $reader = [System.IO.StreamReader]::new($stream, [System.Text.Encoding]::ASCII, $false, 1024, $true)
                    $method, $path = ("$($reader.ReadLine())" -split ' ')[0, 1]
                    $headers = @{}
                    while ($line = $reader.ReadLine()) {
                        $key, $value = $line -split ':\s*', 2
                        $headers[$key.ToLowerInvariant()] = $value
                    }
                    $calls.Enqueue([pscustomobject]@{ Method = $method; Path = $path; Headers = $headers })
                    $code, $text = if ("$method $path" -eq 'GET /api/stacks/7') { 200, $stack } else { 404, '{"message":"db-password-sentinel"}' }
                    $payload = [System.Text.Encoding]::UTF8.GetBytes($text)
                    $head = "HTTP/1.1 $code Status`r`nContent-Type: application/json`r`nContent-Length: $($payload.Length)`r`nConnection: close`r`n`r`n"
                    $headBytes = [System.Text.Encoding]::ASCII.GetBytes($head)
                    $stream.Write($headBytes, 0, $headBytes.Length)
                    $stream.Write($payload, 0, $payload.Length)
                    $stream.Flush()
                }
                catch { Write-Verbose "Request failed: $_" }
                finally { $client.Dispose() }
            }
        }
        [pscustomobject]@{ Url = "http://127.0.0.1:$($listener.LocalEndpoint.Port)"; Calls = $calls; Listener = $listener; Job = $job }
    }

    function New-Workspace {
        $root = Join-Path ([System.IO.Path]::GetTempPath()) "ghat-bootstrap-$([guid]::NewGuid().ToString('N'))"
        $remote = Join-Path $root 'remote.git'
        $work = Join-Path $root 'work'
        git init --quiet --bare $remote
        git init --quiet -b main $work
        git -C $work config user.email 'test@example.test'
        git -C $work config user.name 'Test'
        git -C $work config commit.gpgsign false
        git -C $work commit --quiet --allow-empty -m 'initial'
        git -C $work remote add origin $remote
        git -C $work push --quiet origin main 2>$null
        $fake = Join-Path $root 'fake-gh.ps1'
        Set-Content -LiteralPath $fake -Value @'
$stdin = @($input) -join "`n"
Add-Content -LiteralPath (Join-Path $env:GHAT_FAKE_DIR 'gh.log') -Value (($args -join ' ') + ' <<< ' + $stdin)
if ($args -contains '--jq') {
    if ("$args" -match 'environments/infrastructure --jq' -and $env:GHAT_FAKE_NO_ENV) { exit 1 }
    if ("$args" -match 'deployment-branch-policies') { Write-Output 'release' }
    else { Write-Output 'infrastructure' }
}
exit 0
'@
        [pscustomobject]@{ Root = $root; Work = $work; Remote = $remote; Gh = $fake }
    }

    function Invoke-Bootstrap($Fake, $Workspace, [hashtable] $Overrides = @{}) {
        $environment = @{
            GITHUB_WORKSPACE = $Workspace.Work; GITHUB_REPOSITORY = 'owner/app'; GITHUB_SERVER_URL = 'https://github.com'
            GHAT_GH = $Workspace.Gh; GHAT_FAKE_DIR = $Workspace.Root
            INPUT_PORTAINER_URL = $Fake.Url; INPUT_STACK_ID = '7'; INPUT_STACK_NAME = 'app'; INPUT_API_KEY = $ApiKey
            INPUT_PLAIN_NAMES = "SITE_URL`nOIDC_CLIENT_ID`nMAIL_SMTP_PASSWORD"; INPUT_SKIP_NAMES = 'APP_IMAGE'
            INPUT_REQUIRED_SECRETS = 'DB_PASSWORD'; INPUT_TOKEN = $Token
        }
        foreach ($name in $Overrides.Keys) { $environment[$name] = $Overrides[$name] }
        Invoke-ActionScript $Script -Environment $environment -WorkingDirectory $Workspace.Work
    }

    function Get-GhLog($Workspace) {
        $log = Join-Path $Workspace.Root 'gh.log'
        if (Test-Path -LiteralPath $log) { @(Get-Content -LiteralPath $log) } else { @() }
    }

    function Get-Unmasked([string] $Log) { $Log -replace '::add-mask::.*', '' }
}

Describe 'settings-bootstrap' {
    BeforeEach {
        $script:Fake = Start-FakePortainer
        $script:Workspace = New-Workspace
    }
    AfterEach {
        $Fake.Listener.Stop()
        $Fake.Job | Wait-Job -Timeout 5 | Out-Null
        $Fake.Job | Remove-Job -Force
        Remove-Item -LiteralPath $Workspace.Root -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'lists the split without writing anything' {
        $result = Invoke-Bootstrap $Fake $Workspace

        $result.ExitCode | Should -Be 0 -Because $result.Log
        $result.Outputs['plain-count'] | Should -Be '2'
        $result.Outputs['secret-count'] | Should -Be '3'
        $result.Summary | Should -Match 'Public.*\(2\): OIDC_CLIENT_ID, SITE_URL'
        $result.Summary | Should -Match 'Secret.*\(3\): DB_PASSWORD, MAIL_SMTP_PASSWORD, NEW_UNLISTED'
        $result.Summary | Should -Match 'nothing written'
        Get-GhLog $Workspace | Should -BeNullOrEmpty
        Test-Path (Join-Path $Workspace.Work 'deploy' 'production.tfvars.json') | Should -BeFalse
    }

    It 'never prints a value, and sends the API key and Access headers' {
        $result = Invoke-Bootstrap $Fake $Workspace @{ INPUT_ACCESS_CLIENT_ID = 'access-id'; INPUT_ACCESS_CLIENT_SECRET = 'access-secret-sentinel' }

        $result.ExitCode | Should -Be 0 -Because $result.Log
        $visible = Get-Unmasked $result.Log
        foreach ($sentinel in 'db-password-sentinel', 'smtp-password-sentinel', 'unlisted-sentinel', $ApiKey, 'access-secret-sentinel') {
            $visible | Should -Not -Match ([regex]::Escape($sentinel))
            $result.Summary | Should -Not -Match ([regex]::Escape($sentinel))
        }
        $result.Log | Should -Match '::add-mask::db-password-sentinel'
        $call = @($Fake.Calls.ToArray())[0]
        $call.Headers['x-api-key'] | Should -BeExactly $ApiKey
        $call.Headers['cf-access-client-secret'] | Should -BeExactly 'access-secret-sentinel'
    }

    It 'writes the secret, the file and the branch, and creates or changes no environment' {
        $result = Invoke-Bootstrap $Fake $Workspace @{ INPUT_WRITE = 'true'; INPUT_PUSH_BRANCH = 'settings-bootstrap' }

        $result.ExitCode | Should -Be 0 -Because $result.Log
        $settings = Get-Content -LiteralPath (Join-Path $Workspace.Work 'deploy' 'production.tfvars.json') -Raw | ConvertFrom-Json -AsHashtable
        @($settings.env.Keys | Sort-Object) | Should -Be @('OIDC_CLIENT_ID', 'SITE_URL')

        $log = Get-GhLog $Workspace
        @($log | Where-Object { $_ -match '^api -X (PUT|POST|PATCH|DELETE) ' }) | Should -BeNullOrEmpty
        $secret = @($log | Where-Object { $_ -match '^secret set STACK_SECRETS --env infrastructure --repo owner/app' })
        $secret.Count | Should -Be 1
        $stored = ($secret[0] -split ' <<< ', 2)[1] | ConvertFrom-Json -AsHashtable
        @($stored.Keys | Sort-Object) | Should -Be @('DB_PASSWORD', 'MAIL_SMTP_PASSWORD', 'NEW_UNLISTED')
        $stored['DB_PASSWORD'] | Should -BeExactly 'db-password-sentinel'

        git -C $Workspace.Remote show settings-bootstrap:deploy/production.tfvars.json | Should -Not -BeNullOrEmpty
        $result.Outputs['compare-url'] | Should -Be 'https://github.com/owner/app/compare/main...settings-bootstrap?expand=1'
    }

    It 'warns about, and ignores, the deprecated approval inputs' {
        $result = Invoke-Bootstrap $Fake $Workspace @{ INPUT_WRITE = 'true'; INPUT_APPROVAL_ENVIRONMENT = 'infrastructure-approval'; INPUT_REVIEWER_ID = '403682' }

        $result.ExitCode | Should -Be 0 -Because $result.Log
        $result.Log | Should -Match '::warning::The approval-environment input is deprecated'
        $result.Log | Should -Match '::warning::The reviewer-id input is deprecated'
        @(Get-GhLog $Workspace | Where-Object { $_ -match '^api -X (PUT|POST|PATCH|DELETE) ' }) | Should -BeNullOrEmpty
    }

    It 'refuses a stack with another name' {
        $result = Invoke-Bootstrap $Fake $Workspace @{ INPUT_STACK_NAME = 'other' }

        $result.ExitCode | Should -Not -Be 0
        $result.Log | Should -Match "Stack 7 is 'app', not 'other'"
    }

    It 'fails when a required secret is missing' {
        $result = Invoke-Bootstrap $Fake $Workspace @{ INPUT_REQUIRED_SECRETS = "DB_PASSWORD`nOIDC_CLIENT_SECRET" }

        $result.ExitCode | Should -Not -Be 0
        $result.Log | Should -Match 'no OIDC_CLIENT_SECRET'
    }

    It 'reports only the status when the stack cannot be read' {
        $result = Invoke-Bootstrap $Fake $Workspace @{ INPUT_STACK_ID = '8' }

        $result.ExitCode | Should -Not -Be 0
        $result.Log | Should -Match 'Reading stack 8 failed \(404\)'
        $result.Log | Should -Not -Match 'db-password-sentinel'
    }

    It 'refuses plain HTTP to a remote host and a settings file outside the workspace' {
        (Invoke-Bootstrap $Fake $Workspace @{ INPUT_PORTAINER_URL = 'http://portainer.example.test' }).Log | Should -Match 'must be an https://'
        (Invoke-Bootstrap $Fake $Workspace @{ INPUT_SETTINGS_FILE = '../outside.json' }).Log | Should -Match 'must be inside the workspace'
    }

    It 'fails before writing when the credentials environment does not exist' {
        $result = Invoke-Bootstrap $Fake $Workspace @{ INPUT_WRITE = 'true'; GHAT_FAKE_NO_ENV = '1' }

        $result.ExitCode | Should -Not -Be 0
        $result.Log | Should -Match 'infrastructure environment does not exist'
        @(Get-GhLog $Workspace | Where-Object { $_ -match 'secret set|-X PUT' }) | Should -BeNullOrEmpty
    }
}
