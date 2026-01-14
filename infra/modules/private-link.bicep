/*
  Azure Monitor Private Link Scope Module
  
  Creates:
  - Azure Monitor Private Link Scope (AMPLS)
  - Links Log Analytics workspace to AMPLS
  - Private Endpoint for Azure Monitor
  - Private DNS zones for Azure Monitor services
*/

@description('Name of the Private Link Scope')
param name string

@description('Location for resources')
param location string

@description('Tags to apply')
param tags object = {}

@description('Log Analytics workspace resource ID')
param workspaceId string

@description('Log Analytics workspace name')
param workspaceName string

@description('VNet resource ID')
param vnetId string

@description('Private Endpoint subnet resource ID')
param privateEndpointSubnetId string

// =====================================================================
// Azure Monitor Private Link Scope
// =====================================================================

resource privateLinkScope 'microsoft.insights/privateLinkScopes@2021-07-01-preview' = {
  name: name
  location: 'global'
  tags: tags
  properties: {
    accessModeSettings: {
      // CRITICAL: PrivateOnly blocks all public queries
      queryAccessMode: 'PrivateOnly'
      ingestionAccessMode: 'Open'  // Allow ingestion from VMs
    }
  }
}

// Link Log Analytics workspace to AMPLS
resource scopedResource 'microsoft.insights/privateLinkScopes/scopedResources@2021-07-01-preview' = {
  parent: privateLinkScope
  name: 'log-analytics-link'
  properties: {
    linkedResourceId: workspaceId
  }
}

// =====================================================================
// Private Endpoint for Azure Monitor
// =====================================================================

resource privateEndpoint 'Microsoft.Network/privateEndpoints@2024-01-01' = {
  name: '${name}-pe'
  location: location
  tags: tags
  properties: {
    subnet: {
      id: privateEndpointSubnetId
    }
    privateLinkServiceConnections: [
      {
        name: 'ampls-connection'
        properties: {
          privateLinkServiceId: privateLinkScope.id
          groupIds: [
            'azuremonitor'
          ]
        }
      }
    ]
  }
}

// =====================================================================
// Private DNS Zones for Azure Monitor
// =====================================================================

// All required DNS zones for Azure Monitor Private Link
var dnsZones = [
  'privatelink.monitor.azure.com'
  'privatelink.oms.opinsights.azure.com'
  'privatelink.ods.opinsights.azure.com'
  'privatelink.agentsvc.azure-automation.net'
  'privatelink.blob.${environment().suffixes.storage}'
]

resource privateDnsZones 'Microsoft.Network/privateDnsZones@2024-06-01' = [for zone in dnsZones: {
  name: zone
  location: 'global'
  tags: tags
}]

// Link DNS zones to VNet
resource dnsZoneLinks 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = [for (zone, i) in dnsZones: {
  parent: privateDnsZones[i]
  name: '${split(zone, '.')[0]}-vnet-link'
  location: 'global'
  tags: tags
  properties: {
    virtualNetwork: {
      id: vnetId
    }
    registrationEnabled: false
  }
}]

// DNS Zone Group for automatic DNS registration
resource dnsZoneGroup 'Microsoft.Network/privateEndpoints/privateDnsZoneGroups@2024-01-01' = {
  parent: privateEndpoint
  name: 'default'
  properties: {
    privateDnsZoneConfigs: [
      {
        name: 'monitor'
        properties: {
          privateDnsZoneId: privateDnsZones[0].id
        }
      }
      {
        name: 'oms'
        properties: {
          privateDnsZoneId: privateDnsZones[1].id
        }
      }
      {
        name: 'ods'
        properties: {
          privateDnsZoneId: privateDnsZones[2].id
        }
      }
      {
        name: 'agentsvc'
        properties: {
          privateDnsZoneId: privateDnsZones[3].id
        }
      }
      {
        name: 'blob'
        properties: {
          privateDnsZoneId: privateDnsZones[4].id
        }
      }
    ]
  }
}

// =====================================================================
// Outputs
// =====================================================================

output privateLinkScopeId string = privateLinkScope.id
output privateEndpointId string = privateEndpoint.id
