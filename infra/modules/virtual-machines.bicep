/*
  Virtual Machines Module
  
  Creates VMs in a private subnet with:
  - No public IP addresses
  - Azure Monitor Agent installed
  - Data Collection Rule association
*/

@description('Location for VMs')
param location string

@description('Tags to apply')
param tags object = {}

@description('Resource token for unique naming')
param resourceToken string

@description('Subnet ID for VMs')
param subnetId string

@description('Admin username for VMs')
param adminUsername string = 'azureuser'

@description('Log Analytics workspace resource ID')
param logAnalyticsWorkspaceId string

@description('Data Collection Rule resource ID')
param dataCollectionRuleId string

// VM configurations
var vmConfigs = [
  {
    name: 'web-vm'
    role: 'Web Server'
    size: 'Standard_B2s'
  }
  {
    name: 'app-vm'
    role: 'Application Server'
    size: 'Standard_B2s'
  }
  {
    name: 'db-vm'
    role: 'Database Server'
    size: 'Standard_B2s'
  }
]

// =====================================================================
// Network Interfaces (no public IPs!)
// =====================================================================

resource nics 'Microsoft.Network/networkInterfaces@2024-01-01' = [for vm in vmConfigs: {
  name: '${vm.name}-nic'
  location: location
  tags: union(tags, {
    role: vm.role
  })
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          subnet: {
            id: subnetId
          }
          privateIPAllocationMethod: 'Dynamic'
          // NO public IP - this is intentional for private network demo
        }
      }
    ]
  }
}]

// =====================================================================
// Virtual Machines
// =====================================================================

resource virtualMachines 'Microsoft.Compute/virtualMachines@2024-03-01' = [for (vm, i) in vmConfigs: {
  name: vm.name
  location: location
  tags: union(tags, {
    role: vm.role
    environment: 'demo'
  })
  identity: {
    type: 'SystemAssigned'  // Required for Azure Monitor Agent
  }
  properties: {
    hardwareProfile: {
      vmSize: vm.size
    }
    osProfile: {
      computerName: vm.name
      adminUsername: adminUsername
      linuxConfiguration: {
        disablePasswordAuthentication: true
        ssh: {
          publicKeys: [
            {
              path: '/home/${adminUsername}/.ssh/authorized_keys'
              // Generate SSH key during deployment
              keyData: 'ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQC7... generated-by-azd'
            }
          ]
        }
      }
    }
    storageProfile: {
      imageReference: {
        publisher: 'Canonical'
        offer: '0001-com-ubuntu-server-jammy'
        sku: '22_04-lts-gen2'
        version: 'latest'
      }
      osDisk: {
        createOption: 'FromImage'
        managedDisk: {
          storageAccountType: 'Standard_LRS'
        }
        deleteOption: 'Delete'
      }
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: nics[i].id
          properties: {
            deleteOption: 'Delete'
          }
        }
      ]
    }
    diagnosticsProfile: {
      bootDiagnostics: {
        enabled: true
      }
    }
  }
}]

// =====================================================================
// Azure Monitor Agent Extension
// =====================================================================

resource amaExtension 'Microsoft.Compute/virtualMachines/extensions@2024-03-01' = [for (vm, i) in vmConfigs: {
  parent: virtualMachines[i]
  name: 'AzureMonitorLinuxAgent'
  location: location
  properties: {
    publisher: 'Microsoft.Azure.Monitor'
    type: 'AzureMonitorLinuxAgent'
    typeHandlerVersion: '1.0'
    autoUpgradeMinorVersion: true
    enableAutomaticUpgrade: true
  }
}]

// =====================================================================
// Data Collection Rule Association
// =====================================================================

resource dcrAssociation 'Microsoft.Insights/dataCollectionRuleAssociations@2023-03-11' = [for (vm, i) in vmConfigs: {
  name: 'dcr-association-${vm.name}'
  scope: virtualMachines[i]
  properties: {
    dataCollectionRuleId: dataCollectionRuleId
  }
  dependsOn: [
    amaExtension[i]
  ]
}]

// =====================================================================
// Outputs
// =====================================================================

output vmNames array = [for vm in vmConfigs: vm.name]
output vmIds array = [for (vm, i) in vmConfigs: virtualMachines[i].id]
