<#
.SYNOPSIS
    Cleans up all resources created by the Private VNet Observability sample.

.PARAMETER ResourceGroup
    Name of the resource group to delete.

.EXAMPLE
    ./cleanup.ps1 -ResourceGroup "sre-private-vnet-demo"
#>

param(
    [Parameter(Mandatory = $false)]
    [string]$ResourceGroup = "sre-private-vnet-demo"
)

Write-Host "============================================" -ForegroundColor Yellow
Write-Host "  Cleanup: Private VNet Resources          " -ForegroundColor Yellow
Write-Host "============================================" -ForegroundColor Yellow
Write-Host ""
Write-Host "This will delete the entire resource group: $ResourceGroup" -ForegroundColor Red
Write-Host ""
Write-Host "Resources to be deleted:" -ForegroundColor Yellow
Write-Host "  • Virtual Network and subnets" -ForegroundColor White
Write-Host "  • 3 Virtual Machines (web-vm, app-vm, db-vm)" -ForegroundColor White
Write-Host "  • Log Analytics workspace" -ForegroundColor White
Write-Host "  • Private Link Scope and Endpoint" -ForegroundColor White
Write-Host "  • Private DNS zones" -ForegroundColor White
Write-Host "  • Network Security Group" -ForegroundColor White
Write-Host "  • Data Collection Rules" -ForegroundColor White
Write-Host ""

$confirm = Read-Host "Are you sure you want to delete all these resources? (yes/no)"
if ($confirm -ne "yes") {
    Write-Host "Cleanup cancelled." -ForegroundColor Yellow
    exit 0
}

Write-Host ""
Write-Host "Deleting resource group (this may take several minutes)..." -ForegroundColor Yellow

az group delete `
    --name $ResourceGroup `
    --yes `
    --no-wait

Write-Host ""
Write-Host "✓ Resource group deletion initiated: $ResourceGroup" -ForegroundColor Green
Write-Host ""
Write-Host "The deletion is running in the background." -ForegroundColor Gray
Write-Host "This typically takes 5-10 minutes for all resources to be removed." -ForegroundColor Gray
Write-Host ""
Write-Host "Check status with: az group exists --name $ResourceGroup" -ForegroundColor Gray
Write-Host ""
Write-Host "============================================" -ForegroundColor Green
Write-Host "  Cleanup Initiated!                        " -ForegroundColor Green
Write-Host "============================================" -ForegroundColor Green
