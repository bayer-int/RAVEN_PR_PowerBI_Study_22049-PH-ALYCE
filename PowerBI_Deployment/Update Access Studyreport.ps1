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

function Get-OrCreate-Workspace {
    $envLower = $environment.ToLower()
    $workspaceName = if ($envLower -eq "prod") {
        "RAVEN PR Reporting Study $studyId"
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

$csv = import-csv $file | Where-Object{$_.ChangeNumber -eq $ChangeNumber}
foreach ($item in $csv) {
#$WorkspaceName = $item.WorkspaceName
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