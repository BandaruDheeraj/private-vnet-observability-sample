<#
.SYNOPSIS
    Fixes the issues by stopping the stress tests and logging recovery.

.PARAMETER ResourceGroup
    Name of the resource group containing the VMs.

.EXAMPLE
    ./fix-issue.ps1 -ResourceGroup "sre-private-vnet-demo"
#>

param(
    [Parameter(Mandatory = $false)]
    [string]$ResourceGroup = "sre-private-vnet-demo"
)

$ErrorActionPreference = "Stop"

Write-Host "============================================" -ForegroundColor Green
Write-Host "  Applying Fix to Private VNet VMs         " -ForegroundColor Green
Write-Host "============================================" -ForegroundColor Green
Write-Host ""

# Fix app-vm
Write-Host "[1/3] Stopping stress test on app-vm..." -ForegroundColor Yellow

$appVmFix = @'
#!/bin/bash
# Stop stress processes
pkill -9 stress 2>/dev/null || true

# Log recovery
logger -p user.info -t "payment-app" "INFO: Memory pressure relieved - killing stress processes"
logger -p user.info -t "payment-app" "INFO: Circuit breaker reset to CLOSED state"
logger -p user.info -t "payment-app" "INFO: Database connection pool reinitialized"
logger -p user.info -t "payment-app" "INFO: Application recovered - processing requests normally"

echo "app-vm recovered"
'@

az vm run-command invoke `
    --resource-group $ResourceGroup `
    --name "app-vm" `
    --command-id RunShellScript `
    --scripts $appVmFix `
    --output none

Write-Host "✓ app-vm: Stress stopped, recovery logged" -ForegroundColor Green

# Fix db-vm
Write-Host "[2/3] Cleaning up db-vm..." -ForegroundColor Yellow

$dbVmFix = @'
#!/bin/bash
# Clean up disk test file
rm -f /tmp/disktest

# Log recovery
logger -p daemon.info -t "mysql" "INFO: Connection pool recovered"
logger -p daemon.info -t "mysql" "INFO: Lock wait resolved - transactions proceeding"
logger -p daemon.info -t "mysql" "INFO: Database accepting connections normally"

echo "db-vm recovered"
'@

az vm run-command invoke `
    --resource-group $ResourceGroup `
    --name "db-vm" `
    --command-id RunShellScript `
    --scripts $dbVmFix `
    --output none

Write-Host "✓ db-vm: Disk cleanup complete, recovery logged" -ForegroundColor Green

# Fix web-vm
Write-Host "[3/3] Logging recovery on web-vm..." -ForegroundColor Yellow

$webVmFix = @'
#!/bin/bash
# Log recovery
logger -p daemon.info -t "nginx" "INFO: Upstream server app-vm:8080 recovered"
logger -p daemon.info -t "nginx" "INFO: All backend servers healthy"
logger -p user.info -t "health-check" "INFO: Health check passed for app-vm:8080"

echo "web-vm recovered"
'@

az vm run-command invoke `
    --resource-group $ResourceGroup `
    --name "web-vm" `
    --command-id RunShellScript `
    --scripts $webVmFix `
    --output none

Write-Host "✓ web-vm: Recovery logged" -ForegroundColor Green

Write-Host ""
Write-Host "============================================" -ForegroundColor Green
Write-Host "  All Issues Fixed!                         " -ForegroundColor Green
Write-Host "============================================" -ForegroundColor Green
Write-Host ""
Write-Host "Recovery actions taken:" -ForegroundColor Cyan
Write-Host "  ✓ Stopped memory stress on app-vm" -ForegroundColor White
Write-Host "  ✓ Reset circuit breaker to CLOSED" -ForegroundColor White
Write-Host "  ✓ Cleaned up disk test on db-vm" -ForegroundColor White
Write-Host "  ✓ Logged recovery events to syslog" -ForegroundColor White
Write-Host ""
Write-Host "You can verify recovery in Azure SRE Agent:" -ForegroundColor Yellow
Write-Host '  "Show me the latest logs from app-vm - has the issue been resolved?"' -ForegroundColor White
