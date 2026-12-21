#Requires -Version 7.2

Set-StrictMode -Version Latest

$unsafeComponent = '[\x00-\x1f:<>|"\[\]{}?]|[. ]$|^(con|prn|aux|nul|com[1-9\u00b9\u00b2\u00b3]|lpt[1-9\u00b9\u00b2\u00b3])([.]|$)'

function Test-ArtifactLink($Item) {
    $Item.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint) -or $null -ne $Item.LinkType
}

function Test-ArtifactExcluded($Item) {
    $name = $Item.Name
    $name.StartsWith('.') -or $Item.Attributes.HasFlag([IO.FileAttributes]::Hidden) -or
        $name -in @('node_modules', 'obj', 'TestResults-cache', '__pycache__', 'tmp', 'temp', 'secrets', 'credentials', 'bower_components') -or
        $name -match '(^|[._-])(secret[s]?|credential[s]?|private[._-]?key[s]?|api[._-]?key[s]?|password[s]?|env|token[s]?)([._-]|$)' -or
        $name -match '^(appsettings([._-].+)?\.json|web\.config|nuget\.config|application(-.+)?\.(properties|ya?ml))$' -or
        $name -match '\.(pem|key|pfx|p12|jks|keystore|snk|kdbx|dmp|dump|tmp|swp|bak|user|suo)$' -or
        $name -match '^id_(rsa|ed25519|ecdsa|dsa)(\.|$)'
}

function Test-ArtifactExtension([string] $Name, [string] $Classification, [string] $Transport) {
    $siteAsset = $Name -match '\.(html?|js|mjs|cjs|css|map|json|xml|txt|webmanifest|svg|ico|png|jpe?g|gif|webp|avif|woff2?|ttf|otf|eot|pdf|mp4|webm|mp3|ogg|wav|wasm|rss|atom|vtt)$'
    if ($Transport -eq 'pages') { return $siteAsset }
    switch ($Classification) {
        'Diagnostics' { return $Name -match '\.(log|trx|json|xml|txt|info|html?)$' }
        'TestResults' { return $Name -match '\.(trx|json|xml|txt|info|csv|html?)$' }
        { $_ -in 'AcceptanceEvidence', 'ReleaseAcceptanceEvidence' } { return $Name -match '\.(log|trx|json|xml|txt|csv|md|html?|png|jpe?g|sha256|zip)$' }
        'DeploymentEvidence' { return $Name -match '\.(json|sha256|txt|xml)$' }
        'SignedReleaseStaging' { return $Name -match '\.(zip|tar|gz|tgz|7z|msi|msix|exe|dll|pdb|cat|sig|asc|sha256|sha512|json|yml|yaml|txt|blockmap|dmg|appimage|deb|rpm|nupkg|snupkg)$' }
        { $_ -in 'IntermediateHandoff', 'OptionalBuild' } {
            return $siteAsset -or $Name -match '\.(zip|tar|gz|tgz|7z|msi|msix|appx|pkg|exe|dll|pdb|cat|dmg|appimage|deb|rpm|nupkg|snupkg|md|sha256|sha512|sig|yml|yaml|blockmap|node|so|dylib|log|trx|info|tfplan)$'
        }
        default { return $false }
    }
}

function Get-ArtifactLiteralItem([string] $Root, [string[]] $Parts) {
    $path = $Root
    foreach ($part in $Parts) {
        $path = Join-Path $path $part
        try { $item = Get-Item -LiteralPath $path -Force -ErrorAction Stop }
        catch [System.Management.Automation.ItemNotFoundException] { return }
        if ((Test-ArtifactLink $item) -or (Test-ArtifactExcluded $item)) { throw 'Requested artifact path is a link or an excluded path.' }
    }
    $item
}

function Get-ArtifactOverrideFile([string] $Workspace) {
    $path = $Workspace
    foreach ($name in '.github', 'artifact-policy.json') {
        $path = Join-Path $path $name
        try { $item = Get-Item -LiteralPath $path -Force -ErrorAction Stop }
        catch [System.Management.Automation.ItemNotFoundException] { return }
        if (Test-ArtifactLink $item) { throw 'Artifact policy override cannot be a link.' }
    }
    if ($item.PSIsContainer -or $item.Length -gt 49152) { throw 'Artifact policy override must be a regular JSON file below 48 KiB.' }
    $item.FullName
}

function Get-ArtifactTreeFile([IO.DirectoryInfo] $Directory, [string] $Classification, [string] $Transport, [bool] $Required) {
    foreach ($item in Get-ChildItem -LiteralPath $Directory.FullName -Force) {
        if (Test-ArtifactLink $item) { throw 'Artifact tree contains a link.' }
        if ($item.Name -match $unsafeComponent -or $item.Name -match '[*\\]') { throw 'Artifact tree contains a platform-unsafe name.' }
        if (Test-ArtifactExcluded $item) {
            if ($Classification -eq 'SignedReleaseStaging') { throw 'Signed staging contains an excluded path.' }
            continue
        }
        if ($item.PSIsContainer) { Get-ArtifactTreeFile $item $Classification $Transport $Required }
        elseif (Test-ArtifactExtension $item.Name $Classification $Transport) { $item }
        elseif ($Required) { throw 'A required artifact directory contains a file outside its allowlist. Select the intended files explicitly.' }
    }
}

function New-ArtifactStaging {
    [CmdletBinding()]
    param([string] $Root, [string] $Temp, [string] $Paths, [string] $Classification, [string] $Transport,
        [switch] $Required, [string] $RequiredPackageExtension)

    if (-not [IO.Path]::IsPathFullyQualified($Root) -or -not [IO.Path]::IsPathFullyQualified($Temp)) { throw 'Artifact staging requires absolute trusted roots.' }
    $rootItem = Get-Item -LiteralPath $Root -Force
    if (-not $rootItem.PSIsContainer -or (Test-ArtifactLink $rootItem)) { throw 'Artifact source root must be a real directory.' }
    $tempItem = Get-Item -LiteralPath $Temp -Force
    if (-not $tempItem.PSIsContainer -or (Test-ArtifactLink $tempItem)) { throw 'Artifact staging root must be a real directory.' }
    $pathsList = @($Paths -split '\r?\n' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($Transport -eq 'pages' -and $pathsList.Count -ne 1) { throw 'Pages requires one explicit site directory.' }
    $selections = foreach ($raw in $pathsList) {
        $parts = $raw.Replace('\', '/').TrimEnd('/').Split('/')
        $leaf = $parts[-1]
        $parent = @($parts | Select-Object -SkipLast 1)
        if ($parts -contains '' -or $parts -match '^(\.|\.\.|~.*|!.*)$' -or $parts -match $unsafeComponent -or $parent -match '\*' -or
            ($leaf.Contains('*') -and ($parent.Count -eq 0 -or $leaf -notmatch '^[\w.-]*\*\.[a-zA-Z0-9]+$')) -or
            ($Transport -eq 'pages' -and $leaf.Contains('*')) -or
            ($Classification -eq 'SignedReleaseStaging' -and $leaf.Contains('*'))) { throw 'Artifact paths must name a safe relative file, directory, or extension-specific leaf pattern.' }

        if ($leaf.Contains('*')) {
            $item = Get-ArtifactLiteralItem $Root $parent
            $files = if ($item -and $item.PSIsContainer) {
                foreach ($match in Get-ChildItem -LiteralPath $item.FullName -Filter $leaf -Force -File) {
                    if (Test-ArtifactLink $match) { throw 'Artifact pattern matched a link.' }
                    if ($match.Name -match $unsafeComponent -or $match.Name -match '[*\\]') { throw 'Artifact pattern matched a platform-unsafe name.' }
                    if (Test-ArtifactExcluded $match) { continue }
                    if (Test-ArtifactExtension $match.Name $Classification $Transport) { $match }
                    elseif ($Required) { throw 'A required artifact pattern matched a file outside its allowlist.' }
                }
            }
            $anchor = if ($item) { $item.FullName } else { $Root }
        }
        else {
            $item = Get-ArtifactLiteralItem $Root $parts
            $files = if ($item -and $item.PSIsContainer) { Get-ArtifactTreeFile $item $Classification $Transport ([bool] $Required) }
            elseif ($item) {
                if ($Transport -eq 'pages' -or -not (Test-ArtifactExtension $item.Name $Classification $Transport)) { throw 'File is not permitted for this artifact class.' }
                $item
            }
            $anchor = if (-not $item) { $Root } elseif ($item.PSIsContainer) { $item.FullName } else { $item.DirectoryName }
        }
        # A platform-specific glob may be empty (for example out/*.dmg on Windows). An Electron handoff also names
        # files only one OS builds (latest-linux.yml); its package is checked by extension below.
        if (-not $files -and $Required -and -not $leaf.Contains('*') -and -not $RequiredPackageExtension) { throw 'A required artifact path did not produce any eligible files.' }
        if ($files) { @{ Anchor = $anchor; Files = @($files) } }
    }
    if (-not $selections) {
        if ($Required) { throw 'Required artifact paths did not produce any eligible files.' }
        return
    }

    $anchor = @($selections)[0].Anchor
    foreach ($selection in $selections) {
        while ([IO.Path]::GetRelativePath($anchor, $selection.Anchor) -match '^\.\.($|[/\\])') { $anchor = [IO.Path]::GetDirectoryName($anchor) }
    }
    $targets = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($selection in $selections) {
        foreach ($file in $selection.Files) {
            $target = [IO.Path]::GetRelativePath($anchor, $file.FullName)
            if ($targets.ContainsKey($target) -and $targets[$target] -cne $file.FullName) { throw 'Artifact paths collide under case-insensitive extraction.' }
            $targets[$target] = $file.FullName
        }
    }
    if ($RequiredPackageExtension -and -not ($targets.Keys -match $RequiredPackageExtension)) {
        throw 'The Electron handoff is missing a package for this runner OS.'
    }
    $destination = Join-Path $Temp ('subzerodev-artifact-' + [guid]::NewGuid().ToString('N'))
    foreach ($relative in $targets.Keys) {
        $target = Join-Path $destination $relative
        New-Item -ItemType Directory -Path ([IO.Path]::GetDirectoryName($target)) -Force | Out-Null
        [IO.File]::Copy($targets[$relative], $target, $false)
    }
    $destination
}

Export-ModuleMember -Function Get-ArtifactOverrideFile, New-ArtifactStaging
