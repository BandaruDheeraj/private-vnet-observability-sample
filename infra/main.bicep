/*
  Private VNet Observability - Main Bicep Template
  
  Deploys a complete environment demonstrating how Azure SRE Agent can investigate
  resources in private VNets using an MCP server that queries Private Link-protected
  Log Analytics workspaces.

  Architecture:
  ┌─────────────────────────────────────────────────────────────────────┐
  │                        Virtual Network (10.0.0.0/16)                 │
  │  ┌─────────────────────────────────────────────────────────────────┐ │
  │  │ Workload Subnet (10.0.1.0/24)                                   │ │
  │  │   ┌─────────┐  ┌─────────┐  ┌─────────┐                         │ │
  │  │   │ web-vm  │  │ app-vm  │  │ db-vm   │  (No public IPs)        │ │
  │  │   │ AMA     │  │ AMA     │  │ AMA     │                         │ │
  │  │   └────┬────┘  └────┬────┘  └────┬────┘                         │ │
  │  └────────┼────────────┼────────────┼──────────────────────────────┘ │
  │           └────────────┼────────────┘                               │
  │  ┌─────────────────────┼───────────────────────────────────────────┐ │
  │  │ Container Apps Subnet (10.0.3.0/23)                             │ │
  │  │   ┌──────────────────────┐                                      │ │
  │  │   │ Log Analytics MCP    │◄────── Azure SRE Agent (external)    │ │
  │  │   │ Server               │        via HTTPS                     │ │
  │  │   └──────────┬───────────┘                                      │ │
  │  └──────────────┼──────────────────────────────────────────────────┘ │
  │  ┌──────────────┼──────────────────────────────────────────────────┐ │
  │  │ Private Endpoint Subnet (10.0.2.0/24)                           │ │
  │  │   ┌──────────▼───────────┐                                      │ │
  │  │   │ Private Endpoint     │                                      │ │
  │  │   │ (Azure Monitor)      │                                      │ │
  │  │   └──────────┬───────────┘                                      │ │
  │  └──────────────┼──────────────────────────────────────────────────┘ │
  └─────────────────┼───────────────────────────────────────────────────┘
                    │
                    ▼
  ┌─────────────────────────────────────────────────────────────────────┐
  │ Log Analytics Workspace                                             │
  │ (publicNetworkAccessForQuery: Disabled)                             │
  │ (Azure Monitor Private Link Scope - queryAccessMode: PrivateOnly)   │
  └─────────────────────────────────────────────────────────────────────┘
*/

targetScope = 'subscription'

// =====================================================================
// Parameters
// =====================================================================

@minLength(1)
@maxLength(64)
@description('Name of the environment (used in resource naming)')
param environmentName string

@minLength(1)
@description('Primary location for all resources')
param location string

@description('Tags to apply to all resources')
param tags object = {}

@description('Admin username for VMs')
param vmAdminUsername string = 'azureuser'

@description('API key for MCP server authentication. Leave empty to generate one.')
@secure()
param mcpApiKey string = ''

// =====================================================================
// Variables
// =====================================================================

// Abbreviations for resource naming
var abbrs = loadJsonContent('./abbreviations.json')

// Resource token for unique naming
var resourceToken = toLower(uniqueString(subscription().id, environmentName, location))

// Resource group name
var resourceGroupName = '${abbrs.resourcesResourceGroups}${environmentName}'

// Generate API key if not provided
var generatedApiKey = 'mcp-${uniqueString(subscription().id, environmentName, 'apikey')}'
var effectiveMcpApiKey = empty(mcpApiKey) ? generatedApiKey : mcpApiKey

// Common tags
var commonTags = union(tags, {
  'azd-env-name': environmentName
  'sample': 'private-vnet-observability'
})

// =====================================================================
// Resource Group
// =====================================================================

resource rg 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: resourceGroupName
  location: location
  tags: commonTags
}

// =====================================================================
// Monitoring Resources
// =====================================================================

// Log Analytics Workspace (with private-only query access)
module logAnalytics './modules/log-analytics.bicep' = {
  name: 'log-analytics'
  scope: rg
  params: {
    name: '${abbrs.operationalInsightsWorkspaces}${resourceToken}'
    location: location
    tags: commonTags
  }
}

// =====================================================================
// Networking Resources
// =====================================================================

// Virtual Network with subnets
module vnet './modules/vnet.bicep' = {
  name: 'vnet'
  scope: rg
  params: {
    name: '${abbrs.networkVirtualNetworks}${resourceToken}'
    location: location
    tags: commonTags
    addressPrefix: '10.0.0.0/16'
  }
}

// Azure Monitor Private Link Scope
module privateLink './modules/private-link.bicep' = {
  name: 'private-link'
  scope: rg
  params: {
    name: '${abbrs.insightsPrivateLinkScopes}${resourceToken}'
    location: location
    tags: commonTags
    workspaceId: logAnalytics.outputs.workspaceId
    workspaceName: logAnalytics.outputs.workspaceName
    vnetId: vnet.outputs.vnetId
    privateEndpointSubnetId: vnet.outputs.privateEndpointSubnetId
  }
}

// =====================================================================
// Compute Resources (VMs with no public IPs)
// =====================================================================

// Virtual Machines
module vms './modules/virtual-machines.bicep' = {
  name: 'virtual-machines'
  scope: rg
  params: {
    location: location
    tags: commonTags
    resourceToken: resourceToken
    subnetId: vnet.outputs.workloadSubnetId
    adminUsername: vmAdminUsername
    logAnalyticsWorkspaceId: logAnalytics.outputs.workspaceId
    dataCollectionRuleId: logAnalytics.outputs.dataCollectionRuleId
  }
}

// =====================================================================
// Container Apps (MCP Server inside VNet)
// =====================================================================

// Container Apps Environment (VNet-integrated)
module containerAppsEnv './modules/container-apps-env.bicep' = {
  name: 'container-apps-env'
  scope: rg
  params: {
    name: '${abbrs.appManagedEnvironments}${resourceToken}'
    location: location
    tags: commonTags
    vnetId: vnet.outputs.vnetId
    infrastructureSubnetId: vnet.outputs.containerAppsSubnetId
    logAnalyticsWorkspaceId: logAnalytics.outputs.workspaceId
    logAnalyticsWorkspaceCustomerId: logAnalytics.outputs.workspaceCustomerId
  }
  dependsOn: [
    privateLink  // Ensure Private Link is ready before MCP server starts
  ]
}

// Log Analytics MCP Server
module mcpServer './modules/mcp-server.bicep' = {
  name: 'mcp-server'
  scope: rg
  params: {
    name: '${abbrs.appContainerApps}mcp-${resourceToken}'
    location: location
    tags: commonTags
    containerAppsEnvironmentId: containerAppsEnv.outputs.environmentId
    containerRegistryName: '${abbrs.containerRegistryRegistries}${resourceToken}'
    logAnalyticsWorkspaceId: logAnalytics.outputs.workspaceId
    logAnalyticsWorkspaceGuid: logAnalytics.outputs.workspaceCustomerId
    mcpApiKey: effectiveMcpApiKey
  }
}

// =====================================================================
// Outputs
// =====================================================================

// Environment outputs
output AZURE_LOCATION string = location
output AZURE_RESOURCE_GROUP string = rg.name

// Log Analytics outputs
output LOG_ANALYTICS_WORKSPACE_NAME string = logAnalytics.outputs.workspaceName
output LOG_ANALYTICS_WORKSPACE_ID string = logAnalytics.outputs.workspaceCustomerId

// MCP Server outputs
output MCP_SERVER_URL string = mcpServer.outputs.mcpServerUrl
output MCP_SERVER_ENDPOINT string = '${mcpServer.outputs.mcpServerUrl}/mcp/'
output MCP_API_KEY string = effectiveMcpApiKey

// VM outputs
output VM_NAMES array = vms.outputs.vmNames

// VNet outputs
output VNET_NAME string = vnet.outputs.vnetName

// Instructions
output NEXT_STEPS string = '''
╔═══════════════════════════════════════════════════════════════════════════╗
║  🎉 Deployment Complete!                                                  ║
╠═══════════════════════════════════════════════════════════════════════════╣
║                                                                           ║
║  Wait 5-10 minutes for logs to start flowing, then:                       ║
║                                                                           ║
║  1. Test the MCP server:                                                  ║
║     curl -H "X-API-Key: ${MCP_API_KEY}" ${MCP_SERVER_ENDPOINT}            ║
║                                                                           ║
║  2. Configure Azure SRE Agent:                                            ║
║     • MCP URL: ${MCP_SERVER_ENDPOINT}                                     ║
║     • Transport: HTTP (Streamable)                                        ║
║     • Auth Header: X-API-Key                                              ║
║                                                                           ║
║  3. Try asking SRE Agent:                                                 ║
║     "Check the health of VMs in my private network"                       ║
║                                                                           ║
║  4. Inject a failure for testing:                                         ║
║     azd hooks run inject-failure                                          ║
║                                                                           ║
╚═══════════════════════════════════════════════════════════════════════════╝
'''
