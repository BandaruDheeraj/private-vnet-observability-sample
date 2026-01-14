/*
  Container Apps Environment Module
  
  Creates a VNet-integrated Container Apps environment for hosting the MCP server.
  The MCP server runs inside the VNet and can query Private Link-protected resources.
*/

@description('Name of the Container Apps environment')
param name string

@description('Location for the environment')
param location string

@description('Tags to apply')
param tags object = {}

@description('VNet resource ID')
param vnetId string

@description('Subnet ID for Container Apps infrastructure')
param infrastructureSubnetId string

@description('Log Analytics workspace resource ID')
param logAnalyticsWorkspaceId string

@description('Log Analytics workspace customer ID')
param logAnalyticsWorkspaceCustomerId string

// Get workspace key using existing resource
resource logAnalyticsWorkspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' existing = {
  name: last(split(logAnalyticsWorkspaceId, '/'))
}

// =====================================================================
// Container Apps Environment (VNet-integrated)
// =====================================================================

resource containerAppsEnvironment 'Microsoft.App/managedEnvironments@2024-03-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    // VNet integration - MCP server runs inside the private network
    vnetConfiguration: {
      infrastructureSubnetId: infrastructureSubnetId
      internal: false  // External ingress for SRE Agent to call the MCP server
    }
    // Use the same Log Analytics for environment logs
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: logAnalyticsWorkspaceCustomerId
        sharedKey: logAnalyticsWorkspace.listKeys().primarySharedKey
      }
    }
    // Zone redundancy for production
    zoneRedundant: false  // Set to true for production
    
    // Workload profiles for flexible compute options
    workloadProfiles: [
      {
        name: 'Consumption'
        workloadProfileType: 'Consumption'
      }
    ]
  }
}

// =====================================================================
// Outputs
// =====================================================================

output environmentId string = containerAppsEnvironment.id
output environmentName string = containerAppsEnvironment.name
output defaultDomain string = containerAppsEnvironment.properties.defaultDomain
output staticIp string = containerAppsEnvironment.properties.staticIp
