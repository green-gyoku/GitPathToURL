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
        throw "Git remote '$Remote' must be an HTTPS, SSH, or SCP-style URL."
    }

    $repositoryPath = $repositoryPath -replace '\.git$', ''
    if ([string]::IsNullOrWhiteSpace($repositoryPath)) {
        throw "Git remote '$Remote' does not contain a repository path."
    }

    $provider = if ($hostName -ieq 'github.com') {
        'GitHub'
    }
    elseif ($hostName -ieq 'gitlab.com') {
        'GitLab'
    }
    else {
        throw "Unsupported Git hosting host '$hostName'. Only github.com and gitlab.com are recognized."
    }

    $escapedRepositoryPath = ConvertTo-UrlPath -Path $repositoryPath
    [pscustomobject]@{
        Provider = $provider
        BaseUrl  = "https://$hostName/$escapedRepositoryPath"
    }
}


function Test-GitRemoteBranch {
    param(
        [string] $RepositoryRoot,
        [string] $Remote,
        [string] $Branch
    )

    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = 'git'
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.CreateNoWindow = $true
    foreach ($argument in @('-C', $RepositoryRoot, 'ls-remote', '--heads', '--', $Remote, "refs/heads/$Branch")) {
        $startInfo.ArgumentList.Add($argument)
    }
    $startInfo.Environment['GIT_TERMINAL_PROMPT'] = '0'
    $startInfo.Environment['GCM_INTERACTIVE'] = 'never'
    if (-not $startInfo.Environment.ContainsKey('GIT_SSH_COMMAND') -and
        -not $startInfo.Environment.ContainsKey('GIT_SSH')) {
        $startInfo.Environment['GIT_SSH_COMMAND'] = 'ssh -o BatchMode=yes -o ConnectTimeout=8'
    }

    $gitProcess = [System.Diagnostics.Process]::new()
    $gitProcess.StartInfo = $startInfo
    try {
        $null = $gitProcess.Start()
        $outputTask = $gitProcess.StandardOutput.ReadToEndAsync()
        $errorTask = $gitProcess.StandardError.ReadToEndAsync()
        if (-not $gitProcess.WaitForExit(10000)) {
            $gitProcess.Kill($true)
            return @{ Status = 'Unknown'; Message = "Timed out checking branch '$Branch' on remote '$Remote'." }
        }
        $output = $outputTask.GetAwaiter().GetResult()
        $null = $errorTask.GetAwaiter().GetResult()
        if ($gitProcess.ExitCode -ne 0) {
            return @{ Status = 'Unknown'; Message = "Could not check branch '$Branch' on remote '$Remote'. Check access and connectivity." }
        }
        foreach ($line in ($output -split '\r?\n')) {
            $fields = $line -split '\s+', 2
            if ($fields.Count -eq 2 -and $fields[1] -ceq "refs/heads/$Branch") {
                return @{ Status = 'Found' }
            }
        }
        return @{ Status = 'Missing'; Message = "Branch '$Branch' was not found on remote '$Remote'." }
    }
    catch {
        return @{ Status = 'Unknown'; Message = "Could not check branch '$Branch' on remote '$Remote'." }
    }
    finally {
        $gitProcess.Dispose()
    }
}

function Test-GitRemoteCommit {
    param(
        [pscustomobject] $RemoteInfo,
        [string] $CommitId
    )

    $repositoryPath = ([uri]$RemoteInfo.BaseUrl).AbsolutePath.Trim('/')
    $headers = @{ 'User-Agent' = 'GitPathToURL' }
    if ($RemoteInfo.Provider -eq 'GitHub') {
        $apiUrl = "https://api.github.com/repos/$repositoryPath/commits/$CommitId"
        $token = if ($env:GH_TOKEN) { $env:GH_TOKEN } else { $env:GITHUB_TOKEN }
        if ($token) {
            $headers['Authorization'] = "Bearer $token"
        }
        $headers['Accept'] = 'application/vnd.github+json'
    }
    else {
        $projectId = [uri]::EscapeDataString([uri]::UnescapeDataString($repositoryPath))
        $apiUrl = "https://gitlab.com/api/v4/projects/$projectId/repository/commits/$CommitId"
        if ($env:GITLAB_TOKEN) {
            $headers['PRIVATE-TOKEN'] = $env:GITLAB_TOKEN
        }
    }

    try {
        $response = Invoke-RestMethod -Uri $apiUrl -Headers $headers -Method Get -TimeoutSec 10 -MaximumRedirection 0 -ErrorAction Stop
        $returnedId = if ($RemoteInfo.Provider -eq 'GitHub') { $response.sha } else { $response.id }
        if ($returnedId -and $returnedId -ieq $CommitId) {
            return @{ Status = 'Found' }
        }
        return @{ Status = 'Unknown'; Message = "The API did not confirm commit '$CommitId'." }
    }
    catch {
        $statusCode = $null
        if ($_.Exception.PSObject.Properties['Response'] -and $_.Exception.Response) {
            $statusCode = [int]$_.Exception.Response.StatusCode
        }
        if ($statusCode -eq 404) {
            return @{ Status = 'Unknown'; Message = "Commit '$CommitId' or its repository was not found or is not accessible to the API credentials." }
        }
        if ($statusCode -in @(401, 403, 429)) {
            return @{ Status = 'Unknown'; Message = "Could not check commit '$CommitId': API access was denied or rate limited (HTTP $statusCode)." }
        }
        return @{ Status = 'Unknown'; Message = "Could not check commit '$CommitId' through the API. Check connectivity and service availability." }
    }
}

function Invoke-GitUrlRemoteCheck {
    param(
        [System.Collections.Generic.Dictionary[string,object]] $Cache,
        [string] $RepositoryRoot,
        [string] $Remote,
        [pscustomobject] $RemoteInfo,
        [ValidateSet('Branch', 'Commit')] [string] $Kind,
        [string] $Reference,
        [switch] $Strict
    )

    $key = (@($RepositoryRoot, $Remote, $RemoteInfo.BaseUrl, $Kind, $Reference) -join [char]0)
    $cached = $Cache.ContainsKey($key)
    if ($cached) {
        $result = $Cache[$key]
    }
    else {
        $result = if ($Kind -eq 'Branch') {
            Test-GitRemoteBranch -RepositoryRoot $RepositoryRoot -Remote $Remote -Branch $Reference
        }
        else {
            Test-GitRemoteCommit -RemoteInfo $RemoteInfo -CommitId $Reference
        }
        $Cache.Add($key, $result)
    }

    if ($result.Status -ne 'Found') {
        if ($Strict) {
            throw $result.Message
        }
        if (-not $cached) {
            Write-Warning $result.Message
        }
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
        [switch] $Branch,

        [Parameter()]
        [switch] $SkipRemoteCheck,

        [Parameter()]
        [switch] $StrictRemoteCheck
    )

    begin {
        if ($SkipRemoteCheck -and $StrictRemoteCheck) {
            throw 'SkipRemoteCheck and StrictRemoteCheck cannot be used together.'
        }
        $remoteChecks = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    }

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

            if (-not $SkipRemoteCheck -and -not [string]::IsNullOrEmpty($relativePath)) {
                $kind = if ($Branch) { 'Branch' } else { 'Commit' }
                Invoke-GitUrlRemoteCheck -Cache $remoteChecks -RepositoryRoot $rootPath -Remote $Remote -RemoteInfo $remoteInfo -Kind $kind -Reference $ref -Strict:$StrictRemoteCheck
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
        [string] $Remote = 'origin',

        [Parameter()]
        [switch] $SkipRemoteCheck,

        [Parameter()]
        [switch] $StrictRemoteCheck
    )

    begin {
        if ($SkipRemoteCheck -and $StrictRemoteCheck) {
            throw 'SkipRemoteCheck and StrictRemoteCheck cannot be used together.'
        }
        $remoteChecks = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    }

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

            if (-not $SkipRemoteCheck) {
                Invoke-GitUrlRemoteCheck -Cache $remoteChecks -RepositoryRoot $rootPath -Remote $Remote -RemoteInfo $remoteInfo -Kind Commit -Reference $fullCommitId -Strict:$StrictRemoteCheck
            }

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
