<#
.SYNOPSIS
    Injects failures into the private VNet VMs for SRE Agent to investigate.

.DESCRIPTION
    Simulates application issues in the private network:
    - High memory usage on app-vm
    - Application errors in syslog
    - Simulated database connection timeouts

.PARAMETER ResourceGroup
    Name of the resource group containing the VMs.

.EXAMPLE
    ./inject-failure.ps1 -ResourceGroup "sre-private-vnet-demo"
#>

param(
    [Parameter(Mandatory = $false)]
    [string]$ResourceGroup = "sre-private-vnet-demo"
)

$ErrorActionPreference = "Stop"

Write-Host "============================================" -ForegroundColor Red
Write-Host "  Injecting Failures into Private VNet     " -ForegroundColor Red
Write-Host "============================================" -ForegroundColor Red
Write-Host ""
Write-Host "This will simulate:" -ForegroundColor Yellow
Write-Host "  • High memory usage on app-vm" -ForegroundColor White
Write-Host "  • Application errors logged to syslog" -ForegroundColor White
Write-Host "  • Database connection timeout messages" -ForegroundColor White
Write-Host ""

# Inject failure on app-vm: Memory pressure + application errors
Write-Host "[1/3] Injecting memory pressure on app-vm..." -ForegroundColor Yellow

$appVmScript = @'
#!/bin/bash
# Install stress tool
sudo apt-get update -qq && sudo apt-get install -y -qq stress > /dev/null 2>&1

# Start memory stress in background (500MB for 10 minutes)
nohup stress --vm 1 --vm-bytes 500M --timeout 600 > /dev/null 2>&1 &

# Log application errors to syslog
logger -p user.error -t "payment-app" "ERROR: Connection to database timed out after 30000ms"
sleep 1
logger -p user.error -t "payment-app" "ERROR: Failed to process transaction TX-12345: Connection refused"
sleep 1
logger -p user.error -t "payment-app" "CRITICAL: Circuit breaker OPEN for database connection pool"
sleep 1
logger -p user.error -t "payment-app" "ERROR: Request queue full - dropping incoming requests"
sleep 1
logger -p user.warning -t "payment-app" "WARNING: Memory usage exceeded 80% threshold"
sleep 1
logger -p user.error -t "payment-app" "ERROR: OutOfMemoryError in transaction handler thread"

echo "Failures injected on app-vm"
'@

az vm run-command invoke `
    --resource-group $ResourceGroup `
    --name "app-vm" `
    --command-id RunShellScript `
    --scripts $appVmScript `
    --output none

Write-Host "✓ app-vm: Memory pressure started, error logs generated" -ForegroundColor Green

# Inject failure on db-vm: Simulated connection issues
Write-Host "[2/3] Injecting database issues on db-vm..." -ForegroundColor Yellow

$dbVmScript = @'
#!/bin/bash
# Log database errors
logger -p daemon.error -t "mysql" "ERROR 2003 (HY000): Can't connect to MySQL server on '10.0.1.10' (111)"
sleep 1
logger -p daemon.error -t "mysql" "ERROR: Too many connections"
sleep 1
logger -p daemon.warning -t "mysql" "WARNING: Aborted connection 1523 to db: 'payments'"
sleep 1
logger -p daemon.error -t "mysql" "ERROR: Lock wait timeout exceeded; try restarting transaction"
sleep 1
logger -p daemon.error -t "mysql" "ERROR: Deadlock found when trying to get lock; try restarting transaction"

# Simulate high disk I/O
dd if=/dev/zero of=/tmp/disktest bs=1M count=500 oflag=direct 2>/dev/null &

echo "Failures injected on db-vm"
'@

az vm run-command invoke `
    --resource-group $ResourceGroup `
    --name "db-vm" `
    --command-id RunShellScript `
    --scripts $dbVmScript `
    --output none

Write-Host "✓ db-vm: Database errors logged, I/O pressure started" -ForegroundColor Green

# Inject failure on web-vm: Upstream connection errors
Write-Host "[3/3] Injecting upstream errors on web-vm..." -ForegroundColor Yellow

$webVmScript = @'
#!/bin/bash
# Log nginx errors
logger -p daemon.error -t "nginx" "upstream timed out (110: Connection timed out) while reading response header from upstream"
sleep 1
logger -p daemon.error -t "nginx" "connect() failed (111: Connection refused) while connecting to upstream"
sleep 1
logger -p daemon.warning -t "nginx" "upstream server temporarily disabled while reading response header from upstream"
sleep 1
logger -p daemon.error -t "nginx" "502 Bad Gateway - upstream returned error"
sleep 1
logger -p user.error -t "health-check" "CRITICAL: Health check failed for app-vm:8080 - timeout after 10s"

echo "Failures injected on web-vm"
'@

az vm run-command invoke `
    --resource-group $ResourceGroup `
    --name "web-vm" `
    --command-id RunShellScript `
    --scripts $webVmScript `
    --output none

Write-Host "✓ web-vm: Upstream timeout errors logged" -ForegroundColor Green

Write-Host ""
Write-Host "============================================" -ForegroundColor Red
Write-Host "  Failures Injected Successfully!          " -ForegroundColor Red
Write-Host "============================================" -ForegroundColor Red
Write-Host ""
Write-Host "Summary of issues created:" -ForegroundColor Yellow
Write-Host ""
Write-Host "  web-vm:" -ForegroundColor Cyan
Write-Host "    • nginx upstream timeout errors" -ForegroundColor White
Write-Host "    • 502 Bad Gateway responses" -ForegroundColor White
Write-Host ""
Write-Host "  app-vm:" -ForegroundColor Cyan
Write-Host "    • High memory usage (500MB stress test)" -ForegroundColor White
Write-Host "    • Database connection timeout errors" -ForegroundColor White
Write-Host "    • OutOfMemoryError exceptions" -ForegroundColor White
Write-Host "    • Circuit breaker OPEN state" -ForegroundColor White
Write-Host ""
Write-Host "  db-vm:" -ForegroundColor Cyan
Write-Host "    • MySQL connection errors" -ForegroundColor White
Write-Host "    • Lock wait timeouts and deadlocks" -ForegroundColor White
Write-Host "    • High disk I/O" -ForegroundColor White
Write-Host ""
Write-Host "⏳ Wait 2-3 minutes for logs to appear in Log Analytics." -ForegroundColor Yellow
Write-Host ""
Write-Host "Now open Azure SRE Agent and ask:" -ForegroundColor Cyan
Write-Host ""
Write-Host '  "I have issues in my private network. Can you check the' -ForegroundColor White
Write-Host '   logs from app-vm and db-vm? The VMs have no public IPs' -ForegroundColor White
Write-Host '   but logs should be in Log Analytics."' -ForegroundColor White
Write-Host ""
Write-Host "Or try these queries:" -ForegroundColor Cyan
Write-Host '  "Show me error logs from the last hour for my private VNet VMs"' -ForegroundColor White
Write-Host '  "What is causing the database connection timeouts?"' -ForegroundColor White
Write-Host '  "Correlate errors across web-vm, app-vm, and db-vm"' -ForegroundColor White
Write-Host ""
Write-Host "To fix the issue:" -ForegroundColor Gray
Write-Host "  ./fix-issue.ps1 -ResourceGroup $ResourceGroup" -ForegroundColor Gray
