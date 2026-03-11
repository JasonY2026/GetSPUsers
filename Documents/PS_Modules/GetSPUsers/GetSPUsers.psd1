@{
    # Script module file associated with this manifest
    RootModule        = 'GetSPUsers.psm1'

    # Version number of this module
    ModuleVersion     = '1.0.0'

    # ID used to uniquely identify this module
    GUID              = 'b1c1f4b3-2f7d-4c8e-9f3d-1a2b4e6c7d8f'

    # Author of this module
    Author            = 'Jason Yoder'

    # Company or vendor of this module
    CompanyName       = 'KLDiscovery'

    # Copyright
    Copyright         = '(c) 2026 Your Organization. All rights reserved.'

    # Description of the module
    Description       = 'High-performance SharePoint Online user access reporting module with parallel processing, retry logic, and admin automation.'

    # Minimum version of the PowerShell engine required
    PowerShellVersion = '5.1'
	
	# Project Uri
	ProjectUri		  = 'https://github.com/JasonY2026/GetSPUsers'

    # Functions to export
    FunctionsToExport = @(
        'Get-SPUserAccessReport'
    )

    # No private functions exported
    PrivateData = @{
        PSData = @{
            Tags = @('SharePoint','SPO','Admin','Reporting','Parallel','PowerShell')
            ProjectUri = 'https://github.com/yourrepo/GetSPUsers'
        }
    }
}