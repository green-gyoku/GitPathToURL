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

function Get-GitHostingConfiguration {
    param(
        [Parameter(Mandatory)]
        [string] $HostName,

        [string] $Path = (Join-Path $PSScriptRoot 'GitPathToURL.hosts.json')
    )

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

Export-ModuleMember -Function Get-GitRoot, ConvertTo-GitUrl, ConvertTo-GitCommitUrl
