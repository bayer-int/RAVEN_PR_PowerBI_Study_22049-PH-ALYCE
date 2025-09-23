param (
    [Parameter(Mandatory = $true)]
    [ValidateSet("dev", "test", "qa", "prod", IgnoreCase = $true)]
    [string]$environment,

    [Parameter(Mandatory = $true)]
    [string]$clientId,

    [Parameter(Mandatory = $true)]
    [string]$clientSecret,

    [Parameter(Mandatory = $true)]
    [string]$tenantId,

    [Parameter(Mandatory = $true)]
    [string]$studyId,

    [Parameter(Mandatory = $false)]
    [string]$pServerHostName = $env:pServerHostName,

    [Parameter(Mandatory = $false)]
    [string]$pHTTPPath = $env:pHTTPPath,

    [Parameter(Mandatory = $true)]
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

    function Get-OrCreate-Workspace {
        $envLower = $environment.ToLower()
        $workspaceName = if ($envLower -eq "prod") {
            "MIRA RAVEN PR Reporting Study $studyId PROD"
        } else {
            "RAVEN PR Reporting All Studies $environment"
        }

        $workspaceName = $workspaceName.Trim()

        Write-Host "$(Get-Date -Format 'u') - Generated workspace name: $workspaceName"
        Write-Host "##vso[task.setvariable variable=workspaceName]$workspaceName"

        Write-Host "Checking if the Power BI workspace '$workspaceName' exists or needs to be created"
        $workspace = New-FabricWorkspace -name $workspaceName -skipErrorIfExists

        if (-not $workspace) {
            Write-Host "Workspace creation returned null. Retrying to fetch workspace..."

            $retryCount = 0
            $maxRetries = 5
            $delaySeconds = 5

            while (-not $workspace -and $retryCount -lt $maxRetries) {
                Write-Host "Retrying to fetch workspace... Attempt $($retryCount + 1)"
                Start-Sleep -Seconds $delaySeconds

                $allWorkspaces = Get-FabricWorkspaces
                $workspace = $allWorkspaces | Where-Object { $_.Name -eq $workspaceName } | Select-Object -First 1
                $retryCount++
            }

            if (-not $workspace) {
                throw "Cannot find workspace '$workspaceName' after creation attempt and retries."
            }
        }

        $workspaceId = if ($workspace -is [string]) {
            $workspace.Trim()
        } elseif ($workspace.PSObject.Properties.Name -contains "Id") {
            $workspace.Id
        } else {
            throw "Workspace '$workspaceName' found but missing ID property."
        }

        if ([string]::IsNullOrWhiteSpace($workspaceId)) {
            throw "Workspace ID is empty or whitespace. Cannot proceed."
        }

        Write-Host "##vso[task.setvariable variable=workspaceId]$workspaceId"
        Write-Host "Workspace '$workspaceName' is ready with ID: $workspaceId"

        return [PSCustomObject]@{
            Id   = $workspaceId
            Name = $workspaceName
        }
    }

    $workspaceInfo = Get-OrCreate-Workspace
    $workspaceId = $workspaceInfo.Id
    $workspaceName = $workspaceInfo.Name

    Set-Location -Path "$PSScriptRoot\.."
    $rootPath = Get-Location
    if (-not $rootPath) { throw "Root path is not defined." }

    Write-Host "Current directory: $rootPath"
    $reportsList = Get-ChildItem -Filter "*.Report"
    if (-not $reportsList) { throw "No .Report files found in the current directory." }

    Write-Host "Reports to be deployed:"
    $reportsList | ForEach-Object {
        $reportName = [System.IO.Path]::GetFileNameWithoutExtension($_.Name) -replace "_", " "
        Write-Host ("- " + $reportName)
    }

    foreach ($item in $reportsList) {
        $name = [System.IO.Path]::GetFileNameWithoutExtension($item.Name)
        $ModelName = "${name}_${studyId}" -replace "_", " "
        $ReportName = "${name}_${studyId}" -replace "_", " "
        $pbipSemanticModelPath = Join-Path -Path $rootPath -ChildPath "${name}.SemanticModel"
        $pbipReportPath = Join-Path -Path $rootPath -ChildPath "${name}.Report"

        Write-Host "Updating parameters in Semantic Model '$ModelName'"
        try {
            Set-SemanticModelParameters -path $pbipSemanticModelPath -parameters @{
                "pStudyno"        = "$studyId"
                "pSchemaName"     = "gold_csmm_$studyId"
                "pHTTPPath"       = "$pHTTPPath"
                "pCatalog"        = "$pCatalog"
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
