BeforeAll {
    $moduleManifest = Join-Path (Split-Path $PSScriptRoot -Parent) 'GitPathToURL.psd1'
    Import-Module $moduleManifest -Force

    function Invoke-TestGit {
        param(
            [Parameter(Mandatory)] [string] $RepositoryPath,
            [Parameter(Mandatory)] [string[]] $Arguments
        )

        $result = @(& git -C $RepositoryPath @Arguments 2>&1)
        if ($LASTEXITCODE -ne 0) {
            throw "git $($Arguments -join ' ') failed: $($result -join [Environment]::NewLine)"
        }
        $result
    }

    function New-TestRepository {
        param(
            [Parameter(Mandatory)] [string] $RepositoryPath,
            [Parameter(Mandatory)] [string] $RemoteUrl
        )

        $null = New-Item -ItemType Directory -Path $RepositoryPath -Force
        $null = Invoke-TestGit -RepositoryPath $RepositoryPath -Arguments @('init', '--initial-branch=main')
        $null = Invoke-TestGit -RepositoryPath $RepositoryPath -Arguments @('config', 'user.name', 'Pester Test')
        $null = Invoke-TestGit -RepositoryPath $RepositoryPath -Arguments @('config', 'user.email', 'pester@example.invalid')
        $sourceDirectory = Join-Path $RepositoryPath 'src'
        $null = New-Item -ItemType Directory -Path $sourceDirectory -Force
        Set-Content -LiteralPath (Join-Path $sourceDirectory 'hello world.ps1') -Value "Write-Output 'hello'"
        $null = Invoke-TestGit -RepositoryPath $RepositoryPath -Arguments @('add', '.')
        $null = Invoke-TestGit -RepositoryPath $RepositoryPath -Arguments @('commit', '-m', 'Initial commit')
        $null = Invoke-TestGit -RepositoryPath $RepositoryPath -Arguments @('remote', 'add', 'origin', $RemoteUrl)
    }
}

Describe 'Get-GitRoot' {
    BeforeEach {
        $repository = Join-Path $TestDrive ("repo-" + [guid]::NewGuid().ToString('N'))
        New-TestRepository -RepositoryPath $repository -RemoteUrl 'git@github.com:example/project.git'
    }

    It 'returns the root for a directory path' {
        Get-GitRoot -Path (Join-Path $repository 'src') | Should -Be $repository
    }

    It 'uses the current directory when Path is omitted' {
        Push-Location $repository
        try {
            Get-GitRoot | Should -Be $repository
        }
        finally {
            Pop-Location
        }
    }

    It 'accepts paths from the pipeline' {
        (Join-Path $repository 'src') | Get-GitRoot | Should -Be $repository
    }
}

Describe 'ConvertTo-GitUrl' {
    BeforeEach {
        $repository = Join-Path $TestDrive ("repo-" + [guid]::NewGuid().ToString('N'))
        New-TestRepository -RepositoryPath $repository -RemoteUrl 'git@github.com:example/project.git'
        $commit = (Invoke-TestGit -RepositoryPath $repository -Arguments @('rev-parse', 'HEAD') | Select-Object -Last 1).Trim()
        $file = Join-Path $repository 'src/hello world.ps1'
    }

    It 'returns a GitHub file URL pinned to HEAD by default' {
        ConvertTo-GitUrl -SkipRemoteCheck -Path $file | Should -Be "https://github.com/example/project/blob/$commit/src/hello%20world.ps1"
    }

    It 'returns a URL using the checked-out branch when Branch is specified' {
        ConvertTo-GitUrl -SkipRemoteCheck -Path $file -Branch | Should -Be 'https://github.com/example/project/blob/main/src/hello%20world.ps1'
    }

    It 'returns a tree URL for a directory' {
        ConvertTo-GitUrl -SkipRemoteCheck -Path (Join-Path $repository 'src') | Should -Be "https://github.com/example/project/tree/$commit/src"
    }

    It 'returns the repository URL for the root directory' {
        ConvertTo-GitUrl -SkipRemoteCheck -Path $repository | Should -Be 'https://github.com/example/project/'
    }

    It 'uses GitLab URL syntax for a GitLab remote' {
        $gitlabRepository = Join-Path $TestDrive ("gitlab-repo-" + [guid]::NewGuid().ToString('N'))
        New-TestRepository -RepositoryPath $gitlabRepository -RemoteUrl 'https://gitlab.com/group/subgroup/project.git'
        $gitlabCommit = (Invoke-TestGit -RepositoryPath $gitlabRepository -Arguments @('rev-parse', 'HEAD') | Select-Object -Last 1).Trim()
        $gitlabFile = Join-Path $gitlabRepository 'src/hello world.ps1'

        ConvertTo-GitUrl -SkipRemoteCheck -Path $gitlabFile | Should -Be "https://gitlab.com/group/subgroup/project/-/blob/$gitlabCommit/src/hello%20world.ps1"
    }

    It 'accepts pipeline input' {
        $file | ConvertTo-GitUrl -SkipRemoteCheck | Should -Be "https://github.com/example/project/blob/$commit/src/hello%20world.ps1"
    }
}

Describe 'ConvertTo-GitCommitUrl' {
    BeforeEach {
        $repository = Join-Path $TestDrive ("commit-repo-" + [guid]::NewGuid().ToString('N'))
        New-TestRepository -RepositoryPath $repository -RemoteUrl 'git@github.com:example/project.git'
        $commit = (Invoke-TestGit -RepositoryPath $repository -Arguments @('rev-parse', 'HEAD') | Select-Object -Last 1).Trim()
    }

    It 'returns a GitHub commit URL using the full commit ID' {
        ConvertTo-GitCommitUrl -SkipRemoteCheck -CommitId $commit -Path $repository | Should -Be "https://github.com/example/project/commit/$commit"
    }

    It 'expands an abbreviated commit ID to the full ID' {
        $abbreviatedCommit = $commit.Substring(0, 8)
        ConvertTo-GitCommitUrl -SkipRemoteCheck -CommitId $abbreviatedCommit -Path $repository | Should -Be "https://github.com/example/project/commit/$commit"
    }

    It 'uses the current directory when Path is omitted' {
        Push-Location $repository
        try {
            ConvertTo-GitCommitUrl -SkipRemoteCheck -CommitId $commit | Should -Be "https://github.com/example/project/commit/$commit"
        }
        finally {
            Pop-Location
        }
    }

    It 'accepts commit IDs from the pipeline' {
        $commit | ConvertTo-GitCommitUrl -SkipRemoteCheck -Path $repository | Should -Be "https://github.com/example/project/commit/$commit"
    }

    It 'returns a GitLab commit URL' {
        $gitlabRepository = Join-Path $TestDrive ("commit-gitlab-" + [guid]::NewGuid().ToString('N'))
        New-TestRepository -RepositoryPath $gitlabRepository -RemoteUrl 'https://gitlab.com/group/subgroup/project.git'
        $gitlabCommit = (Invoke-TestGit -RepositoryPath $gitlabRepository -Arguments @('rev-parse', 'HEAD') | Select-Object -Last 1).Trim()

        ConvertTo-GitCommitUrl -SkipRemoteCheck -CommitId $gitlabCommit -Path $gitlabRepository | Should -Be "https://gitlab.com/group/subgroup/project/-/commit/$gitlabCommit"
    }
}

Describe 'Localized command help' {
    BeforeAll {
        function Get-LocalizedHelpSynopsis {
            param(
                [Parameter(Mandatory)] [string] $CultureName,
                [Parameter(Mandatory)] [string[]] $CommandNames
            )

            $runspace = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
            $powerShell = [System.Management.Automation.PowerShell]::Create()
            try {
                $runspace.Open()
                $powerShell.Runspace = $runspace
                $script = {
                    param($ManifestPath, $UiCulture, $Names)
                    [System.Threading.Thread]::CurrentThread.CurrentUICulture = [System.Globalization.CultureInfo]::GetCultureInfo($UiCulture)
                    Import-Module $ManifestPath -Force
                    foreach ($name in $Names) {
                        [pscustomobject]@{
                            Name     = $name
                            Synopsis = (Get-Help -Name $name).Synopsis
                        }
                    }
                }

                $null = $powerShell.AddScript($script.ToString()).AddArgument($moduleManifest).AddArgument($CultureName).AddArgument($CommandNames)
                $result = @($powerShell.Invoke())
                if ($powerShell.Streams.Error.Count -gt 0) {
                    throw ($powerShell.Streams.Error | Out-String)
                }
                $result
            }
            finally {
                $powerShell.Dispose()
                $runspace.Dispose()
            }
        }
    }

    It 'selects Japanese and English help according to the UI culture' {
        $commandNames = @('Get-GitRoot', 'ConvertTo-GitUrl', 'ConvertTo-GitCommitUrl')
        $expected = @{
            'ja-JP' = @{
                'Get-GitRoot'            = 'Git作業ツリーを含むパスから、ルートディレクトリを取得します。'
                'ConvertTo-GitUrl'       = 'Git作業ツリー内のパスをGitHubまたはGitLabのURLに変換します。'
                'ConvertTo-GitCommitUrl' = 'ローカルGitコミットIDをGitHubまたはGitLabのコミットURLに変換します。'
            }
            'en-US' = @{
                'Get-GitRoot'            = 'Gets the root directory of the Git working tree containing a path.'
                'ConvertTo-GitUrl'       = 'Converts a path in a Git working tree to a GitHub or GitLab URL.'
                'ConvertTo-GitCommitUrl' = 'Converts a local Git commit ID to a GitHub or GitLab commit URL.'
            }
        }

        foreach ($cultureName in @('ja-JP', 'en-US')) {
            $help = Get-LocalizedHelpSynopsis -CultureName $cultureName -CommandNames $commandNames
            foreach ($commandName in $commandNames) {
                ($help | Where-Object Name -EQ $commandName).Synopsis | Should -Be $expected[$cultureName][$commandName]
            }
        }
    }
}


Describe 'Remote reference checks' {
    BeforeEach {
        $repository = Join-Path $TestDrive ("check-repo-" + [guid]::NewGuid().ToString('N'))
        New-TestRepository -RepositoryPath $repository -RemoteUrl 'git@github.com:example/project.git'
        $file = Join-Path $repository 'src/hello world.ps1'
        $commit = (Invoke-TestGit -RepositoryPath $repository -Arguments @('rev-parse', 'HEAD') | Select-Object -Last 1).Trim()
    }

    It 'checks a commit once for multiple pipeline paths' {
        Mock Test-GitRemoteCommit -ModuleName GitPathToURL { @{ Status = 'Found' } }
        $urls = @(@($file, $file) | ConvertTo-GitUrl)
        $urls.Count | Should -Be 2
        Should -Invoke Test-GitRemoteCommit -ModuleName GitPathToURL -Times 1 -Exactly
    }

    It 'warns once and returns URLs when a branch is missing' {
        Mock Test-GitRemoteBranch -ModuleName GitPathToURL { @{ Status = 'Missing'; Message = 'Branch missing.' } }
        $warnings = @()
        $urls = @(@($file, $file) | ConvertTo-GitUrl -Branch -WarningVariable warnings -WarningAction SilentlyContinue)
        $urls.Count | Should -Be 2
        $warnings.Count | Should -Be 1
        Should -Invoke Test-GitRemoteBranch -ModuleName GitPathToURL -Times 1 -Exactly
    }

    It 'throws in strict mode when a commit cannot be checked' {
        Mock Test-GitRemoteCommit -ModuleName GitPathToURL { @{ Status = 'Unknown'; Message = 'API unavailable.' } }
        { ConvertTo-GitCommitUrl -CommitId $commit -Path $repository -StrictRemoteCheck } | Should -Throw '*API unavailable*'
    }

    It 'skips network checks on request' {
        Mock Test-GitRemoteCommit -ModuleName GitPathToURL { throw 'Unexpected check' }
        Mock Test-GitRemoteBranch -ModuleName GitPathToURL { throw 'Unexpected check' }
        ConvertTo-GitUrl -Path $file -SkipRemoteCheck | Should -Match $commit
        ConvertTo-GitUrl -Path $file -Branch -SkipRemoteCheck | Should -Match '/main/'
        Should -Invoke Test-GitRemoteCommit -ModuleName GitPathToURL -Times 0 -Exactly
        Should -Invoke Test-GitRemoteBranch -ModuleName GitPathToURL -Times 0 -Exactly
    }

    It 'rejects conflicting options on both commands' {
        { ConvertTo-GitUrl -Path $file -SkipRemoteCheck -StrictRemoteCheck } | Should -Throw
        { ConvertTo-GitCommitUrl -CommitId $commit -Path $repository -SkipRemoteCheck -StrictRemoteCheck } | Should -Throw
    }

    It 'checks branch names against a local bare remote' {
        $bare = Join-Path $TestDrive ("bare-" + [guid]::NewGuid().ToString('N'))
        $null = & git init --bare $bare
        $LASTEXITCODE | Should -Be 0
        $null = Invoke-TestGit -RepositoryPath $repository -Arguments @('remote', 'set-url', 'origin', $bare)
        $null = Invoke-TestGit -RepositoryPath $repository -Arguments @('push', 'origin', 'main')
        $module = Get-Module GitPathToURL
        $found = & $module { param($root) Test-GitRemoteBranch -RepositoryRoot $root -Remote origin -Branch main } $repository
        $missing = & $module { param($root) Test-GitRemoteBranch -RepositoryRoot $root -Remote origin -Branch 'missing' } $repository
        $found.Status | Should -Be 'Found'
        $missing.Status | Should -Be 'Missing'
    }

    It 'checks GitHub commits through the API' {
        Mock Invoke-RestMethod -ModuleName GitPathToURL { @{ sha = $commit } }
        ConvertTo-GitUrl -Path $file -StrictRemoteCheck | Should -Match $commit
        Should -Invoke Invoke-RestMethod -ModuleName GitPathToURL -Times 1 -Exactly -ParameterFilter {
            $Uri -eq "https://api.github.com/repos/example/project/commits/$commit"
        }
    }

    It 'checks nested GitLab projects through the API' {
        $null = Invoke-TestGit -RepositoryPath $repository -Arguments @('remote', 'set-url', 'origin', 'https://gitlab.com/group/sub/project.git')
        Mock Invoke-RestMethod -ModuleName GitPathToURL { @{ id = $commit } }
        ConvertTo-GitCommitUrl -CommitId $commit -Path $repository -StrictRemoteCheck | Should -Match $commit
        Should -Invoke Invoke-RestMethod -ModuleName GitPathToURL -Times 1 -Exactly -ParameterFilter {
            $Uri -eq "https://gitlab.com/api/v4/projects/group%2Fsub%2Fproject/repository/commits/$commit"
        }
    }

    It 'warns when the API fails and still emits the URL' {
        Mock Invoke-RestMethod -ModuleName GitPathToURL { throw 'Connection failed' }
        $warnings = @()
        $url = ConvertTo-GitUrl -Path $file -WarningVariable warnings -WarningAction SilentlyContinue
        $url | Should -Match $commit
        $warnings.Count | Should -Be 1
    }
}
