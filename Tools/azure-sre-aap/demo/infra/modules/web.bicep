@description('Region of the dedicated lab.')
param location string
@description('Allocated full lab identifier.')
param labId string
@description('Required lab tags; resources here also carry Scenario=web.')
param tags object
@description('Resource ID of the private web subnet.')
param subnetId string
@description('Existing private lab DNS zone (created by the AAP module).')
param dnsZoneName string
@description('Pinned RHEL 9 Gen2 image version, shared with the AAP hosts.')
param rhelImageVersion string
@description('Linux administrator; the AAP machine credential uses the same key.')
param adminUsername string = 'aapadmin'
@description('OpenSSH ed25519 public key; password authentication is disabled.')
param sshPublicKey string
@description('Syslog data collection rule for the Azure Monitor Agent.')
param syslogRuleId string
@description('Storefront web server size.')
param vmSize string = 'Standard_D2s_v5'

var webTags = union(tags, { Scenario: 'web' })
var storefrontIp = '10.42.5.10'
var hosts = [
  {
    role: 'web1'
    computerName: 'storefront-web-01'
    privateIp: '10.42.5.4'
  }
  {
    role: 'web2'
    computerName: 'storefront-web-02'
    privateIp: '10.42.5.5'
  }
]
var lbName = 'lbi-${labId}-web'
var poolId = resourceId('Microsoft.Network/loadBalancers/backendAddressPools', lbName, 'storefront-web')

resource lb 'Microsoft.Network/loadBalancers@2024-05-01' = {
  name: lbName
  location: location
  tags: webTags
  sku: {
    name: 'Standard'
    tier: 'Regional'
  }
  properties: {
    frontendIPConfigurations: [
      {
        name: 'storefront'
        properties: {
          privateIPAllocationMethod: 'Static'
          privateIPAddress: storefrontIp
          subnet: { id: subnetId }
        }
      }
    ]
    backendAddressPools: [{ name: 'storefront-web' }]
    probes: [
      {
        name: 'health'
        properties: {
          protocol: 'Http'
          port: 80
          requestPath: '/health'
          intervalInSeconds: 5
          probeThreshold: 2
        }
      }
    ]
    loadBalancingRules: [
      {
        name: 'http'
        properties: {
          frontendIPConfiguration: { id: resourceId('Microsoft.Network/loadBalancers/frontendIPConfigurations', lbName, 'storefront') }
          backendAddressPool: { id: poolId }
          probe: { id: resourceId('Microsoft.Network/loadBalancers/probes', lbName, 'health') }
          protocol: 'Tcp'
          frontendPort: 80
          backendPort: 80
          enableFloatingIP: false
          idleTimeoutInMinutes: 4
          disableOutboundSnat: true
        }
      }
    ]
  }
}

resource nics 'Microsoft.Network/networkInterfaces@2024-05-01' = [for h in hosts: {
  name: 'nic-${labId}-${h.role}'
  location: location
  tags: webTags
  properties: {
    enableIPForwarding: false
    ipConfigurations: [
      {
        name: 'private'
        properties: {
          privateIPAllocationMethod: 'Static'
          privateIPAddress: h.privateIp
          subnet: { id: subnetId }
          loadBalancerBackendAddressPools: [{ id: poolId }]
        }
      }
    ]
  }
  dependsOn: [lb]
}]

resource vms 'Microsoft.Compute/virtualMachines@2024-07-01' = [for (h, i) in hosts: {
  // checkov:skip=CKV_AZURE_50:Extensions are allowed on the web tier only, for the Azure Monitor Agent.
  name: 'vm-${labId}-${h.role}'
  location: location
  tags: webTags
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
        name: 'osdisk-${labId}-${h.role}'
        createOption: 'FromImage'
        caching: 'ReadWrite'
        deleteOption: 'Delete'
        diskSizeGB: 64
        managedDisk: { storageAccountType: 'Standard_LRS' }
      }
    }
    osProfile: {
      allowExtensionOperations: true
      computerName: h.computerName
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
        id: nics[i].id
        properties: { deleteOption: 'Delete' }
      }]
    }
    diagnosticsProfile: { bootDiagnostics: { enabled: true } }
  }
}]

resource monitorAgents 'Microsoft.Compute/virtualMachines/extensions@2024-07-01' = [for (h, i) in hosts: {
  parent: vms[i]
  name: 'AzureMonitorLinuxAgent'
  location: location
  tags: webTags
  properties: {
    publisher: 'Microsoft.Azure.Monitor'
    type: 'AzureMonitorLinuxAgent'
    typeHandlerVersion: '1.0'
    autoUpgradeMinorVersion: true
    enableAutomaticUpgrade: true
  }
}]

resource syslogAssociations 'Microsoft.Insights/dataCollectionRuleAssociations@2023-03-11' = [for (h, i) in hosts: {
  name: 'dcra-${labId}-syslog'
  scope: vms[i]
  properties: { dataCollectionRuleId: syslogRuleId }
  dependsOn: [monitorAgents]
}]

resource osDisks 'Microsoft.Compute/disks@2024-03-02' existing = [for h in hosts: {
  name: 'osdisk-${labId}-${h.role}'
}]

resource osDiskTags 'Microsoft.Resources/tags@2021-04-01' = [for (h, i) in hosts: {
  name: 'default'
  scope: osDisks[i]
  properties: { tags: webTags }
  dependsOn: [vms]
}]

resource privateZone 'Microsoft.Network/privateDnsZones@2020-06-01' existing = {
  name: dnsZoneName
}

resource storefrontRecord 'Microsoft.Network/privateDnsZones/A@2020-06-01' = {
  parent: privateZone
  name: 'storefront'
  properties: {
    ttl: 300
    aRecords: [{ ipv4Address: storefrontIp }]
  }
}

resource hostRecords 'Microsoft.Network/privateDnsZones/A@2020-06-01' = [for h in hosts: {
  parent: privateZone
  name: h.computerName
  properties: {
    ttl: 300
    aRecords: [{ ipv4Address: h.privateIp }]
  }
}]

// Fires only when every backend fails its /health probe; one backend down averages 50 and stays silent.
// The rule name is the incident title the SRE Agent response plan matches.
resource allBackendsDown 'Microsoft.Insights/metricAlerts@2018-03-01' = {
  name: 'Contoso Storefront - all backends down'
  location: 'global'
  tags: webTags
  properties: {
    description: 'All Contoso Storefront web servers fail the load balancer /health probe (contoso-sre-aap scenario A).'
    severity: 1
    enabled: true
    scopes: [lb.id]
    evaluationFrequency: 'PT1M'
    windowSize: 'PT1M'
    autoMitigate: true
    criteria: {
      'odata.type': 'Microsoft.Azure.Monitor.SingleResourceMultipleMetricCriteria'
      allOf: [
        {
          criterionType: 'StaticThresholdCriterion'
          name: 'AllBackendsFailHealthProbe'
          metricNamespace: 'Microsoft.Network/loadBalancers'
          metricName: 'DipAvailability'
          operator: 'LessThan'
          threshold: 25
          timeAggregation: 'Average'
        }
      ]
    }
    actions: []
  }
}

output storefrontIp string = storefrontIp
output storefrontFqdn string = 'storefront.${dnsZoneName}'
output webHostFqdns array = [for h in hosts: '${h.computerName}.${dnsZoneName}']
output alertName string = allBackendsDown.name
