
param (
    [string]$LogFile = ".\setup-log.txt",
    [string]$ModulesPath = ".\modules",
    [switch]$ForceDownload
)

function Write-Log {
    param (
        [string]$Message,
        [string]$Level = "INFO"
    )
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    "$timestamp [$Level] $Message" | Out-File -FilePath $LogFile -Append
}

function Create-ModulesDirectory {
    if (-not (Test-Path $ModulesPath)) {
        New-Item -ItemType Directory -Path $ModulesPath -ErrorAction Stop | Out-Null
        Write-Log "Created modules directory at '$ModulesPath'."
    } else {
        Write-Log "Modules directory already exists at '$ModulesPath'."
    }
}

function Download-ModuleFiles {
    $urls = @(
        "https://raw.githubusercontent.com/microsoft/Analysis-Services/master/pbidevmode/fabricps-pbip/FabricPS-PBIP.psm1",
        "https://raw.githubusercontent.com/microsoft/Analysis-Services/master/pbidevmode/fabricps-pbip/FabricPS-PBIP.psd1"
    )

    foreach ($url in $urls) {
        $fileName = Split-Path $url -Leaf
        $destination = Join-Path $ModulesPath $fileName

        if (-not (Test-Path $destination) -or $ForceDownload) {
            Invoke-WebRequest -Uri $url -OutFile $destination -ErrorAction Stop
            Write-Log "Downloaded $fileName successfully."
        } else {
            Write-Log "$fileName already exists. Skipping download."
        }
    }
}

function Ensure-AzAccountsModule {
    if (-not (Get-Module Az.Accounts -ListAvailable)) {
        Install-Module Az.Accounts -Scope CurrentUser -Force -ErrorAction Stop
        Write-Log "Installed Az.Accounts module."
    } else {
        Write-Log "Az.Accounts module already available."
    }
}

function Import-FabricPSModule {
    Import-Module (Join-Path $ModulesPath "FabricPS-PBIP") -Force -ErrorAction Stop
    Write-Log "Imported FabricPS-PBIP module successfully."
}

# Main Execution
Write-Log "Starting FabricPS setup..."
Create-ModulesDirectory
Download-ModuleFiles
Ensure-AzAccountsModule
Import-FabricPSModule
Write-Log "FabricPS setup completed."
