/*
  Log Analytics Workspace Module
  
  Creates a Log Analytics workspace with:
  - Private-only query access (blocks public queries)
  - Data Collection Rule for VM logs/metrics
  - 30-day retention
*/

@description('Name of the Log Analytics workspace')
param name string

@description('Location for the workspace')
param location string

@description('Tags to apply')
param tags object = {}

@description('Data retention in days')
param retentionInDays int = 30

// =====================================================================
// Log Analytics Workspace
// =====================================================================

resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: retentionInDays
    // CRITICAL: Disable public query access - only Private Link queries allowed
    publicNetworkAccessForIngestion: 'Enabled'  // VMs need to ingest
    publicNetworkAccessForQuery: 'Disabled'      // Block public queries!
    features: {
      enableLogAccessUsingOnlyResourcePermissions: true
    }
  }
}

// =====================================================================
// Data Collection Rule (for Azure Monitor Agent)
// =====================================================================

resource dataCollectionRule 'Microsoft.Insights/dataCollectionRules@2023-03-11' = {
  name: '${name}-dcr'
  location: location
  tags: tags
  properties: {
    dataSources: {
      // Performance counters
      performanceCounters: [
        {
          name: 'perfCounterDataSource'
          streams: ['Microsoft-Perf']
          samplingFrequencyInSeconds: 60
          counterSpecifiers: [
            '\\Processor(_Total)\\% Processor Time'
            '\\Memory\\Available Bytes'
            '\\Memory\\% Used Memory'
            '\\LogicalDisk(_Total)\\% Free Space'
            '\\LogicalDisk(_Total)\\Disk Reads/sec'
            '\\LogicalDisk(_Total)\\Disk Writes/sec'
            '\\Network\\Bytes Total/sec'
          ]
        }
      ]
      // Syslog for Linux VMs
      syslog: [
        {
          name: 'syslogDataSource'
          streams: ['Microsoft-Syslog']
          facilityNames: [
            'auth'
            'authpriv'
            'daemon'
            'kern'
            'syslog'
            'user'
            'local0'
            'local1'
            'local2'
            'local3'
          ]
          logLevels: [
            'Debug'
            'Info'
            'Notice'
            'Warning'
            'Error'
            'Critical'
            'Alert'
            'Emergency'
          ]
        }
      ]
    }
    destinations: {
      logAnalytics: [
        {
          name: 'logAnalyticsDestination'
          workspaceResourceId: workspace.id
        }
      ]
    }
    dataFlows: [
      {
        streams: [
          'Microsoft-Perf'
          'Microsoft-Syslog'
        ]
        destinations: [
          'logAnalyticsDestination'
        ]
      }
    ]
  }
}

// =====================================================================
// Outputs
// =====================================================================

output workspaceId string = workspace.id
output workspaceName string = workspace.name
output workspaceCustomerId string = workspace.properties.customerId
output dataCollectionRuleId string = dataCollectionRule.id
