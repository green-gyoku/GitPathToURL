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
        ConvertTo-GitUrl -Path $file | Should -Be "https://github.com/example/project/blob/$commit/src/hello%20world.ps1"
    }

    It 'returns a URL using the checked-out branch when Branch is specified' {
        ConvertTo-GitUrl -Path $file -Branch | Should -Be 'https://github.com/example/project/blob/main/src/hello%20world.ps1'
    }

    It 'returns a tree URL for a directory' {
        ConvertTo-GitUrl -Path (Join-Path $repository 'src') | Should -Be "https://github.com/example/project/tree/$commit/src"
    }

    It 'returns the repository URL for the root directory' {
        ConvertTo-GitUrl -Path $repository | Should -Be 'https://github.com/example/project/'
    }

    It 'uses GitLab URL syntax for a GitLab remote' {
        $gitlabRepository = Join-Path $TestDrive ("gitlab-repo-" + [guid]::NewGuid().ToString('N'))
        New-TestRepository -RepositoryPath $gitlabRepository -RemoteUrl 'https://gitlab.com/group/subgroup/project.git'
        $gitlabCommit = (Invoke-TestGit -RepositoryPath $gitlabRepository -Arguments @('rev-parse', 'HEAD') | Select-Object -Last 1).Trim()
        $gitlabFile = Join-Path $gitlabRepository 'src/hello world.ps1'

        ConvertTo-GitUrl -Path $gitlabFile | Should -Be "https://gitlab.com/group/subgroup/project/-/blob/$gitlabCommit/src/hello%20world.ps1"
    }

    It 'accepts pipeline input' {
        $file | ConvertTo-GitUrl | Should -Be "https://github.com/example/project/blob/$commit/src/hello%20world.ps1"
    }
}

Describe 'ConvertTo-GitCommitUrl' {
    BeforeEach {
        $repository = Join-Path $TestDrive ("commit-repo-" + [guid]::NewGuid().ToString('N'))
        New-TestRepository -RepositoryPath $repository -RemoteUrl 'git@github.com:example/project.git'
        $commit = (Invoke-TestGit -RepositoryPath $repository -Arguments @('rev-parse', 'HEAD') | Select-Object -Last 1).Trim()
    }

    It 'returns a GitHub commit URL using the full commit ID' {
        ConvertTo-GitCommitUrl -CommitId $commit -Path $repository | Should -Be "https://github.com/example/project/commit/$commit"
    }

    It 'expands an abbreviated commit ID to the full ID' {
        $abbreviatedCommit = $commit.Substring(0, 8)
        ConvertTo-GitCommitUrl -CommitId $abbreviatedCommit -Path $repository | Should -Be "https://github.com/example/project/commit/$commit"
    }

    It 'uses the current directory when Path is omitted' {
        Push-Location $repository
        try {
            ConvertTo-GitCommitUrl -CommitId $commit | Should -Be "https://github.com/example/project/commit/$commit"
        }
        finally {
            Pop-Location
        }
    }

    It 'accepts commit IDs from the pipeline' {
        $commit | ConvertTo-GitCommitUrl -Path $repository | Should -Be "https://github.com/example/project/commit/$commit"
    }

    It 'returns a GitLab commit URL' {
        $gitlabRepository = Join-Path $TestDrive ("commit-gitlab-" + [guid]::NewGuid().ToString('N'))
        New-TestRepository -RepositoryPath $gitlabRepository -RemoteUrl 'https://gitlab.com/group/subgroup/project.git'
        $gitlabCommit = (Invoke-TestGit -RepositoryPath $gitlabRepository -Arguments @('rev-parse', 'HEAD') | Select-Object -Last 1).Trim()

        ConvertTo-GitCommitUrl -CommitId $gitlabCommit -Path $gitlabRepository | Should -Be "https://gitlab.com/group/subgroup/project/-/commit/$gitlabCommit"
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

Describe 'Self-hosted Git URLs' {
    BeforeEach {
        $repository = Join-Path $TestDrive ("custom-repo-" + [guid]::NewGuid().ToString('N'))
        New-TestRepository -RepositoryPath $repository -RemoteUrl 'git@gitlab.example.local:group/subgroup/project.git'
        $file = Join-Path $repository 'src/hello world.ps1'
        $commit = (Invoke-TestGit -RepositoryPath $repository -Arguments @('rev-parse', 'HEAD') | Select-Object -Last 1).Trim()
        Mock Test-Path -ModuleName GitPathToURL -ParameterFilter { $LiteralPath -like '*config.json' } -MockWith { $true }
        Mock Get-Content -ModuleName GitPathToURL -ParameterFilter { $LiteralPath -like '*config.json' } -MockWith {
            '{"hosts":{"gitlab.example.local":{"provider":"gitlab","scheme":"http"},"github.example.com":{"provider":"github","scheme":"https"}}}'
        }
    }

    It 'uses configured HTTP GitLab file and commit URLs for SSH remotes' {
        ConvertTo-GitUrl -Path $file -Branch | Should -Be 'http://gitlab.example.local/group/subgroup/project/-/blob/main/src/hello%20world.ps1'
        ConvertTo-GitCommitUrl -CommitId $commit -Path $repository | Should -Be "http://gitlab.example.local/group/subgroup/project/-/commit/$commit"
    }

    It 'uses configured HTTPS GitHub URLs for HTTP remotes' {
        $null = Invoke-TestGit -RepositoryPath $repository -Arguments @('remote', 'set-url', 'origin', 'http://github.example.com/team/project.git')
        ConvertTo-GitUrl -Path $file -Branch | Should -Be 'https://github.example.com/team/project/blob/main/src/hello%20world.ps1'
        ConvertTo-GitCommitUrl -CommitId $commit -Path $repository | Should -Be "https://github.example.com/team/project/commit/$commit"
    }

    It 'rejects unknown hosts' {
        $null = Invoke-TestGit -RepositoryPath $repository -Arguments @('remote', 'set-url', 'origin', 'git@unknown.example:team/project.git')
        { ConvertTo-GitUrl -Path $file } | Should -Throw
    }

    It 'rejects invalid schemes' {
        Mock Get-Content -ModuleName GitPathToURL -ParameterFilter { $LiteralPath -like '*config.json' } -MockWith {
            '{"hosts":{"gitlab.example.local":{"provider":"gitlab","scheme":"ftp"}}}'
        }
        { ConvertTo-GitUrl -Path $file } | Should -Throw
    }
}
