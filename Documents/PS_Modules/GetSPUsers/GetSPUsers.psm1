<#
    GetSPUsers.psm1
    Fully compiled single-file module
    Includes:
      - Retry logic
      - Parallel engine
      - Thread-safe logging
      - Admin add/remove parallelization
      - Custodian scanning
      - Redirect handling
      - Optimal thread count detection
#>

# ============================
# THREAD-SAFE LOGGING SYSTEM
# ============================

$script:LogQueue = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
$script:LogWriterTokenSource = $null
$script:LogFilePath = $null

function Start-LogWriter {
    param([string]$Path)

    $script:LogFilePath = $Path
    $script:LogWriterTokenSource = [System.Threading.CancellationTokenSource]::new()
    $token = $script:LogWriterTokenSource.Token

    Start-Job -ScriptBlock {
        param($queue, $filePath, $ct)
        while (-not $ct.IsCancellationRequested) {
            while ($queue.TryDequeue([ref]$msg)) {
                $msg | Out-File -FilePath $filePath -Append -Encoding UTF8
            }
            Start-Sleep -Milliseconds 200
        }
        while ($queue.TryDequeue([ref]$msg)) {
            $msg | Out-File -FilePath $filePath -Append -Encoding UTF8
        }
    } -ArgumentList $script:LogQueue, $script:LogFilePath, $token | Out-Null
}

function Stop-LogWriter {
    if ($script:LogWriterTokenSource) {
        $script:LogWriterTokenSource.Cancel()
        $script:LogWriterTokenSource.Dispose()
        $script:LogWriterTokenSource = $null
    }
}

function Write-Log {
    param([string]$Message)
    $timestamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    $entry = "$timestamp`t$Message"
    $script:LogQueue.Enqueue($entry) | Out-Null
}

# ============================
# RETRY LOGIC (429 AWARE)
# ============================

function Invoke-WithRetry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [scriptblock]$ScriptBlock
    )

    $maxRetries = 10
    $retry = 0
    $wait = 5

    while ($true) {
        try {
            return & $ScriptBlock
        }
        catch {
            if ($_.Exception.Message -match "429" -and $retry -lt $maxRetries) {
                Write-Log "429 throttling detected. Waiting $wait seconds before retry $($retry+1)."
                Start-Sleep -Seconds $wait
                $retry++
                $wait = [Math]::Min($wait * 2, 300)
            }
            else {
                throw $_
            }
        }
    }
}

# ============================
# OPTIMAL THREAD COUNT
# ============================

function Get-OptimalThreadCount {
    param([int]$ItemCount)

    $cores = [Environment]::ProcessorCount
    $base = [Math]::Max(4, $cores * 2)
    $max = 16

    $suggested = [Math]::Min($base, $max)
    return [Math]::Min($suggested, [Math]::Max(1, $ItemCount))
}

# ============================
# PARALLEL ENGINE (RUNSPACES)
# ============================

function Invoke-Parallel {
    param(
        [Parameter(Mandatory)] [array]$InputObjects,
        [Parameter(Mandatory)] [scriptblock]$ScriptBlock,
        [int]$ThrottleLimit = 8,
        [string]$Activity = "Processing items"
    )

    $total = $InputObjects.Count
    if ($total -eq 0) { return @() }

    $sessionState = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $pool = [runspacefactory]::CreateRunspacePool(1, $ThrottleLimit, $sessionState, $Host)
    $pool.Open()

    $jobs = @()

    foreach ($item in $InputObjects) {
        $ps = [powershell]::Create()
        $ps.RunspacePool = $pool
        $null = $ps.AddScript($ScriptBlock).AddArgument($item)

        $job = [PSCustomObject]@{
            Pipe   = $ps
            Handle = $ps.BeginInvoke()
        }
        $jobs += $job
    }

    $completed = 0
    $results = @()

    foreach ($job in $jobs) {
        $output = $job.Pipe.EndInvoke($job.Handle)
        $job.Pipe.Dispose()
        $results += $output

        $completed++
        $percent = [int](($completed / $total) * 100)
        Write-Progress -Activity $Activity -Status "$completed of $total" -PercentComplete $percent
    }

    Write-Progress -Activity $Activity -Completed
    $pool.Close()
    $pool.Dispose()

    return $results
}

# ============================
# SPO CONNECTION HELPERS
# ============================

function Connect-SPO {
    param([string]$AdminUrl)
    Invoke-WithRetry { Connect-SPOService -Url $AdminUrl }
}

function Disconnect-SPO {
    Disconnect-SPOService
}

# ============================
# SITE LOOKUP + REDIRECT HANDLING
# ============================

function Get-AllSites {
    param([string]$AdminUrl)

    $redirects = Invoke-WithRetry { 
        Get-SPOSite -Template REDIRECTSITE -Limit All 
    }

    $sites = Invoke-WithRetry { 
        Get-SPOSite -Limit All 
    }

    return [PSCustomObject]@{
        Sites     = $sites
        Redirects = $redirects
    }
}

# ============================
# ADMIN TRACKING + OPERATIONS
# ============================

function Get-ExistingAdminSites {
    param(
        [array]$Sites,
        [string]$LoginName
    )

    $results = foreach ($site in $Sites) {
        $users = Invoke-WithRetry {
            Get-SPOUser -Site $site.Url -Limit All -ErrorAction Stop
        }

        $isAdmin = $users | Where-Object { $_.IsSiteAdmin -and $_.LoginName -eq $LoginName }

        [PSCustomObject]@{
            Url       = $site.Url
            IsAdmin   = ($isAdmin -ne $null)
        }
    }

    return $results
}

function Add-AdminToSite {
    param(
        [object]$Site,
        [string]$LoginName
    )

    Write-Log "Adding '$LoginName' as Site Admin to $($Site.Url)"
    Invoke-WithRetry {
        Set-SPOUser -Site $Site.Url -LoginName $LoginName -IsSiteCollectionAdmin $true -ErrorAction Stop
    }
}

function Remove-AdminFromSite {
    param(
        [object]$Site,
        [string]$LoginName
    )

    Write-Log "Removing '$LoginName' as Site Admin from $($Site.Url)"
    Invoke-WithRetry {
        Set-SPOUser -Site $Site.Url -LoginName $LoginName -IsSiteCollectionAdmin $false -ErrorAction Stop
    }
}

# ============================
# CUSTODIAN MATCHING
# ============================

function Process-SiteForCustodians {
    param(
        [object]$Site,
        [System.Collections.Generic.HashSet[string]]$CustodianSet
    )

    $users = Invoke-WithRetry {
        Get-SPOUser -Site $Site.Url -Limit All -ErrorAction Stop
    }

    $matches = $users | Where-Object { $CustodianSet.Contains($_.LoginName) }

    foreach ($m in $matches) {
        [PSCustomObject]@{
            URL                    = $Site.Url
            SiteSizeMB             = $Site.StorageUsageCurrent
            DisplayName            = $m.DisplayName
            LoginName              = $m.LoginName
            TeamsConnected         = $Site.IsTeamsConnected
            TeamsChannelConnected  = $Site.IsTeamsChannelConnected
        }
    }
}

# ============================
# PUBLIC ENTRY POINT
# ============================

function Get-SPUserAccessReport {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$AdminSiteURL,
        [Parameter(Mandatory)] [string]$ReportOutput,
        [Parameter(Mandatory)] [string]$LoginName,
        [Parameter(Mandatory)] [bool]$IsNewAccount,
        [Parameter(Mandatory)] [string]$CustodianList,
        [int]$ParallelThreads
    )

    $logPath = (Split-Path $ReportOutput) + "\GetSPUsers.log"
    Start-LogWriter -Path $logPath
    Write-Log "Starting processing"

    # Load custodians
    $custodians = (Import-Csv $CustodianList).EmailAlias
    $custodianSet = [System.Collections.Generic.HashSet[string]]::new()
    $custodians | ForEach-Object { $custodianSet.Add($_) }

    Connect-SPO -AdminUrl $AdminSiteURL

    $siteData = Get-AllSites -AdminUrl $AdminSiteURL
    $sites = $siteData.Sites

    if (-not $PSBoundParameters.ContainsKey('ParallelThreads')) {
        $ParallelThreads = Get-OptimalThreadCount -ItemCount $sites.Count
    }
    Write-Log "Using $ParallelThreads threads for $($sites.Count) sites"

    # Track existing admin rights
    $existingAdminMap = Get-ExistingAdminSites -Sites $sites -LoginName $LoginName

    $sitesNeedingAdmin = $existingAdminMap | Where-Object { -not $_.IsAdmin }
    $sitesAlreadyAdmin = $existingAdminMap | Where-Object { $_.IsAdmin }

    # Add admin where needed
    Invoke-Parallel -InputObjects $sitesNeedingAdmin -ThrottleLimit $ParallelThreads -Activity "Adding Site Admins" -ScriptBlock {
        param($entry)
        Add-AdminToSite -Site $entry -LoginName $using:LoginName
    }

    # Custodian scanning
    $results = Invoke-Parallel -InputObjects $sites -ThrottleLimit $ParallelThreads -Activity "Collecting custodian access" -ScriptBlock {
        param($site)
        Process-SiteForCustodians -Site $site -CustodianSet $using:custodianSet
    }

    $flattened = $results | Where-Object { $_ }
    $flattened | Sort-Object DisplayName, URL | Export-Csv $ReportOutput -NoTypeInformation -Force

    # Remove admin only where we added it
    Invoke-Parallel -InputObjects $sitesNeedingAdmin -ThrottleLimit $ParallelThreads -Activity "Removing Site Admins" -ScriptBlock {
        param($entry)
        Remove-AdminFromSite -Site $entry -LoginName $using:LoginName
    }

    Disconnect-SPO
    Write-Log "Processing complete"
    Stop-LogWriter
}

Export-ModuleMember -Function Get-SPUserAccessReport