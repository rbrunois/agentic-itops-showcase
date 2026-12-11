@description('Region of the dedicated lab.')
param location string
@description('Allocated full lab identifier.')
param labId string
@description('Required lab tags.')
param tags object

// Shared telemetry for the scenarios. Entra-only access (no workspace keys); public endpoints by owner decision.
resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: 'log-${labId}'
  location: location
  tags: tags
  properties: {
    sku: { name: 'PerGB2018' }
    retentionInDays: 30
    workspaceCapping: { dailyQuotaGb: 1 }
    publicNetworkAccessForIngestion: 'Enabled'
    publicNetworkAccessForQuery: 'Enabled'
    features: { disableLocalAuth: true }
  }
}

// Syslog from the scenario hosts: nginx errors (local7), SELinux denials via the audit syslog plugin (user),
// firewalld rejects (kern) and service events (daemon).
resource syslogRule 'Microsoft.Insights/dataCollectionRules@2023-03-11' = {
  name: 'dcr-${labId}-syslog'
  location: location
  tags: tags
  kind: 'Linux'
  properties: {
    dataSources: {
      syslog: [
        {
          name: 'scenarioSyslog'
          streams: ['Microsoft-Syslog']
          facilityNames: [
            'daemon'
            'kern'
            'local7'
            'user'
          ]
          logLevels: [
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
          name: 'labWorkspace'
          workspaceResourceId: workspace.id
        }
      ]
    }
    dataFlows: [
      {
        streams: ['Microsoft-Syslog']
        destinations: ['labWorkspace']
      }
    ]
  }
}

// Disk usage from the scenario B orders host (Perf table, InstanceName = mount point). 30-second samples keep
// alerting and the agent's growth-rate estimate close to real time; a few MB per day.
resource perfRule 'Microsoft.Insights/dataCollectionRules@2023-03-11' = {
  name: 'dcr-${labId}-perf'
  location: location
  tags: tags
  kind: 'Linux'
  properties: {
    dataSources: {
      performanceCounters: [
        {
          name: 'diskUsage'
          streams: ['Microsoft-Perf']
          samplingFrequencyInSeconds: 30
          counterSpecifiers: [
            'Logical Disk(*)\\% Used Space'
            'Logical Disk(*)\\Free Megabytes'
          ]
        }
      ]
    }
    destinations: {
      logAnalytics: [
        {
          name: 'labWorkspace'
          workspaceResourceId: workspace.id
        }
      ]
    }
    dataFlows: [
      {
        streams: ['Microsoft-Perf']
        destinations: ['labWorkspace']
      }
    ]
  }
}

output workspaceId string = workspace.id
output workspaceName string = workspace.name
output syslogRuleId string = syslogRule.id
output perfRuleId string = perfRule.id
