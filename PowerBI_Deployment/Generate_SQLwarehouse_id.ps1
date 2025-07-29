param (
    [string] $dbwName,
    [string] $rg,
    [string] $clientId,
    [string] $clientSecret,
    [string] $tenantId,
    [string] $WarehouseName
)

# Enable dynamic install of Azure CLI extensions
az config set extension.use_dynamic_install=yes_without_prompt

# Fetch Databricks Workspace URL
Write-Host "Fetching the Workspace URL for the Databricks Workspace: $dbwName"
#$URL = az databricks workspace show --name $dbwName --resource-group $rg --query "workspaceUrl" -o tsv 2>&1
$URL = az databricks workspace show --name $dbwName --resource-group $rg --query "workspaceUrl" -o tsv 2>$null
#$URL = (az databricks workspace show --name $dbwName --resource-group $rg --query "workspaceUrl" -o tsv) -split "`n" | Where-Object { $_ -match "\.azuredatabricks\.net" }

if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($URL)) {
    Write-Error "Failed to fetch the Databricks workspace URL. Please check if the workspace name and resource group are correct."
    Write-Error "Azure CLI Output: $URL"
    exit 1
}

$DATABRICKS_HOST = $URL
Write-Host "Databricks Host: $DATABRICKS_HOST"

# Generate OAuth Token
Write-Host "Generating the token for Databricks Authentication"
$resp = Invoke-RestMethod -Method Post -Uri "https://login.microsoftonline.com/$tenantId/oauth2/v2.0/token" `
    -ContentType "application/x-www-form-urlencoded" `
    -Body @{
        client_id     = $clientId
        scope         = "2ff814a6-3304-4ab8-85cb-cd0e6f879c1d/.default"
        client_secret = $clientSecret
        grant_type    = "client_credentials"
    } 2>&1

if ($LASTEXITCODE -ne 0 -or -not $resp -or -not $resp.access_token) {
    Write-Error "Failed to generate token. Please verify the client credentials, tenant ID, and network connectivity."
    Write-Error "Response: $resp"
    exit 1
}

$DATABRICKS_TOKEN = $resp.access_token
Write-Host "Token generated successfully"

# Fetch SQL Warehouses
Write-Host "Fetching SQL Warehouse List"
$result = Invoke-RestMethod -Method Get -Uri "https://${DATABRICKS_HOST}/api/2.0/sql/warehouses" `
    -Headers @{ Authorization = "Bearer $DATABRICKS_TOKEN" } 2>$null
    

if ($LASTEXITCODE -ne 0 -or -not $result -or -not $result.warehouses) {
    Write-Error "Failed to retrieve SQL warehouses. Please check the Databricks host and token."
    Write-Error "Response: $result"
    exit 1
}

$sql = $result.warehouses
$warehouse = $sql | Where-Object { $_.name -eq $WarehouseName }

if ($null -eq $warehouse) {
    Write-Error "Warehouse '$WarehouseName' not found."
    exit 1
}

$warehouseId = $warehouse.id
$pServerHostName = $warehouse.odbc_params.hostname
$pHTTPPath = $warehouse.odbc_params.path

Write-Host "Warehouse ID: $warehouseId"
Write-Host "ODBC Hostname: $pServerHostName"
Write-Host "ODBC Path: $pHTTPPath"

# Output variables for Azure DevOps
Write-Host "##vso[task.setvariable variable=warehouseId]$warehouseId"
Write-Host "##vso[task.setvariable variable=odbcHostname]$pServerHostName"
Write-Host "##vso[task.setvariable variable=odbcPath]$pHTTPPath"

