@{
    RootModule        = 'GitPathToURL.psm1'
    ModuleVersion     = '0.3.0'
    GUID              = '65a21e3c-07d7-4f22-9469-8c763a894b3f'
    Author            = 'GitPathToURL contributors'
    Description       = 'Convert local Git paths to GitHub and GitLab URLs.'
    PowerShellVersion = '7.0'
    FunctionsToExport = @('Get-GitRoot', 'ConvertTo-GitUrl', 'ConvertTo-GitCommitUrl', 'Add-GitHostingServer', 'Remove-GitHostingServer')
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
    PrivateData       = @{
        PSData = @{
            Tags       = @('Git', 'GitHub', 'GitLab', 'URL')
            ProjectUri = 'https://github.com/green-gyoku/GitPathToURL'
        }
    }
}
