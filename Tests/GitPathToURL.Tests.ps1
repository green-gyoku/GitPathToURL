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


Describe 'Self-hosted Git hosting configuration' {
    BeforeEach {
        $moduleDirectory = Join-Path $TestDrive ("module-" + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $moduleDirectory
        $moduleName = "GitPathToURLTest" + [guid]::NewGuid().ToString('N')
        $modulePath = Join-Path $moduleDirectory "$moduleName.psm1"
        Copy-Item -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'GitPathToURL.psm1') -Destination $modulePath
        $configPath = Join-Path $moduleDirectory 'GitPathToURL.hosts.json'
        @'
{
  "hosts": {
    "github.internal.example": { "provider": "GitHub", "scheme": "https" },
    "gitlab.internal.example": { "provider": "GitLab", "scheme": "http", "port": 8080 }
  }
}
'@ | Set-Content -LiteralPath $configPath -Encoding utf8
        $testModule = Import-Module $modulePath -PassThru -Force
        $convertUrl = $testModule.ExportedCommands['ConvertTo-GitUrl']
        $convertCommit = $testModule.ExportedCommands['ConvertTo-GitCommitUrl']
        $repository = Join-Path $TestDrive ("self-hosted-" + [guid]::NewGuid().ToString('N'))
    }

    AfterEach {
        if ($testModule) {
            Remove-Module -ModuleInfo $testModule -Force
        }
    }

    It 'uses the configured GitHub host for file and commit links' {
        New-TestRepository -RepositoryPath $repository -RemoteUrl 'git@github.internal.example:team/project.git'
        $commit = (Invoke-TestGit -RepositoryPath $repository -Arguments @('rev-parse', 'HEAD') | Select-Object -Last 1).Trim()
        $file = Join-Path $repository 'src/hello world.ps1'
        & $convertUrl -Path $file | Should -Be "https://github.internal.example/team/project/blob/$commit/src/hello%20world.ps1"
        & $convertCommit -Path $repository -CommitId $commit | Should -Be "https://github.internal.example/team/project/commit/$commit"
    }

    It 'uses the configured GitLab scheme and web port for an SSH remote' {
        New-TestRepository -RepositoryPath $repository -RemoteUrl 'ssh://git@gitlab.internal.example:2222/group/subgroup/project.git'
        $commit = (Invoke-TestGit -RepositoryPath $repository -Arguments @('rev-parse', 'HEAD') | Select-Object -Last 1).Trim()
        $file = Join-Path $repository 'src/hello world.ps1'
        & $convertUrl -Path $file -Branch | Should -Be 'http://gitlab.internal.example:8080/group/subgroup/project/-/blob/main/src/hello%20world.ps1'
        & $convertCommit -Path $repository -CommitId $commit | Should -Be "http://gitlab.internal.example:8080/group/subgroup/project/-/commit/$commit"
    }

    It 'matches host names without regard to case and reloads the configuration' {
        New-TestRepository -RepositoryPath $repository -RemoteUrl 'https://GITHUB.INTERNAL.EXAMPLE/team/project.git'
        & $convertUrl -Path $repository | Should -Be 'https://github.internal.example/team/project/'
        '{"hosts":{"github.internal.example":{"provider":"GitLab","scheme":"http"}}}' |
            Set-Content -LiteralPath $configPath -Encoding utf8
        & $convertUrl -Path (Join-Path $repository 'src') -Branch | Should -Be 'http://github.internal.example/team/project/-/tree/main/src'
    }

    It 'rejects an unconfigured host' {
        New-TestRepository -RepositoryPath $repository -RemoteUrl 'git@unknown.example:team/project.git'
        { & $convertUrl -Path $repository } | Should -Throw '*Unsupported Git hosting host*'
    }

    It 'rejects an invalid provider or scheme' {
        New-TestRepository -RepositoryPath $repository -RemoteUrl 'git@github.internal.example:team/project.git'
        '{"hosts":{"github.internal.example":{"provider":"Other","scheme":"https"}}}' |
            Set-Content -LiteralPath $configPath -Encoding utf8
        { & $convertUrl -Path $repository } | Should -Throw '*Invalid provider*'
        '{"hosts":{"github.internal.example":{"provider":"GitHub","scheme":"ftp"}}}' |
            Set-Content -LiteralPath $configPath -Encoding utf8
        { & $convertUrl -Path $repository } | Should -Throw '*Invalid scheme*'
    }

    It 'rejects an invalid web port and malformed JSON' {
        New-TestRepository -RepositoryPath $repository -RemoteUrl 'git@github.internal.example:team/project.git'
        '{"hosts":{"github.internal.example":{"provider":"GitHub","scheme":"https","port":70000}}}' |
            Set-Content -LiteralPath $configPath -Encoding utf8
        { & $convertUrl -Path $repository } | Should -Throw '*Invalid web port*'
        '{' | Set-Content -LiteralPath $configPath -Encoding utf8
        { & $convertUrl -Path $repository } | Should -Throw '*Could not read Git hosting configuration*'
    }
}

Describe 'Git hosting configuration commands' {
    BeforeEach {
        $moduleDirectory = Join-Path $TestDrive ("settings-" + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $moduleDirectory
        $moduleName = "GitHostingTest" + [guid]::NewGuid().ToString('N')
        $modulePath = Join-Path $moduleDirectory "$moduleName.psm1"
        $sourceDirectory = Split-Path $PSScriptRoot -Parent
        Copy-Item -LiteralPath (Join-Path $sourceDirectory 'GitPathToURL.psm1') -Destination $modulePath
        $configPath = Join-Path $moduleDirectory 'GitPathToURL.hosts.json'
        Copy-Item -LiteralPath (Join-Path $sourceDirectory 'GitPathToURL.hosts.json') -Destination $configPath
        $testModule = Import-Module $modulePath -PassThru -Force
        $addServer = $testModule.ExportedCommands['Add-GitHostingServer']
        $removeServer = $testModule.ExportedCommands['Remove-GitHostingServer']
    }

    AfterEach {
        if ($testModule) {
            Remove-Module -ModuleInfo $testModule -Force
        }
    }

    It 'adds a host with HTTPS and no port by default' {
        & $addServer -HostName 'GitLab.Example.com' -Provider GitLab
        $settings = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json -AsHashtable
        $settings['hosts']['gitlab.example.com']['provider'] | Should -Be 'GitLab'
        $settings['hosts']['gitlab.example.com']['scheme'] | Should -Be 'https'
        $settings['hosts']['gitlab.example.com'].Contains('port') | Should -BeFalse
        $settings['hosts'].Contains('github.com') | Should -BeTrue
    }

    It 'persists the selected scheme and web port' {
        & $addServer -HostName 'github.example.com' -Provider GitHub -Scheme http -Port 8080
        $settings = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json -AsHashtable
        $settings['hosts']['github.example.com']['provider'] | Should -Be 'GitHub'
        $settings['hosts']['github.example.com']['scheme'] | Should -Be 'http'
        $settings['hosts']['github.example.com']['port'] | Should -Be 8080
        $repository = Join-Path $TestDrive ("configured-" + [guid]::NewGuid().ToString('N'))
        New-TestRepository -RepositoryPath $repository -RemoteUrl 'git@github.example.com:team/project.git'
        $convertUrl = $testModule.ExportedCommands['ConvertTo-GitUrl']
        & $convertUrl -Path (Join-Path $repository 'src') -Branch | Should -Be 'http://github.example.com:8080/team/project/tree/main/src'
    }

    It 'rejects a duplicate host without changing the file' {
        $original = Get-Content -LiteralPath $configPath -Raw
        { & $addServer -HostName 'GITHUB.COM' -Provider GitHub } | Should -Throw '*already registered*'
        (Get-Content -LiteralPath $configPath -Raw) | Should -Be $original
    }

    It 'removes a host regardless of case' {
        & $removeServer -HostName 'GITLAB.COM'
        $settings = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json -AsHashtable
        $settings['hosts'].Contains('gitlab.com') | Should -BeFalse
        $settings['hosts'].Contains('github.com') | Should -BeTrue
    }

    It 'rejects removal of an unknown host' {
        { & $removeServer -HostName 'unknown.example.com' } | Should -Throw '*not registered*'
    }

    It 'leaves the file unchanged with WhatIf for both commands' {
        $original = Get-Content -LiteralPath $configPath -Raw
        & $addServer -HostName 'new.example.com' -Provider GitLab -WhatIf
        & $removeServer -HostName 'github.com' -WhatIf
        (Get-Content -LiteralPath $configPath -Raw) | Should -Be $original
    }

    It 'rejects invalid host names, providers, schemes and ports' {
        { & $addServer -HostName 'https://example.com' -Provider GitHub } | Should -Throw '*Invalid host name*'
        { & $removeServer -HostName 'example.com:8080' } | Should -Throw '*Invalid host name*'
        { & $addServer -HostName 'example.com' -Provider Other } | Should -Throw
        { & $addServer -HostName 'example.com' -Provider GitHub -Scheme ftp } | Should -Throw
        { & $addServer -HostName 'example.com' -Provider GitHub -Port 0 } | Should -Throw
        { & $addServer -HostName 'example.com' -Provider GitHub -Port 65536 } | Should -Throw
    }
}
