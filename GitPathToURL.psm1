Set-StrictMode -Version Latest

function Get-ResolvedGitPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    if (-not (Get-Command git -CommandType Application -ErrorAction SilentlyContinue)) {
        throw 'Git was not found on PATH.'
    }

    $resolvedItem = Get-Item -LiteralPath $Path -ErrorAction Stop
    $fullPath = [System.IO.Path]::GetFullPath($resolvedItem.FullName)
    $directory = if ($resolvedItem.PSIsContainer) {
        $fullPath
    }
    else {
        [System.IO.Path]::GetDirectoryName($fullPath)
    }

    $gitOutput = @(& git -C $directory rev-parse --show-toplevel 2>$null)
    if ($LASTEXITCODE -ne 0 -or $gitOutput.Count -eq 0) {
        throw "The path '$Path' is not inside a Git working tree."
    }

    $root = [System.IO.Path]::GetFullPath([string]$gitOutput[-1]).TrimEnd(
        [System.IO.Path]::DirectorySeparatorChar,
        [System.IO.Path]::AltDirectorySeparatorChar
    )

    # Preserve a filesystem root (for example, C:\) if Git ever reports one.
    if ([string]::IsNullOrEmpty($root)) {
        $root = [System.IO.Path]::GetPathRoot([string]$gitOutput[-1])
    }

    [pscustomobject]@{
        InputPath = $fullPath
        RootPath  = $root
    }
}

function Get-GitRoot {
    <#
    .EXTERNALHELP GitPathToURL-help.xml
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('LiteralPath', 'FullName')]
        [string[]] $Path = (Get-Location).Path
    )

    process {
        foreach ($itemPath in $Path) {
            (Get-ResolvedGitPath -Path $itemPath).RootPath
        }
    }
}

function ConvertTo-UrlPath {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Path
    )

    if ([string]::IsNullOrEmpty($Path)) {
        return ''
    }

    $segments = $Path -split '[\\/]'
    ($segments | ForEach-Object { [System.Uri]::EscapeDataString($_) }) -join '/'
}

function Read-GitHostingSettings {
    param([Parameter(Mandatory)] [string] $Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Git hosting configuration file was not found: '$Path'."
    }

    try {
        $configuration = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop |
            ConvertFrom-Json -AsHashtable -ErrorAction Stop
    }
    catch {
        throw "Could not read Git hosting configuration '$Path': $($_.Exception.Message)"
    }

    if ($configuration -isnot [System.Collections.IDictionary] -or
        $configuration['hosts'] -isnot [System.Collections.IDictionary]) {
        throw "Git hosting configuration '$Path' must contain a hosts object."
    }

    $configuration
}

function Write-GitHostingSettings {
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [System.Collections.IDictionary] $Settings
    )

    $temporaryPath = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        $json = ($Settings | ConvertTo-Json -Depth 20) + [Environment]::NewLine
        [System.IO.File]::WriteAllText($temporaryPath, $json, [System.Text.UTF8Encoding]::new($false))
        [System.IO.File]::Move($temporaryPath, $Path, $true)
    }
    finally {
        if ([System.IO.File]::Exists($temporaryPath)) {
            [System.IO.File]::Delete($temporaryPath)
        }
    }
}

function Assert-GitHostingHostName {
    param([Parameter(Mandatory)] [string] $HostName)

    $type = [System.Uri]::CheckHostName($HostName)
    if ($HostName.Contains(':') -or $type -notin @([System.UriHostNameType]::Dns, [System.UriHostNameType]::IPv4)) {
        throw "Invalid host name '$HostName'. Specify a DNS name or IPv4 address without a scheme, port, or path."
    }
}

function Get-GitHostingConfiguration {
    param(
        [Parameter(Mandatory)]
        [string] $HostName,

        [string] $Path = (Join-Path $PSScriptRoot 'GitPathToURL.hosts.json')
    )

    $configuration = Read-GitHostingSettings -Path $Path
    $matchingHosts = @($configuration['hosts'].Keys | Where-Object { $_ -ieq $HostName })
    if ($matchingHosts.Count -eq 0) {
        throw "Unsupported Git hosting host '$HostName'. Add it to '$Path'."
    }
    if ($matchingHosts.Count -gt 1) {
        throw "Git hosting configuration contains duplicate entries for '$HostName'."
    }

    $entry = $configuration['hosts'][$matchingHosts[0]]
    if ($entry -isnot [System.Collections.IDictionary]) {
        throw "Invalid Git hosting configuration for '$HostName'."
    }

    $provider = [string]$entry['provider']
    $scheme = [string]$entry['scheme']
    if ($provider -notin @('GitHub', 'GitLab')) {
        throw "Invalid provider for '$HostName'. Use GitHub or GitLab."
    }
    if ($scheme -notin @('http', 'https')) {
        throw "Invalid scheme for '$HostName'. Use http or https."
    }

    $portSuffix = ''
    if ($entry.Contains('port')) {
        $port = 0
        if (-not [int]::TryParse([string]$entry['port'], [ref]$port) -or $port -lt 1 -or $port -gt 65535) {
            throw "Invalid web port for '$HostName'."
        }
        $portSuffix = ":$port"
    }

    [pscustomobject]@{
        Provider = if ($provider -ieq 'GitHub') { 'GitHub' } else { 'GitLab' }
        Scheme   = $scheme.ToLowerInvariant()
        HostName = $HostName + $portSuffix
    }
}

function Get-GitRemoteRepositoryInfo {
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot,

        [Parameter(Mandatory)]
        [string] $Remote
    )

    $remoteOutput = @(& git -C $RepositoryRoot remote get-url $Remote 2>$null)
    if ($LASTEXITCODE -ne 0 -or $remoteOutput.Count -eq 0) {
        throw "Could not get the URL for Git remote '$Remote' in '$RepositoryRoot'."
    }
    $remoteUrl = ([string]$remoteOutput[-1]).Trim()

    if ($remoteUrl -match '^[A-Za-z][A-Za-z0-9+.-]*://') {
        try {
            $uri = [System.Uri]$remoteUrl
        }
        catch {
            throw "Git remote '$Remote' has an invalid URL: '$remoteUrl'."
        }
        $hostName = $uri.Host
        $repositoryPath = [System.Uri]::UnescapeDataString($uri.AbsolutePath).Trim('/')
    }
    elseif ($remoteUrl -match '^(?:[^@/]+@)?(?<host>[^:/]+):(?<path>.+)$') {
        # SCP-style SSH remote, for example git@github.com:owner/repo.git.
        $hostName = $Matches.host
        $repositoryPath = $Matches.path.Trim('/')
    }
    else {
        throw "Git remote '$Remote' must be an HTTP, HTTPS, SSH, or SCP-style URL."
    }

    $repositoryPath = $repositoryPath -replace '\.git$', ''
    if ([string]::IsNullOrWhiteSpace($repositoryPath)) {
        throw "Git remote '$Remote' does not contain a repository path."
    }

    $hosting = Get-GitHostingConfiguration -HostName $hostName
    $escapedRepositoryPath = ConvertTo-UrlPath -Path $repositoryPath
    [pscustomobject]@{
        Provider = $hosting.Provider
        BaseUrl  = "$($hosting.Scheme)://$($hosting.HostName)/$escapedRepositoryPath"
    }
}

function ConvertTo-GitUrl {
    <#
    .EXTERNALHELP GitPathToURL-help.xml
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('LiteralPath', 'FullName')]
        [string[]] $Path,

        [Parameter()]
        [string] $Remote = 'origin',

        [Parameter()]
        [switch] $Branch
    )

    process {
        foreach ($itemPath in $Path) {
            $gitPath = Get-ResolvedGitPath -Path $itemPath
            $rootPath = $gitPath.RootPath
            $fullPath = $gitPath.InputPath

            $rootPrefix = $rootPath
            if (-not $rootPrefix.EndsWith([System.IO.Path]::DirectorySeparatorChar)) {
                $rootPrefix += [System.IO.Path]::DirectorySeparatorChar
            }

            if ($fullPath.Equals($rootPath, [System.StringComparison]::OrdinalIgnoreCase)) {
                $relativePath = ''
            }
            elseif ($fullPath.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                $relativePath = $fullPath.Substring($rootPrefix.Length)
            }
            else {
                throw "The path '$fullPath' is not under the Git root '$rootPath'."
            }

            $remoteInfo = Get-GitRemoteRepositoryInfo -RepositoryRoot $rootPath -Remote $Remote

            if ($Branch) {
                $refOutput = @(& git -C $rootPath symbolic-ref --quiet --short HEAD 2>$null)
                if ($LASTEXITCODE -ne 0 -or $refOutput.Count -eq 0) {
                    throw "Cannot create a branch URL because '$rootPath' has a detached HEAD."
                }
                $ref = ([string]$refOutput[-1]).Trim()
            }
            else {
                $refOutput = @(& git -C $rootPath rev-parse --verify 'HEAD^{commit}' 2>$null)
                if ($LASTEXITCODE -ne 0 -or $refOutput.Count -eq 0) {
                    throw "Cannot create a permanent URL because '$rootPath' has no commit at HEAD."
                }
                $ref = ([string]$refOutput[-1]).Trim()
            }

            $encodedRef = ConvertTo-UrlPath -Path $ref
            $relativeUrlPath = ConvertTo-UrlPath -Path $relativePath
            if ([string]::IsNullOrEmpty($relativeUrlPath)) {
                $linkType = ''
            }
            elseif ((Get-Item -LiteralPath $fullPath -ErrorAction Stop).PSIsContainer) {
                $linkType = 'tree'
            }
            else {
                $linkType = 'blob'
            }

            $providerSeparator = if ($remoteInfo.Provider -eq 'GitLab') { '/-/' } else { '/' }
            if ([string]::IsNullOrEmpty($linkType)) {
                $url = "$($remoteInfo.BaseUrl)/"
            }
            else {
                $url = "$($remoteInfo.BaseUrl)$providerSeparator$linkType/$encodedRef/$relativeUrlPath"
            }

            $url
        }
    }
}

function ConvertTo-GitCommitUrl {
    <#
    .EXTERNALHELP GitPathToURL-help.xml
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('Hash', 'SHA', 'Commit')]
        [string[]] $CommitId,

        [Parameter()]
        [Alias('LiteralPath', 'FullName')]
        [string] $Path = (Get-Location).Path,

        [Parameter()]
        [string] $Remote = 'origin'
    )

    process {
        $gitPath = Get-ResolvedGitPath -Path $Path
        $rootPath = $gitPath.RootPath
        $remoteInfo = Get-GitRemoteRepositoryInfo -RepositoryRoot $rootPath -Remote $Remote

        foreach ($itemCommitId in $CommitId) {
            if ($itemCommitId -notmatch '^[0-9a-fA-F]{4,64}$') {
                throw "'$itemCommitId' is not a valid hexadecimal Git commit ID."
            }

            $commitExpression = "$itemCommitId^{commit}"
            $commitOutput = @(& git -C $rootPath rev-parse --verify $commitExpression 2>$null)
            if ($LASTEXITCODE -ne 0 -or $commitOutput.Count -eq 0) {
                throw "Commit '$itemCommitId' was not found in '$rootPath'."
            }
            $fullCommitId = ([string]$commitOutput[-1]).Trim()

            if ($remoteInfo.Provider -eq 'GitLab') {
                "$($remoteInfo.BaseUrl)/-/commit/$fullCommitId"
            }
            else {
                "$($remoteInfo.BaseUrl)/commit/$fullCommitId"
            }
        }
    }
}

function Add-GitHostingServer {
    <#
    .SYNOPSIS
    Adds a Git hosting server to the module configuration.
    .DESCRIPTION
    Registers a GitHub or GitLab host in GitPathToURL.hosts.json next to the module.
    Existing hosts must be removed before they can be added again.
    .EXAMPLE
    Add-GitHostingServer -HostName gitlab.example.com -Provider GitLab -Scheme http -Port 8080
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory, Position = 0)]
        [string] $HostName,

        [Parameter(Mandatory)]
        [ValidateSet('GitHub', 'GitLab')]
        [string] $Provider,

        [ValidateSet('http', 'https')]
        [string] $Scheme = 'https',

        [ValidateRange(1, 65535)]
        [int] $Port
    )

    Assert-GitHostingHostName -HostName $HostName
    $path = Join-Path $PSScriptRoot 'GitPathToURL.hosts.json'
    $settings = Read-GitHostingSettings -Path $path
    $existing = @($settings['hosts'].Keys | Where-Object { $_ -ieq $HostName })
    if ($existing.Count -gt 0) {
        throw "Git hosting host '$HostName' is already registered."
    }

    if ($PSCmdlet.ShouldProcess($path, "Add Git hosting host '$HostName'")) {
        $entry = [ordered]@{
            provider = if ($Provider -ieq 'GitHub') { 'GitHub' } else { 'GitLab' }
            scheme = $Scheme.ToLowerInvariant()
        }
        if ($PSBoundParameters.ContainsKey('Port')) {
            $entry['port'] = $Port
        }
        $settings['hosts'][$HostName.ToLowerInvariant()] = $entry
        Write-GitHostingSettings -Path $path -Settings $settings
    }
}

function Remove-GitHostingServer {
    <#
    .SYNOPSIS
    Removes a Git hosting server from the module configuration.
    .EXAMPLE
    Remove-GitHostingServer -HostName gitlab.example.com
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory, Position = 0)]
        [string] $HostName
    )

    Assert-GitHostingHostName -HostName $HostName
    $path = Join-Path $PSScriptRoot 'GitPathToURL.hosts.json'
    $settings = Read-GitHostingSettings -Path $path
    $existing = @($settings['hosts'].Keys | Where-Object { $_ -ieq $HostName })
    if ($existing.Count -eq 0) {
        throw "Git hosting host '$HostName' is not registered."
    }
    if ($existing.Count -gt 1) {
        throw "Git hosting configuration contains duplicate entries for '$HostName'."
    }

    if ($PSCmdlet.ShouldProcess($path, "Remove Git hosting host '$HostName'")) {
        $null = $settings['hosts'].Remove($existing[0])
        Write-GitHostingSettings -Path $path -Settings $settings
    }
}

Export-ModuleMember -Function Get-GitRoot, ConvertTo-GitUrl, ConvertTo-GitCommitUrl, Add-GitHostingServer, Remove-GitHostingServer
