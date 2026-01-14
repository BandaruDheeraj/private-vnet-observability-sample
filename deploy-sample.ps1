<#
.SYNOPSIS
    Deploys a private VNet environment with Log Analytics Private Link for SRE Agent demo.

.DESCRIPTION
    Creates a complete private network environment with:
    - VNet with workload and private endpoint subnets
    - 3 VMs (web, app, db) with no public IPs
    - Log Analytics workspace
    - Private Link connection to Log Analytics
    - Azure Monitor Agent with Data Collection Rules

.PARAMETER ResourceGroup
    Name of the resource group to create.

.PARAMETER Location
    Azure region for deployment.

.PARAMETER VNetName
    Name of the virtual network.

.EXAMPLE
    ./deploy-sample.ps1 -ResourceGroup "sre-private-vnet-demo" -Location "eastus"
#>

param(
    [Parameter(Mandatory = $false)]
    [string]$ResourceGroup = "sre-private-vnet-demo",
    
    [Parameter(Mandatory = $false)]
    [string]$Location = "eastus",
    
    [Parameter(Mandatory = $false)]
    [string]$VNetName = "private-workload-vnet",
    
    [Parameter(Mandatory = $false)]
    [string]$WorkspaceName = "sre-demo-logs"
)

$ErrorActionPreference = "Stop"

Write-Host "============================================" -ForegroundColor Cyan
Write-Host "  Private VNet Observability - Deployment  " -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "This deployment creates:" -ForegroundColor White
Write-Host "  • Private VNet with no public IPs" -ForegroundColor Gray
Write-Host "  • 3 VMs (web, app, db tier)" -ForegroundColor Gray
Write-Host "  • Log Analytics with Private Link" -ForegroundColor Gray
Write-Host "  • Azure Monitor Agent on all VMs" -ForegroundColor Gray
Write-Host ""

# Check prerequisites
Write-Host "Checking prerequisites..." -ForegroundColor Yellow

$account = az account show --output json 2>$null | ConvertFrom-Json
if (-not $account) {
    Write-Host "Not logged in to Azure. Running 'az login'..." -ForegroundColor Yellow
    az login
    $account = az account show --output json | ConvertFrom-Json
}
Write-Host "✓ Logged in as: $($account.user.name)" -ForegroundColor Green
Write-Host "  Subscription: $($account.name)" -ForegroundColor Gray

Write-Host ""
Write-Host "Deployment Configuration:" -ForegroundColor Cyan
Write-Host "  Resource Group:    $ResourceGroup" -ForegroundColor White
Write-Host "  Location:          $Location" -ForegroundColor White
Write-Host "  VNet Name:         $VNetName" -ForegroundColor White
Write-Host "  Log Analytics:     $WorkspaceName" -ForegroundColor White
Write-Host ""

$confirm = Read-Host "Proceed with deployment? This will take ~20 minutes. (y/n)"
if ($confirm -ne "y" -and $confirm -ne "Y") {
    Write-Host "Deployment cancelled." -ForegroundColor Yellow
    exit 0
}

$startTime = Get-Date
Write-Host ""

# Step 1: Create Resource Group
Write-Host "[1/10] Creating resource group..." -ForegroundColor Yellow
az group create --name $ResourceGroup --location $Location --output none
Write-Host "✓ Resource group created: $ResourceGroup" -ForegroundColor Green

# Step 2: Create Log Analytics Workspace
Write-Host "[2/10] Creating Log Analytics workspace..." -ForegroundColor Yellow
az monitor log-analytics workspace create `
    --resource-group $ResourceGroup `
    --workspace-name $WorkspaceName `
    --location $Location `
    --output none

$workspaceId = az monitor log-analytics workspace show `
    --resource-group $ResourceGroup `
    --workspace-name $WorkspaceName `
    --query id -o tsv

$workspaceResourceId = $workspaceId
Write-Host "✓ Log Analytics workspace created" -ForegroundColor Green

# Step 3: Create Virtual Network
Write-Host "[3/10] Creating virtual network with subnets..." -ForegroundColor Yellow
az network vnet create `
    --resource-group $ResourceGroup `
    --name $VNetName `
    --address-prefix "10.0.0.0/16" `
    --subnet-name "workload-subnet" `
    --subnet-prefix "10.0.1.0/24" `
    --output none

# Create private endpoint subnet
az network vnet subnet create `
    --resource-group $ResourceGroup `
    --vnet-name $VNetName `
    --name "private-endpoint-subnet" `
    --address-prefix "10.0.2.0/24" `
    --output none

# Disable private endpoint network policies
az network vnet subnet update `
    --resource-group $ResourceGroup `
    --vnet-name $VNetName `
    --name "private-endpoint-subnet" `
    --private-endpoint-network-policies Disabled `
    --output none

Write-Host "✓ VNet created with workload and private endpoint subnets" -ForegroundColor Green

# Step 4: Create Private Link Scope for Azure Monitor
Write-Host "[4/10] Creating Azure Monitor Private Link Scope..." -ForegroundColor Yellow
az monitor private-link-scope create `
    --name "sre-demo-ampls" `
    --resource-group $ResourceGroup `
    --output none

# Link Log Analytics to Private Link Scope
az monitor private-link-scope scoped-resource create `
    --name "log-analytics-link" `
    --resource-group $ResourceGroup `
    --scope-name "sre-demo-ampls" `
    --linked-resource $workspaceResourceId `
    --output none

Write-Host "✓ Private Link Scope created and linked to Log Analytics" -ForegroundColor Green

# Step 5: Create Private Endpoint
Write-Host "[5/10] Creating Private Endpoint for Log Analytics..." -ForegroundColor Yellow
$amplsId = az monitor private-link-scope show `
    --name "sre-demo-ampls" `
    --resource-group $ResourceGroup `
    --query id -o tsv

az network private-endpoint create `
    --name "log-analytics-pe" `
    --resource-group $ResourceGroup `
    --vnet-name $VNetName `
    --subnet "private-endpoint-subnet" `
    --private-connection-resource-id $amplsId `
    --group-id "azuremonitor" `
    --connection-name "ampls-connection" `
    --output none

Write-Host "✓ Private Endpoint created" -ForegroundColor Green

# Step 6: Create Private DNS Zones
Write-Host "[6/10] Creating Private DNS zones..." -ForegroundColor Yellow
$dnsZones = @(
    "privatelink.monitor.azure.com",
    "privatelink.oms.opinsights.azure.com",
    "privatelink.ods.opinsights.azure.com",
    "privatelink.agentsvc.azure-automation.net"
)

foreach ($zone in $dnsZones) {
    az network private-dns zone create `
        --resource-group $ResourceGroup `
        --name $zone `
        --output none 2>$null
    
    az network private-dns link vnet create `
        --resource-group $ResourceGroup `
        --zone-name $zone `
        --name "${VNetName}-link" `
        --virtual-network $VNetName `
        --registration-enabled false `
        --output none 2>$null
}

# Create DNS zone group for auto-registration
az network private-endpoint dns-zone-group create `
    --resource-group $ResourceGroup `
    --endpoint-name "log-analytics-pe" `
    --name "default" `
    --private-dns-zone "privatelink.monitor.azure.com" `
    --zone-name "monitor" `
    --output none 2>$null

Write-Host "✓ Private DNS zones configured" -ForegroundColor Green

# Step 7: Create Network Security Group
Write-Host "[7/10] Creating Network Security Group..." -ForegroundColor Yellow
az network nsg create `
    --resource-group $ResourceGroup `
    --name "workload-nsg" `
    --output none

# Allow internal traffic
az network nsg rule create `
    --resource-group $ResourceGroup `
    --nsg-name "workload-nsg" `
    --name "AllowVNetInbound" `
    --priority 100 `
    --direction Inbound `
    --access Allow `
    --protocol "*" `
    --source-address-prefixes "VirtualNetwork" `
    --destination-address-prefixes "VirtualNetwork" `
    --destination-port-ranges "*" `
    --output none

# Associate NSG with subnet
az network vnet subnet update `
    --resource-group $ResourceGroup `
    --vnet-name $VNetName `
    --name "workload-subnet" `
    --network-security-group "workload-nsg" `
    --output none

Write-Host "✓ Network Security Group configured" -ForegroundColor Green

# Step 8: Create VMs
Write-Host "[8/10] Creating virtual machines (this takes a few minutes)..." -ForegroundColor Yellow

$vmConfigs = @(
    @{ Name = "web-vm"; Role = "Web Server" },
    @{ Name = "app-vm"; Role = "Application Server" },
    @{ Name = "db-vm"; Role = "Database Server" }
)

foreach ($vm in $vmConfigs) {
    Write-Host "  Creating $($vm.Name)..." -ForegroundColor Gray
    
    az vm create `
        --resource-group $ResourceGroup `
        --name $vm.Name `
        --image Ubuntu2204 `
        --size Standard_B2s `
        --vnet-name $VNetName `
        --subnet "workload-subnet" `
        --public-ip-address "" `
        --nsg "" `
        --admin-username azureuser `
        --generate-ssh-keys `
        --tags "role=$($vm.Role)" "environment=demo" `
        --output none
}

Write-Host "✓ All VMs created (no public IPs)" -ForegroundColor Green

# Step 9: Create Data Collection Rule
Write-Host "[9/10] Creating Data Collection Rule..." -ForegroundColor Yellow

$dcrJson = @"
{
    "location": "$Location",
    "properties": {
        "dataSources": {
            "performanceCounters": [
                {
                    "streams": ["Microsoft-Perf"],
                    "samplingFrequencyInSeconds": 60,
                    "counterSpecifiers": [
                        "\\Processor(_Total)\\% Processor Time",
                        "\\Memory\\Available Bytes",
                        "\\Memory\\% Used Memory",
                        "\\LogicalDisk(_Total)\\% Free Space",
                        "\\LogicalDisk(_Total)\\Disk Reads/sec",
                        "\\LogicalDisk(_Total)\\Disk Writes/sec"
                    ],
                    "name": "perfCounterDataSource"
                }
            ],
            "syslog": [
                {
                    "streams": ["Microsoft-Syslog"],
                    "facilityNames": [
                        "auth", "authpriv", "daemon", "kern", "syslog", "user", "local0"
                    ],
                    "logLevels": ["Debug", "Info", "Notice", "Warning", "Error", "Critical", "Alert", "Emergency"],
                    "name": "syslogDataSource"
                }
            ]
        },
        "destinations": {
            "logAnalytics": [
                {
                    "workspaceResourceId": "$workspaceResourceId",
                    "name": "logAnalyticsDestination"
                }
            ]
        },
        "dataFlows": [
            {
                "streams": ["Microsoft-Perf", "Microsoft-Syslog"],
                "destinations": ["logAnalyticsDestination"]
            }
        ]
    }
}
"@

$dcrJson | Out-File -FilePath "dcr-config.json" -Encoding utf8

az monitor data-collection rule create `
    --resource-group $ResourceGroup `
    --name "sre-demo-dcr" `
    --location $Location `
    --rule-file "dcr-config.json" `
    --output none

Remove-Item "dcr-config.json" -Force

$dcrId = az monitor data-collection rule show `
    --resource-group $ResourceGroup `
    --name "sre-demo-dcr" `
    --query id -o tsv

Write-Host "✓ Data Collection Rule created" -ForegroundColor Green

# Step 10: Install Azure Monitor Agent
Write-Host "[10/10] Installing Azure Monitor Agent on VMs..." -ForegroundColor Yellow

foreach ($vm in $vmConfigs) {
    Write-Host "  Installing AMA on $($vm.Name)..." -ForegroundColor Gray
    
    # Install AMA extension
    az vm extension set `
        --resource-group $ResourceGroup `
        --vm-name $vm.Name `
        --name AzureMonitorLinuxAgent `
        --publisher Microsoft.Azure.Monitor `
        --output none 2>$null
    
    # Get VM resource ID
    $vmId = az vm show `
        --resource-group $ResourceGroup `
        --name $vm.Name `
        --query id -o tsv
    
    # Associate with DCR
    az monitor data-collection rule association create `
        --name "dcr-association-$($vm.Name)" `
        --resource $vmId `
        --rule-id $dcrId `
        --output none 2>$null
}

Write-Host "✓ Azure Monitor Agent installed on all VMs" -ForegroundColor Green

# Calculate duration
$endTime = Get-Date
$duration = $endTime - $startTime

Write-Host ""
Write-Host "============================================" -ForegroundColor Green
Write-Host "  Deployment Complete!                      " -ForegroundColor Green
Write-Host "============================================" -ForegroundColor Green
Write-Host ""
Write-Host "Duration: $($duration.ToString('mm\:ss'))" -ForegroundColor Gray
Write-Host ""
Write-Host "What was created:" -ForegroundColor Cyan
Write-Host "  ✓ VNet: $VNetName (10.0.0.0/16)" -ForegroundColor White
Write-Host "  ✓ 3 VMs: web-vm, app-vm, db-vm (no public IPs)" -ForegroundColor White
Write-Host "  ✓ Log Analytics: $WorkspaceName" -ForegroundColor White
Write-Host "  ✓ Private Link: All logs flow privately" -ForegroundColor White
Write-Host "  ✓ Azure Monitor Agent: Collecting logs & metrics" -ForegroundColor White
Write-Host ""
Write-Host "Architecture:" -ForegroundColor Cyan
Write-Host "  VMs → Azure Monitor Agent → Private Link → Log Analytics" -ForegroundColor Gray
Write-Host "                                                    ↓" -ForegroundColor Gray
Write-Host "                                            Azure SRE Agent" -ForegroundColor Gray
Write-Host ""
Write-Host "⏳ Wait 5-10 minutes for logs to start flowing to Log Analytics." -ForegroundColor Yellow
Write-Host ""
Write-Host "Next steps:" -ForegroundColor Cyan
Write-Host "  1. Wait for initial log ingestion (~5-10 minutes)" -ForegroundColor White
Write-Host "  2. Run ./inject-failure.ps1 to create issues" -ForegroundColor White
Write-Host "  3. Open Azure SRE Agent and investigate" -ForegroundColor White
Write-Host ""
Write-Host "Verify logs are flowing:" -ForegroundColor Gray
Write-Host "  az monitor log-analytics query -w $WorkspaceName -g $ResourceGroup --analytics-query 'Heartbeat | take 5'" -ForegroundColor Gray
Write-Host ""
Write-Host "To clean up:" -ForegroundColor Yellow
Write-Host "  ./cleanup.ps1 -ResourceGroup $ResourceGroup" -ForegroundColor Gray
