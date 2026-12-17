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

Paths may refer to files or directories and may be passed through the pipeline. GitHub.com and GitLab.com remotes using HTTPS or SSH are supported. Output links use HTTPS.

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


## Remote reference checks

URL generation checks the reference used in the link by default. Branch links
use `git ls-remote` to look for the branch on the selected remote. Commit
links use the GitHub or GitLab REST API to look up the full commit ID. A root
URL has no reference and does not trigger a check.

If a reference is missing or cannot be checked, the command writes a warning
and still returns the URL. Use `-StrictRemoteCheck` to stop with an error
when a check fails, or `-SkipRemoteCheck` to avoid network access. The two
options cannot be combined. Results are reused for the same reference within
one command invocation.

```powershell
ConvertTo-GitUrl -Path .\src\Module.ps1 -Branch -StrictRemoteCheck
ConvertTo-GitCommitUrl -CommitId (git rev-parse HEAD) -SkipRemoteCheck
```

For branch checks, Git uses the configured remote and Git credentials. For
private repositories, commit checks can use `GH_TOKEN` (or `GITHUB_TOKEN`)
for GitHub and `GITLAB_TOKEN` for GitLab. These environment variables are
used only with the corresponding public service API host. Without a token,
commit checks use anonymous API access. A 404 may also indicate insufficient
permissions. Rate limits and connectivity failures can prevent verification.

The checks confirm the branch name or commit ID at the time of the request.
They do not verify that a particular file exists at that reference or that a
branch points to the same commit as the local branch.
