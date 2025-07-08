param (
    [string] $ENV,
    [string] $Organization,
    [string] $Project,
    [string] $studyId,
    [string] $Token = $env:SYSTEM_ACCESSTOKEN
)

$ErrorActionPreference = 'Stop'
$logPath = "./custom_log.txt"
$transcriptPath = "./repo_clone_log.txt"
Start-Transcript -Path $transcriptPath -Append

function Write-Log {
    param (
        [string] $Message,
        [string] $Level = "INFO"
    )
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $formattedMessage = "[$timestamp][$Level] $Message"
    Write-Host $formattedMessage
    Add-Content -Path $logPath -Value $formattedMessage
}

try {
    Write-Log "Starting repository setup..."

    # Validate inputs
    foreach ($param in @("ENV", "Organization", "Project", "studyId")) {
        if (-not (Get-Variable -Name $param).Value) {
            throw "Parameter '$param' is required."
        }
    }

    if (-not $Token -or [string]::IsNullOrWhiteSpace($Token)) {
        throw "SYSTEM_ACCESSTOKEN is missing. Enable 'Allow scripts to access the OAuth token'."
    }

    # Check Git
    Write-Log "Checking Git installation..."
    $gitVersion = git --version
    if ($LASTEXITCODE -ne 0) {
        throw "Git is not installed or not available in PATH."
    }
    Write-Log "Git version: $gitVersion"

    # Authenticate with Azure DevOps
    $base64AuthInfo = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes(":$Token"))
    $uri = "https://dev.azure.com/$Organization/_apis/projects?api-version=7.1-preview.1"
    $response = Invoke-RestMethod -Uri $uri -Headers @{Authorization = "Basic $base64AuthInfo"} -Method Get
    Write-Log "Authenticated with Azure DevOps. Project count: $($response.count)"

    # Find repository
    $ForkedRepoName = "RAVEN_PR_PowerBI_Study_$studyId"
    $repoListUri = "https://dev.azure.com/$Organization/$Project/_apis/git/repositories?api-version=7.1-preview.1"
    Write-Log "Looking for repository '$ForkedRepoName'..."
    $response = Invoke-RestMethod -Uri $repoListUri -Headers @{Authorization = "Basic $base64AuthInfo"} -Method Get
    $matchedRepo = $response.value | Where-Object { $_.name -ieq $ForkedRepoName }

    if (-not $matchedRepo) {
        Write-Log "Repository '$ForkedRepoName' not found in project '$Project'."
        throw
    }

    Write-Log "Found repository: $($matchedRepo.name)"
    $RepoName = $matchedRepo.name
    $RepoURL = $matchedRepo.remoteUrl

    # Clone repository
    Write-Log "Cloning repository from: $RepoURL"
    git -c http.extraheader="AUTHORIZATION: bearer $Token" clone "$RepoURL"
    if ($LASTEXITCODE -ne 0) {
        throw "Git clone failed with exit code $LASTEXITCODE"
    }

    # Change to repo directory
    Set-Location -Path ".\$RepoName"
    $currentDir = Get-Location
    Write-Log "Changed directory to $currentDir"

    # Set working directory for pipeline output
    Write-Host "##vso[task.setvariable variable=WorkingDirectory]$currentDir"

    # Check and checkout branch
    Write-Log "Checking if branch '$ENV' exists..."
    $branchExists = git -c http.extraheader="AUTHORIZATION: bearer $Token" ls-remote --heads origin $ENV
    if (-not $branchExists) {
        throw "Branch '$ENV' does not exist in the remote repository."
    }

    Write-Log "Checking out branch '$ENV'..."
    git checkout $ENV
    if ($LASTEXITCODE -ne 0) {
        throw "Git checkout failed with exit code $LASTEXITCODE"
    }

    Write-Log "Checked out branch: $ENV"
    Get-ChildItem | ForEach-Object { Write-Log "File: $($_.Name)" }

    # Output working directory
    Write-Host "Working directory is: $currentDir"

}
catch {
    Write-Log "An error occurred: $_" -Level "ERROR"
    exit 1
}
finally {
    Write-Log "Script execution completed."
    Stop-Transcript
}
