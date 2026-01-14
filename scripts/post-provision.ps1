<#
.SYNOPSIS
    Post-provision hook for azd - waits for resources to be ready.
#>

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host "  Post-Provision: Waiting for resources    " -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""

# Get environment variables from azd
$resourceGroup = $env:AZURE_RESOURCE_GROUP
$location = $env:AZURE_LOCATION

if (-not $resourceGroup) {
    Write-Host "AZURE_RESOURCE_GROUP not set. Skipping post-provision." -ForegroundColor Yellow
    exit 0
}

Write-Host "Resource Group: $resourceGroup" -ForegroundColor Gray
Write-Host "Location: $location" -ForegroundColor Gray
Write-Host ""

# Wait for VMs to be running
Write-Host "Checking VM status..." -ForegroundColor Yellow
$vmNames = @("web-vm", "app-vm", "db-vm")
$allRunning = $false
$maxAttempts = 30
$attempt = 0

while (-not $allRunning -and $attempt -lt $maxAttempts) {
    $allRunning = $true
    foreach ($vmName in $vmNames) {
        $status = az vm get-instance-view `
            --resource-group $resourceGroup `
            --name $vmName `
            --query "instanceView.statuses[?code=='PowerState/running']" `
            -o tsv 2>$null
        
        if (-not $status) {
            $allRunning = $false
            Write-Host "  $vmName - waiting..." -ForegroundColor Gray
        } else {
            Write-Host "  $vmName - running ✓" -ForegroundColor Green
        }
    }
    
    if (-not $allRunning) {
        $attempt++
        Start-Sleep -Seconds 10
    }
}

if ($allRunning) {
    Write-Host ""
    Write-Host "✓ All VMs are running" -ForegroundColor Green
} else {
    Write-Host ""
    Write-Host "⚠️ Some VMs may still be starting" -ForegroundColor Yellow
}

# Check Azure Monitor Agent status
Write-Host ""
Write-Host "Checking Azure Monitor Agent..." -ForegroundColor Yellow

foreach ($vmName in $vmNames) {
    $extension = az vm extension show `
        --resource-group $resourceGroup `
        --vm-name $vmName `
        --name "AzureMonitorLinuxAgent" `
        --query "provisioningState" `
        -o tsv 2>$null
    
    if ($extension -eq "Succeeded") {
        Write-Host "  $vmName - AMA installed ✓" -ForegroundColor Green
    } else {
        Write-Host "  $vmName - AMA status: $extension" -ForegroundColor Yellow
    }
}

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host "  Infrastructure Ready!                     " -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "⏳ Wait 5-10 minutes for logs to start flowing to Log Analytics." -ForegroundColor Yellow
Write-Host ""
