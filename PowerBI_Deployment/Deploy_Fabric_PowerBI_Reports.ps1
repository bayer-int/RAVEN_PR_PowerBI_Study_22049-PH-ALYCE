param (
    [Parameter(Mandatory = $true)]
    [ValidateSet("dev", "test", "qa", IgnoreCase = $true)]
    [string]$environment,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$clientId,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$clientSecret,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$tenantId,

    [Parameter(Mandatory = $false)]
    [string]$pServerHostName = $env:pServerHostName,
    
    [Parameter(Mandatory = $false)]
    [string]$pHTTPPath = $env:pHTTPPath,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$pCatalog
)

if (-not $pServerHostName -or -not $pHTTPPath -or -not $pCatalog) {
    throw "Missing required parameters: pServerHostName, pHTTPPath, or pCatalog."
}

Write-Host "DEBUG: ENV pServerHostName = '$env:pServerHostName'"
Write-Host "ServerHostname: $pServerHostName"
Write-Host "HTTPPath: $pHTTPPath"
Write-Host "Catalog: $pCatalog"

$ErrorActionPreference = "Stop"

# Start logging
$logFile = Join-Path -Path $PSScriptRoot -ChildPath "deployment_log_$(Get-Date -Format 'yyyyMMdd_HHmmss').txt"
Start-Transcript -Path $logFile -Append

try {
    Write-Host "Importing the Fabric Module for PowerShell"
    try {
        Import-Module ".\modules\FabricPS-PBIP" -Force
        Write-Host "Imported the Fabric Module successfully"
    } catch {
        Write-Error "Failed to import FabricPS-PBIP module: $_"
        Stop-Transcript
        exit 1
    }

    Write-Host "Authenticating to Power BI Fabric"
    try {
        Set-FabricAuthToken -servicePrincipalId "$clientId" -servicePrincipalSecret "$clientSecret" -tenantId "$tenantId" -reset
        Write-Host "Authentication completed"
    } catch {
        Write-Error "Authentication failed: $_"
        Stop-Transcript
        exit 1
    }

    $workspaceName = "RAVEN PR Reporting Templates $environment"
    $workspaceName = $workspaceName.Trim()

    Write-Host "$(Get-Date -Format 'u') - Generated workspace name: $workspaceName"
    Write-Host "##vso[task.setvariable variable=workspaceName]$workspaceName"

    Write-Host "Checking if the Power BI workspace '$workspaceName' exists or needs to be created"
    $workspace = New-FabricWorkspace -name $workspaceName -skipErrorIfExists

    if (-not $workspace) {
        Write-Host "Workspace creation returned null. Attempting to retrieve existing workspace..."

        $retryCount = 0
        $maxRetries = 5
        $delaySeconds = 5

        while (-not $workspace -and $retryCount -lt $maxRetries) {
            Write-Host "Retrying to fetch workspace... Attempt $($retryCount + 1)"
            Start-Sleep -Seconds $delaySeconds

            try {
                $workspace = Get-FabricWorkspace -name $workspaceName
            } catch {
                Write-Host "Direct Get-FabricWorkspace failed. Trying fallback method..."
                $allWorkspaces = Get-FabricWorkspaces
                $workspace = $allWorkspaces | Where-Object { $_.Name -eq $workspaceName } | Select-Object -First 1
                if ($workspace) {
                    Write-Host "Fallback workspace object: $($workspace | ConvertTo-Json -Depth 5)"
                }
            }

            $retryCount++
        }

        if (-not $workspace) {
            throw "Cannot find workspace '$workspaceName' after creation attempt and retries. Please check the name or permissions."
        } else {
            Write-Host "Successfully retrieved existing workspace after retry."
        }
    } else {
        Write-Host "Workspace created or retrieved successfully."
    }

    if ($workspace -is [string]) {
        $workspaceId = $workspace
        Write-Host "Workspace ID (from string): $workspaceId"
    } elseif ($workspace.PSObject.Properties.Name -contains "Id") {
        $workspaceId = $workspace.Id
        Write-Host "Workspace ID (from object): $workspaceId"
    } else {
        Write-Host "Workspace object: $($workspace | ConvertTo-Json -Depth 5)"
        throw "Workspace '$workspaceName' found but missing ID property."
    }

    Write-Host "##vso[task.setvariable variable=workspaceId]$workspaceId"
    Write-Output "Workspace ID: $workspaceId"
    Write-Host "Workspace '$workspaceName' is ready with ID: $workspaceId"

    Write-Host "Fetching the list of reports to be deployed"

    Set-Location -Path "$PSScriptRoot\.."
    $rootPath = Get-Location
    if (-not $rootPath) { throw "Root path is not defined." }

    Write-Host "Current directory: $rootPath"
    $reportsList = Get-ChildItem -Name -Filter "*.Report"

    if (-not $reportsList) {
        throw "No .Report files found in the current directory."
    }
    
    Write-Host "Reports to be deployed:"
    $reportsList | ForEach-Object {
        $baseName = ($_ -split "\.")[0] -replace "_", " "
        Write-Host ("- " + $baseName)
    }
    
    foreach ($item in $reportsList) {
        $name = ($item -split "\.")[0]
        $ModelName = $name -replace "_", " "
        $ReportName = $name -replace "_", " "
        $pbipSemanticModelPath = Join-Path -Path $rootPath -ChildPath "${name}.SemanticModel"
        $pbipReportPath = Join-Path -Path $rootPath -ChildPath "${name}.Report"
    
        Write-Host "Updating parameters in Semantic Model '$ModelName'"
        # Add your parameter update logic here
        try {
            Set-SemanticModelParameters -path $pbipSemanticModelPath -parameters @{
                "pHTTPPath" = "$pHTTPPath"
                "pCatalog" = "$pCatalog"
                "pServerHostName" = "$pServerHostName"
            }
            Write-Host "Parameters updated successfully"
        } catch {
            Write-Error "Failed to update parameters for '$ModelName': $_"
            Stop-Transcript
            exit 1
        }

        Write-Host "Deploying Semantic Model '$ModelName' with retry logic"

        $maxRetries = 3
        $retryCount = 0
        $semanticModelImport = $null
        $success = $false

        while (-not $success -and $retryCount -lt $maxRetries) {
        try {
            $semanticModelImport = Import-FabricItem -workspaceId $workspaceId -path $pbipSemanticModelPath -itemProperties @{
                "displayName" = "$ModelName"
            }
            Write-Host "Semantic Model '$ModelName' deployed successfully on attempt $($retryCount + 1)"
            $success = $true
        } catch {
            Write-Warning "Attempt $($retryCount + 1) failed to deploy Semantic Model '$ModelName': $_"
            $retryCount++
            if ($retryCount -lt $maxRetries) {
                Write-Host "Retrying in 5 seconds..."
                Start-Sleep -Seconds 5
            } else {
                Write-Error "Semantic Model '$ModelName' failed to deploy after $maxRetries attempts."
                Stop-Transcript
                exit 1
            }
        }
        }
        Write-Host "Deploying Report '$ReportName' with retry logic"

        $maxRetries = 3
        $retryCount = 0
        $reportImport = $null
        $success = $false
        
        while (-not $success -and $retryCount -lt $maxRetries) {
            try {
                Write-Host "Using Semantic Model ID: $($semanticModelImport.id)"
                $reportImport = Import-FabricItem -workspaceId $workspaceId -path $pbipReportPath -itemProperties @{
                    "displayName" = "$ReportName"
                    "semanticModelId" = $semanticModelImport.id
                }
                Write-Host "Report '$ReportName' deployed successfully on attempt $($retryCount + 1)"
                $success = $true
            } catch {
                Write-Warning "Attempt $($retryCount + 1) failed to deploy Report '$ReportName': $_"
                $retryCount++
                if ($retryCount -lt $maxRetries) {
                    Write-Host "Retrying in 5 seconds..."
                    Start-Sleep -Seconds 5
                } else {
                    Write-Error "Report '$ReportName' failed to deploy after $maxRetries attempts."
                    Stop-Transcript
                    exit 1
                }
            }
        }
    }    

} catch {
    Write-Error "An error occurred: $_"
    exit 1
} finally {
    Stop-Transcript
}
