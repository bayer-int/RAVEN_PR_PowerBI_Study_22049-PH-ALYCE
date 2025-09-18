param (
    [string] $WorkspaceName,
	[string] $clientId,
	[string] $clientSecret,
	[string] $tenantId
)


Install-Module -Name MicrosoftPowerBIMgmt -Force -AllowClobber -Scope CurrentUser

$secret = ConvertTo-SecureString -String $clientSecret -AsPlainText -Force
write-host (" Generating the token for Power BI workspace Authentication")
$Credential = New-Object -TypeName "System.Management.Automation.PSCredential" -ArgumentList $clientId, $secret
write-host (" Token for PowerBI Authentication generated successfully")
write-host (" Trying to Authenticate to PowerBI workspace")
Connect-PowerBIServiceAccount -Tenant $tenantId -ServicePrincipal -Credential $Credential
write-host (" Authentication to PowerBI workspace is successfull")

if (-not $WorkspaceName) {
    $WorkspaceName = $env:workspaceName
    Write-Host "pbwName not provided explicitly. Using environment variable: $WorkspaceName"
}
$workspaceId = (Get-PowerBIWorkspace -Name $WorkspaceName).Id

write-host "Fetching the list of the Reports for which SQL Token needs to be refereshed."

# Get report folders
$rootPath = Split-Path -Path $PSScriptRoot -Parent
$reportsList = Get-ChildItem -Path $rootPath -Directory -Filter "*.Report"
Write-Host "Found reports:"
echo $reportsList
foreach ($item in $reportsList)
{
	$name = ("$item." -split  "\.")[0] -replace "_", " "
	write-host ("- " + $name)
}

write-host "We will Generate the token and refresh the SQL credneitals in the Dataset for each Reports One by One"

write-host ("Generating the token for Databricks Authentication")
    
    # Function to refresh the Databricks token
    function Refresh-DatabricksToken {
        $tokenResponse = curl --request POST "https://login.microsoftonline.com/$tenantId/oauth2/v2.0/token" --header 'Content-Type: application/x-www-form-urlencoded' --data "client_id=$clientId" --data 'grant_type=client_credentials' --data 'scope=2ff814a6-3304-4ab8-85cb-cd0e6f879c1d/.default' --data "client_secret=$clientSecret"
        $tokenResponse = $tokenResponse | ConvertFrom-Json
        return $tokenResponse
    }
	# Function to refresh the dataset
    function Refresh-Dataset {
        param (
            [string]$workspaceId,
            [string]$datasetId
        )

        $refreshUrl = "groups/$workspaceId/datasets/$datasetId/refreshes"
        $body = @{
            "type" = "full"
        } | ConvertTo-Json

        try {
            $refreshresponse = Invoke-PowerBIRestMethod -Method Post -Url $refreshUrl -Body $body
            $refreshresponse.value
            Write-Host "Dataset refresh initiated successfully for $($refreshresponse.value) in the Report -- $ReportName."
        } catch {
            Write-Host "Failed to initiate dataset refresh."
        }
    }

    
    # Initial token generation
    $resp = Refresh-DatabricksToken -clientId $clientId -tenantId $tenantId -clientSecret $clientSecret
    $DATABRICKS_TOKEN = $resp.access_token
    $tokenExpiry = [DateTime]::Now.AddSeconds($resp.expires_in)
    write-host ("Token for Databricks Authentication generated successfully")
    write-host ("Token will expire on: $tokenExpiry")

    # Validate Workspace ID
    $workspace = Get-PowerBIWorkspace -Name $WorkspaceName
    if (-not $workspace) {
        Write-Host "Workspace '$WorkspaceName' not found. Exiting script."
        exit 1
    }
    $workspaceId = $workspace.Id
    Write-Host "Workspace ID: $workspaceId"

    # List available datasets for debugging
    Write-Host "Available datasets in workspace:"
    Get-PowerBIDataset -WorkspaceId $workspaceId | ForEach-Object { Write-Host "- $($_.Name)" }

    foreach ($item in $reportsList) {
    $name = $item.Name
    $ModelName = $name -replace "_", " "
    $ReportName = $name -replace "_", " " -replace "\.Report$", ""
    $pbipSemanticModelPath = $name  + ".SemanticModel"
    $pbipReportPath = $name  + ".Report"

    Write-Host "Starting the SQL Credential update/refresh with new token for the Report -- $ReportName"

    # Normalize names for comparison
    $normalizedReportName = $ReportName.Trim().ToLower()
    $dataset = Get-PowerBIDataset -WorkspaceId $workspaceId | Where-Object {
        $_.Name.Trim().ToLower() -eq $normalizedReportName
    }
    if (-not $dataset) {
        Write-Host "Dataset not found for report: $ReportName. Skipping..."
        continue
    }

    $datasetId = $dataset.Id
    Write-Output "datasetId: $datasetId"

    # Proceed with datasource retrieval and update
    $datasourceUrl = "groups/$workspaceId/datasets/$datasetId/datasources"
    $datasourcesResult = Invoke-PowerBIRestMethod -Method Get -Url $datasourceUrl | ConvertFrom-Json

    if (-not $datasourcesResult.value) {
        Write-Host "No datasources found for dataset: $ReportName. Skipping..."
        continue
    }

    $datasource = $datasourcesResult.value[0]
    $gatewayId = $datasource.gatewayId
    $datasourceId = $datasource.datasourceId
    $datasourePatchUrl = "gateways/$gatewayId/datasources/$datasourceId"

    $patchBody = @{
        "credentialDetails" = @{
            "credentialType" = "OAuth2"
            "credentials" = "{""credentialData"":[{""name"":""accessToken"",""value"":""$DATABRICKS_TOKEN""}]}"
            "encryptedConnection" = "NotEncrypted"
            "encryptionAlgorithm" = "None"
            "privacyLevel" = "Organizational"
            "useEndUserOAuth2Credentials" = "true"
        }
    }

    $patchBodyJson = ConvertTo-Json -InputObject $patchBody -Depth 6 -Compress

    # Execute PATCH request to set datasource credentials
    $maxRetries = 3
    $retryCount = 0
    $success = $false

    while (-not $success -and $retryCount -lt $maxRetries) {
        try {
            $response = Invoke-PowerBIRestMethod -Method Patch -Url $datasourePatchUrl -Body $patchBodyJson
            $response.value
            $success = $true
            Write-Host "$($response.value) SQL Credential has been updated successfully for the Report -- $ReportName"
        } catch {
            $retryCount++
            Write-Host "Attempt $retryCount failed for $ReportName. Retrying..."
            Start-Sleep -Seconds 5
        }
    }

    if (-not $success) {
        Write-Host "Failed to update datasource credentials after $maxRetries attempts for $ReportName."
        continue
    }

    # Refresh the dataset after updating credentials
    Refresh-Dataset -workspaceId $workspaceId -datasetId $datasetId
}
