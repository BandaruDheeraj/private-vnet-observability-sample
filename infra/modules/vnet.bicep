/*
  Virtual Network Module
  
  Creates a VNet with subnets for:
  - Workload (VMs with no public IPs)
  - Private Endpoints (Azure Monitor Private Link)
  - Container Apps (MCP server)
*/

@description('Name of the virtual network')
param name string

@description('Location for the VNet')
param location string

@description('Tags to apply')
param tags object = {}

@description('Address space for the VNet')
param addressPrefix string = '10.0.0.0/16'

// =====================================================================
// Network Security Group (for workload subnet)
// =====================================================================

resource workloadNsg 'Microsoft.Network/networkSecurityGroups@2024-01-01' = {
  name: '${name}-workload-nsg'
  location: location
  tags: tags
  properties: {
    securityRules: [
      {
        name: 'AllowVNetInbound'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: '*'
          sourceAddressPrefix: 'VirtualNetwork'
          sourcePortRange: '*'
          destinationAddressPrefix: 'VirtualNetwork'
          destinationPortRange: '*'
        }
      }
      {
        name: 'AllowAzureMonitorOutbound'
        properties: {
          priority: 100
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: 'VirtualNetwork'
          sourcePortRange: '*'
          destinationAddressPrefix: 'AzureMonitor'
          destinationPortRange: '443'
        }
      }
      {
        name: 'AllowVNetOutbound'
        properties: {
          priority: 200
          direction: 'Outbound'
          access: 'Allow'
          protocol: '*'
          sourceAddressPrefix: 'VirtualNetwork'
          sourcePortRange: '*'
          destinationAddressPrefix: 'VirtualNetwork'
          destinationPortRange: '*'
        }
      }
    ]
  }
}

// =====================================================================
// Virtual Network
// =====================================================================

resource vnet 'Microsoft.Network/virtualNetworks@2024-01-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [
        addressPrefix
      ]
    }
    subnets: [
      // Workload subnet - VMs with no public IPs
      {
        name: 'workload-subnet'
        properties: {
          addressPrefix: '10.0.1.0/24'
          networkSecurityGroup: {
            id: workloadNsg.id
          }
          privateEndpointNetworkPolicies: 'Enabled'
          privateLinkServiceNetworkPolicies: 'Enabled'
        }
      }
      // Private Endpoint subnet - for Azure Monitor Private Link
      {
        name: 'private-endpoint-subnet'
        properties: {
          addressPrefix: '10.0.2.0/24'
          privateEndpointNetworkPolicies: 'Disabled'  // Required for Private Endpoints
          privateLinkServiceNetworkPolicies: 'Enabled'
        }
      }
      // Container Apps subnet - for MCP server (needs /23 minimum)
      {
        name: 'container-apps-subnet'
        properties: {
          addressPrefix: '10.0.4.0/23'  // /23 required for Container Apps
          privateEndpointNetworkPolicies: 'Enabled'
          privateLinkServiceNetworkPolicies: 'Enabled'
          delegations: [
            {
              name: 'Microsoft.App.environments'
              properties: {
                serviceName: 'Microsoft.App/environments'
              }
            }
          ]
        }
      }
    ]
  }
}

// =====================================================================
// Outputs
// =====================================================================

output vnetId string = vnet.id
output vnetName string = vnet.name
output workloadSubnetId string = vnet.properties.subnets[0].id
output privateEndpointSubnetId string = vnet.properties.subnets[1].id
output containerAppsSubnetId string = vnet.properties.subnets[2].id
