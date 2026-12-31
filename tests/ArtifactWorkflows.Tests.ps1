#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
BeforeAll {
    $script:WorkflowRoot = Join-Path $PSScriptRoot '..' '.github' 'workflows'
    $script:Uploader = Get-Content -Raw (Join-Path $PSScriptRoot '..' 'actions' 'artifact-upload' 'action.yml')
}

Describe 'Required artifact transports' {
    It '<_> keeps registry, branch prerelease and release-only transfers' -ForEach @('dotnet.yml', 'npm-package.yml') {
        $workflow = Get-Content (Join-Path $WorkflowRoot $_) -Raw
        $workflow | Should -Match 'classification: .*inputs.publish &&.*IntermediateHandoff'
        $workflow | Should -Match 'inputs.publish-prereleases && steps.context.outputs.is-default-branch'
        $workflow | Should -Match '\|\| \(inputs.github-release && steps.context.outputs.is-tag'
        $workflow | Should -Match 'legacy-retention-days: .*inputs.handoff-retention-days'
        $workflow | Should -Match 'upload-builds:\s+description:[^\r\n]+\s+type: boolean\s+default: false'
        $Uploader | Should -Match 'ARTIFACT_REQUIRED: .*steps.policy.outputs.required'
        $Uploader | Should -Match 'if-no-files-found: error'
    }
    It 'keeps the Electron tag packages and attaches them before publication' {
        $workflow = Get-Content (Join-Path $WorkflowRoot 'electron-package.yml') -Raw
        $workflow | Should -Match 'classification: .*inputs.github-release && steps.context.outputs.is-tag.*IntermediateHandoff'
        $workflow | Should -Match 'legacy-retention-days: .*inputs.handoff-retention-days'
        $workflow | Should -Match 'upload-builds:\s+description:[^\r\n]+\s+type: boolean\s+default: false'
        $release = [regex]::Match($workflow, '(?ms)^  release:.*').Value
        $release | Should -Match 'draft: true'
        $release.IndexOf('actions/github-release') | Should -BeLessThan $release.IndexOf('actions/publish-release')
        $release.IndexOf('actions/release-files') | Should -BeLessThan $release.IndexOf('actions/github-release')
    }
    It 'disables Docker records by default and keeps the required tested image' {
        $workflow = Get-Content (Join-Path $WorkflowRoot 'container.yml') -Raw
        $workflow | Should -Match 'upload-build-records:\s+description:[^\r\n]+\s+type: boolean\s+default: false'
        ([regex]::Matches($workflow, 'classification: DockerBuildRecord')).Count | Should -Be 2
        ([regex]::Matches($workflow, 'DOCKER_BUILD_RECORD_UPLOAD: .*steps.record-policy.outputs.upload')).Count | Should -Be 2
        ([regex]::Matches($workflow, 'DOCKER_BUILD_RECORD_RETENTION_DAYS: .*steps.record-policy.outputs.retention-days')).Count | Should -Be 2
        $workflow | Should -Match 'classification: IntermediateHandoff'
        $workflow | Should -Match 'source-root: image-archive'
    }
    It '<_> classifies the deployment handoff and uses the native adapter' -ForEach @('docs.yml', 'pages.yml') {
        $workflow = Get-Content (Join-Path $WorkflowRoot $_) -Raw
        $workflow | Should -Match 'classification: .*inputs.deploy && steps.context.outputs.should-publish.*IntermediateHandoff'
        $workflow | Should -Match 'transport: pages'
        $Uploader | Should -Match 'uses: actions/upload-pages-artifact@[0-9a-f]{40}'
        $Uploader | Should -Match 'steps.pages.outputs.artifact_id'
    }
    It 'runs both npm publish jobs in the environment the caller names, or none' {
        $workflow = Get-Content -Raw (Join-Path $PSScriptRoot '../.github/workflows/npm-package.yml')
        $workflow | Should -Match "environment:\s+description:[\s\S]*?type: string\s+default: ''"
        [regex]::Matches($workflow, '(?m)^    environment: \$\{\{ inputs\.environment \}\}$').Count | Should -Be 2
    }

    It 'publishes the packed tarball to GitHub Packages as well only on request, without the npm token or OIDC' {
        $workflow = Get-Content (Join-Path $WorkflowRoot 'npm-package.yml') -Raw
        $job = [regex]::Match($workflow, '(?ms)^  publish-github-packages:.*?(?=^  release:)').Value
        $workflow | Should -Match 'github-packages:\s+description:[\s\S]*?type: boolean\s+default: false'
        $job | Should -Match "inputs\.publish && inputs\.github-packages && !contains\(inputs\.registry, 'npm\.pkg\.github\.com'\)"
        $job | Should -Match 'needs: build\s'
        $job | Should -Match 'name: \$\{\{ inputs\.artifact-name \}\}'
        $job | Should -Match 'registry: https://npm\.pkg\.github\.com'
        $job | Should -Match 'token: \$\{\{ secrets\.GITHUB_PACKAGES_TOKEN \|\| github\.token \}\}'
        $job | Should -Not -Match 'NPM_TOKEN|id-token'
        $workflow | Should -Match 'needs: \[build, publish, publish-github-packages\]'
        $workflow | Should -Match 'needs\.publish-github-packages\.result'
    }
    It 'keeps raw artifact upload inside the managed adapter' {
        $workflows = Get-ChildItem -LiteralPath $WorkflowRoot -Filter '*.yml' | Get-Content -Raw
        ($workflows -join [Environment]::NewLine) | Should -Not -Match 'uses: actions/upload-(pages-)?artifact@'
        ([regex]::Matches($Uploader, 'retention-days: .*steps.policy.outputs.retention-days')).Count | Should -Be 2
        $Uploader | Should -Match 'include-hidden-files: false'
    }
}
