# GitPathToURL

A PowerShell module that converts paths in a local Git working tree to GitHub or GitLab URLs.

## Import

```powershell
Import-Module .\GitPathToURL.psd1
```

## Find the repository root

```powershell
Get-GitRoot -Path .\src\Module.ps1
Get-Item .\src\Module.ps1 | Get-GitRoot
```

## Create a URL

By default, links use the current `HEAD` commit SHA, so they remain pinned as the branch advances:

```powershell
ConvertTo-GitUrl -Path .\src\Module.ps1
```

Pass `-Branch` to use the currently checked-out branch instead. The module uses the `origin` remote by default; select another remote with `-Remote`.

```powershell
ConvertTo-GitUrl -Path .\src\Module.ps1 -Branch
ConvertTo-GitUrl -Path .\src\Module.ps1 -Remote upstream
```

Paths may refer to files or directories and may be passed through the pipeline. HTTP, HTTPS, SSH and SCP-style remotes are supported.

## Configure Git hosting

Edit `GitPathToURL.hosts.json` next to the module (`$PSScriptRoot`) to register self-hosted instances. The shipped entries enable github.com and gitlab.com.

```json
{
  "hosts": {
    "github.com": { "provider": "GitHub", "scheme": "https" },
    "gitlab.com": { "provider": "GitLab", "scheme": "https" },
    "github.internal.example": { "provider": "GitHub", "scheme": "https" },
    "gitlab.internal.example": { "provider": "GitLab", "scheme": "http", "port": 8080 }
  }
}
```

Host names are matched case-insensitively. `provider` accepts `GitHub` or `GitLab` and `scheme` accepts `http` or `https`. The optional `port` is the web server port. Configure it explicitly when the web URL uses a non-default port. SSH ports in remote URLs are not used in generated web links. Remote HTTP ports are also not automatically copied. Configuration is read when a URL is generated, so edits take effect without reimporting the module. Unknown hosts and invalid settings produce an error.

## Manage hosting configuration

The commands edit `GitPathToURL.hosts.json` in the module directory. The directory must be writable by the current user.

```powershell
Add-GitHostingServer -HostName gitlab.example.com -Provider GitLab
Add-GitHostingServer -HostName github.example.com -Provider GitHub -Scheme http -Port 8080
Remove-GitHostingServer -HostName gitlab.example.com -WhatIf
Remove-GitHostingServer -HostName gitlab.example.com
```

`-Scheme` defaults to `https`. Omit `-Port` to omit the port from generated URLs. Host names are case-insensitive. Adding an existing host or removing an unknown host raises an error. Use `-WhatIf` to preview a change and `-Confirm` to request confirmation.

## Localized command help

`Get-Help` uses the external help that matches the PowerShell UI culture. English help is in `en-US/GitPathToURL-help.xml`, and Japanese help is in `ja-JP/GitPathToURL-help.xml`. If a matching locale is unavailable, PowerShell falls back according to its help language rules.

```powershell
Get-Help ConvertTo-GitUrl -Full
```

The functions reference the localized file with `.EXTERNALHELP GitPathToURL-help.xml`.

Convert a commit ID to its commit page URL with `ConvertTo-GitCommitUrl`. The repository is detected from the current directory by default, and the commit ID can also come from the pipeline. Short commit IDs are resolved locally and expanded to the full ID in the URL.

```powershell
ConvertTo-GitCommitUrl -CommitId 0123456789abcdef0123456789abcdef01234567
git rev-parse HEAD | ConvertTo-GitCommitUrl
```

## Tests

The Pester tests are in `Tests/GitPathToURL.Tests.ps1`.
