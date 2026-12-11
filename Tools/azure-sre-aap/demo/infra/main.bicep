targetScope = 'subscription'

@description('Azure region. Recheck exact SKU availability before deployment.')
@allowed(['spaincentral', 'belgiumcentral', 'swedencentral'])
param location string = 'swedencentral'

@description('The allocated lab identifier. Keep this identity when rebuilding this lab.')
@minLength(3)
@maxLength(31)
param labId string

@description('Non-personal team label used for ownership checks.')
param ownerTag string

@description('Bastion HTTPS source: the Internet service tag (owner-approved) or one public IPv4 /32.')
param presenterCidr string

@description('Principal object ID of the human operator in this tenant, not the SRE Agent.')
param operatorObjectId string

@description('Unique installation generation. Retain for updates; a separate installation uses a new generation.')
@minLength(6)
@maxLength(16)
param generation string

@description('Non-secret Windows local administrator name.')
param adminUsername string = 'laboperator'

@secure()
@minLength(14)
@description('Entered at runtime. Never write the password in Git or a parameter file.')
param adminPassword string

@description('Exact Windows image version captured during initialization for repeatable builds.')
param windowsImageVersion string

@description('Exact RHEL 9 Gen2 image version for the AAP and MCP hosts, pinned for repeatable builds.')
param rhelImageVersion string

@description('OpenSSH ed25519 public key for the AAP and MCP hosts.')
param aapSshPublicKey string

@secure()
@description('Matching private key, stored only as a Key Vault secret. Empty leaves an existing secret untouched.')
param aapSshPrivateKey string = ''

@description('Operator-controlled public DNS zone, delegated from its parent DNS provider.')
param labDnsZone string

var tags = {
  Environment: 'Lab'
  ManagedBy: 'LabAgent'
  Owner: ownerTag
  Project: 'aap-sre-demo'
  LabId: labId
  Scenario: 'shared'
  Generation: generation
}
var regionAbbreviations = {
  spaincentral: 'spc'
  belgiumcentral: 'bec'
  swedencentral: 'swc'
}

resource lab 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: 'rg-${labId}-${regionAbbreviations[location]}'
  location: location
  tags: tags
}

module foundation './modules/foundation.bicep' = {
  name: '${labId}-foundation'
  scope: lab
  params: {
    location: location
    labId: labId
    tags: tags
    presenterCidr: presenterCidr
    operatorObjectId: operatorObjectId
    generation: generation
    adminUsername: adminUsername
    adminPassword: adminPassword
    windowsImageVersion: windowsImageVersion
  }
}

module aap './modules/aap.bicep' = {
  name: '${labId}-aap'
  scope: lab
  params: {
    location: location
    labId: labId
    tags: tags
    subnetId: foundation.outputs.aapSubnetId
    hubId: foundation.outputs.hubId
    dnsZoneName: labDnsZone
    vaultName: foundation.outputs.keyVaultName
    rhelImageVersion: rhelImageVersion
    sshPublicKey: aapSshPublicKey
    sshPrivateKey: aapSshPrivateKey
  }
}

module sreAgent './modules/sreagent.bicep' = {
  name: '${labId}-sre-agent'
  scope: lab
  params: {
    location: location
    labId: labId
    tags: tags
    subnetId: foundation.outputs.sreSubnetId
    operatorObjectId: operatorObjectId
  }
}

module monitoring './modules/monitoring.bicep' = {
  name: '${labId}-monitoring'
  scope: lab
  params: {
    location: location
    labId: labId
    tags: tags
  }
}

// Scenario A. Depends on the AAP module, which owns the private lab DNS zone.
module web './modules/web.bicep' = {
  name: '${labId}-web'
  scope: lab
  params: {
    location: location
    labId: labId
    tags: tags
    subnetId: foundation.outputs.webSubnetId
    dnsZoneName: labDnsZone
    rhelImageVersion: rhelImageVersion
    sshPublicKey: aapSshPublicKey
    syslogRuleId: monitoring.outputs.syslogRuleId
  }
  dependsOn: [aap]
}

// Scenario B. Same DNS dependency as the web tier.
module orders './modules/orders.bicep' = {
  name: '${labId}-orders'
  scope: lab
  params: {
    location: location
    labId: labId
    tags: tags
    subnetId: foundation.outputs.ordersSubnetId
    dnsZoneName: labDnsZone
    rhelImageVersion: rhelImageVersion
    sshPublicKey: aapSshPublicKey
    syslogRuleId: monitoring.outputs.syslogRuleId
    perfRuleId: monitoring.outputs.perfRuleId
    workspaceId: monitoring.outputs.workspaceId
  }
  dependsOn: [aap]
}

output resourceGroupName string = lab.name
output bastionId string = foundation.outputs.bastionId
output jumpboxId string = foundation.outputs.jumpboxId
output jumpboxPrivateIp string = foundation.outputs.jumpboxPrivateIp
output keyVaultUri string = foundation.outputs.keyVaultUri
output aapPrivateIp string = aap.outputs.aapPrivateIp
output mcpPrivateIp string = aap.outputs.mcpPrivateIp
output aapAdminUsername string = aap.outputs.adminUsername
output aapFqdn string = aap.outputs.aapFqdn
output mcpFqdn string = aap.outputs.mcpFqdn
output labDnsNameServers array = aap.outputs.publicZoneNameServers
output sreAgentName string = sreAgent.outputs.agentName
output workspaceName string = monitoring.outputs.workspaceName
output storefrontFqdn string = web.outputs.storefrontFqdn
output storefrontIp string = web.outputs.storefrontIp
output webHostFqdns array = web.outputs.webHostFqdns
output storefrontAlertName string = web.outputs.alertName
output ordersFqdn string = orders.outputs.ordersFqdn
output ordersLogMount string = orders.outputs.logMount
output ordersAlertName string = orders.outputs.alertName
