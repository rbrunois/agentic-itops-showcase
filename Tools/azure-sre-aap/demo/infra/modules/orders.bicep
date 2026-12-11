@description('Region of the dedicated lab.')
param location string
@description('Allocated full lab identifier.')
param labId string
@description('Required lab tags; resources here also carry Scenario=disk.')
param tags object
@description('Resource ID of the private orders subnet.')
param subnetId string
@description('Existing private lab DNS zone (created by the AAP module).')
param dnsZoneName string
@description('Pinned RHEL 9 Gen2 image version, shared with the other RHEL hosts.')
param rhelImageVersion string
@description('Linux administrator; the AAP machine credential uses the same key.')
param adminUsername string = 'aapadmin'
@description('OpenSSH ed25519 public key; password authentication is disabled.')
param sshPublicKey string
@description('Syslog data collection rule (heartbeat and service events).')
param syslogRuleId string
@description('Disk performance counter data collection rule.')
param perfRuleId string
@description('Shared Log Analytics workspace that receives the disk counters.')
param workspaceId string
@description('Orders server size.')
param vmSize string = 'Standard_D2s_v5'

var ordersTags = union(tags, { Scenario: 'disk' })
var role = 'orders1'
var computerName = 'orders-app-01'
var privateIp = '10.42.6.4'
var logMount = '/var/log/contoso-orders'

resource nic 'Microsoft.Network/networkInterfaces@2024-05-01' = {
  name: 'nic-${labId}-${role}'
  location: location
  tags: ordersTags
  properties: {
    enableIPForwarding: false
    ipConfigurations: [
      {
        name: 'private'
        properties: {
          privateIPAllocationMethod: 'Static'
          privateIPAddress: privateIp
          subnet: { id: subnetId }
        }
      }
    ]
  }
}

resource vm 'Microsoft.Compute/virtualMachines@2024-07-01' = {
  // checkov:skip=CKV_AZURE_50:Extensions are allowed on the scenario hosts only, for the Azure Monitor Agent.
  name: 'vm-${labId}-${role}'
  location: location
  tags: ordersTags
  // The Azure Monitor Agent authenticates with this identity; it holds no Azure role.
  identity: { type: 'SystemAssigned' }
  properties: {
    hardwareProfile: { vmSize: vmSize }
    securityProfile: {
      securityType: 'TrustedLaunch'
      encryptionAtHost: true
      uefiSettings: {
        secureBootEnabled: true
        vTpmEnabled: true
      }
    }
    storageProfile: {
      imageReference: {
        publisher: 'RedHat'
        offer: 'RHEL'
        sku: '9_9-gen2'
        version: rhelImageVersion
      }
      osDisk: {
        osType: 'Linux'
        name: 'osdisk-${labId}-${role}'
        createOption: 'FromImage'
        caching: 'ReadWrite'
        deleteOption: 'Delete'
        diskSizeGB: 64
        managedDisk: { storageAccountType: 'Standard_LRS' }
      }
      // The Orders log volume: small on purpose so the scenario fills it in minutes, and never the OS disk.
      // The AAP baseline formats and mounts it at /var/log/contoso-orders. Standard HDD like every lab disk: tenant
      // automation converts other disk types overnight.
      dataDisks: [
        {
          lun: 0
          name: 'datadisk-${labId}-${role}-logs'
          createOption: 'Empty'
          diskSizeGB: 4
          caching: 'None'
          deleteOption: 'Delete'
          managedDisk: { storageAccountType: 'Standard_LRS' }
        }
      ]
    }
    osProfile: {
      allowExtensionOperations: true
      computerName: computerName
      adminUsername: adminUsername
      linuxConfiguration: {
        disablePasswordAuthentication: true
        provisionVMAgent: true
        ssh: {
          publicKeys: [
            {
              path: '/home/${adminUsername}/.ssh/authorized_keys'
              keyData: sshPublicKey
            }
          ]
        }
        patchSettings: {
          patchMode: 'ImageDefault'
          assessmentMode: 'ImageDefault'
        }
      }
    }
    networkProfile: {
      networkInterfaces: [{
        id: nic.id
        properties: { deleteOption: 'Delete' }
      }]
    }
    diagnosticsProfile: { bootDiagnostics: { enabled: true } }
  }
}

resource monitorAgent 'Microsoft.Compute/virtualMachines/extensions@2024-07-01' = {
  parent: vm
  name: 'AzureMonitorLinuxAgent'
  location: location
  tags: ordersTags
  properties: {
    publisher: 'Microsoft.Azure.Monitor'
    type: 'AzureMonitorLinuxAgent'
    typeHandlerVersion: '1.0'
    autoUpgradeMinorVersion: true
    enableAutomaticUpgrade: true
  }
}

resource syslogAssociation 'Microsoft.Insights/dataCollectionRuleAssociations@2023-03-11' = {
  name: 'dcra-${labId}-syslog'
  scope: vm
  properties: { dataCollectionRuleId: syslogRuleId }
  dependsOn: [monitorAgent]
}

resource perfAssociation 'Microsoft.Insights/dataCollectionRuleAssociations@2023-03-11' = {
  name: 'dcra-${labId}-perf'
  scope: vm
  properties: { dataCollectionRuleId: perfRuleId }
  dependsOn: [monitorAgent]
}

resource osDisk 'Microsoft.Compute/disks@2024-03-02' existing = {
  name: 'osdisk-${labId}-${role}'
}

resource osDiskTags 'Microsoft.Resources/tags@2021-04-01' = {
  name: 'default'
  scope: osDisk
  properties: { tags: ordersTags }
  dependsOn: [vm]
}

resource dataDisk 'Microsoft.Compute/disks@2024-03-02' existing = {
  name: 'datadisk-${labId}-${role}-logs'
}

resource dataDiskTags 'Microsoft.Resources/tags@2021-04-01' = {
  name: 'default'
  scope: dataDisk
  properties: { tags: ordersTags }
  dependsOn: [vm]
}

resource privateZone 'Microsoft.Network/privateDnsZones@2020-06-01' existing = {
  name: dnsZoneName
}

resource hostRecord 'Microsoft.Network/privateDnsZones/A@2020-06-01' = {
  parent: privateZone
  name: computerName
  properties: {
    ttl: 300
    aRecords: [{ ipv4Address: privateIp }]
  }
}

// Latest sample only, so the alert fires on the first sample above 90 % and resolves on the first one below.
// The rule name is the incident title the SRE Agent response plan matches ('%' is not allowed in the name).
resource logVolumeAlert 'Microsoft.Insights/scheduledQueryRules@2023-12-01' = {
  name: 'Contoso Orders - log volume above 90 percent'
  location: location
  tags: ordersTags
  kind: 'LogAlert'
  properties: {
    displayName: 'Contoso Orders - log volume above 90 percent'
    description: 'The Contoso Orders log volume ${logMount} on ${computerName} is more than 90 % used (contoso-sre-aap scenario B).'
    severity: 2
    enabled: true
    scopes: [workspaceId]
    evaluationFrequency: 'PT1M'
    windowSize: 'PT5M'
    autoMitigate: true
    criteria: {
      allOf: [
        {
          query: 'Perf | where Computer == "${computerName}" and ObjectName == "Logical Disk" and CounterName == "% Used Space" and InstanceName == "${logMount}" | summarize arg_max(TimeGenerated, CounterValue) by Computer | project TimeGenerated, Computer, UsedPercent = CounterValue'
          timeAggregation: 'Maximum'
          metricMeasureColumn: 'UsedPercent'
          dimensions: [
            {
              name: 'Computer'
              operator: 'Include'
              values: ['*']
            }
          ]
          operator: 'GreaterThan'
          threshold: 90
          failingPeriods: {
            numberOfEvaluationPeriods: 1
            minFailingPeriodsToAlert: 1
          }
        }
      ]
    }
    actions: {}
  }
  dependsOn: [perfAssociation]
}

output ordersFqdn string = '${computerName}.${dnsZoneName}'
output ordersPrivateIp string = privateIp
output logMount string = logMount
output alertName string = logVolumeAlert.name
