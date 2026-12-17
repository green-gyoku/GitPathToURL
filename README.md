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

Paths may refer to files or directories and may be passed through the pipeline. GitHub.com and GitLab.com remotes are supported without configuration and output HTTPS links. Self-hosted instances support HTTP, HTTPS and SSH remotes.

## Self-hosted GitHub and GitLab

Create a UTF-8 `config.json` next to `GitPathToURL.psm1`:

```json
{
  "hosts": {
    "github.example.com": { "provider": "github", "scheme": "https" },
    "gitlab.example.local": { "provider": "gitlab", "scheme": "http" }
  }
}
```

Host names are matched case-insensitively. The provider determines the URL path format and the scheme determines the output protocol independently of the remote transport. Both URL conversion commands use this configuration. The file is read on demand; no module reload is required. Unknown hosts and invalid matching entries produce errors. Public github.com and gitlab.com retain their built-in HTTPS defaults. Custom web ports and URL prefixes are not supported.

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
