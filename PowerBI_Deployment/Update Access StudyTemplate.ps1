param (

    [string] $file,
    [string] $clientId,
	[string] $clientSecret,
	[string] $tenantId,
    [string] $ENV,
    [string] $ChangeNumber

)

# Install PowerBi Module 

Install-Module -Name MicrosoftPowerBIMgmt -Force -AllowClobber -Scope CurrentUser
Update-Module -Name MicrosoftPowerBIMgmt

# Create Connetion to PowerBi Using Service Prinipal

$secret = ConvertTo-SecureString -String $clientSecret -AsPlainText -Force
write-host (" Generating the token for Power BI workspace Authentication")
$Credential = New-Object -TypeName "System.Management.Automation.PSCredential" -ArgumentList $clientId, $secret
write-host (" Token for PowerBI Authentication generated successfully")
write-host (" Trying to Authenticate to PowerBI workspace")
Connect-PowerBIServiceAccount -Tenant $tenantId -ServicePrincipal -Credential $Credential
write-host (" Authentication to PowerBI workspace is successfull")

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
    
$csv = import-csv $file | Where-Object{$_.ChangeNumber -eq $ChangeNumber}
foreach ($item in $csv) {
$WorkspaceName = $item.WorkspaceName
$WorkspaceID = $item.WorkspaceID
$userPrincipalName = $item.Display_Name
$ObjectID = $item.ObjectID
$PrincipalType = $item.PrincipalType
$AccessRight = $item.AccessRight

# Get the target workspace (adjust the workspace name)
$workspace = Get-PowerBIWorkspace -Name "$WorkspaceName" -Scope Individual

# Check if the user already exists in the workspace
             
if (-not ($workspace.Users | Where-Object { $_.UserPrincipalName -eq $userPrincipalName })) {
    # Add the user to the workspace
    Add-PowerBIWorkspaceUser -Scope Individual -Id $WorkspaceID -Identifier $ObjectID -PrincipalType $PrincipalType -AccessRight $AccessRight
    Write-Host "Added user $userPrincipalName to the workspace."
} else {
    Write-Host "User $userPrincipalName already exists in the workspace. Skipping."
# Disconnect from Power BI service
Disconnect-PowerBIServiceAccount
}

#Add-PowerBIWorkspaceUser -Scope Individual -Id $WorkspaceID -Identifier $ObjectID -PrincipalType $PrincipalType -AccessRight $AccessRight

# Add-PowerBIWorkspaceUser -Scope Individual -Id $WorkspaceID -Identifier $ObjectID -PrincipalType $PrincipalType -AccessRight $AccessRight

}