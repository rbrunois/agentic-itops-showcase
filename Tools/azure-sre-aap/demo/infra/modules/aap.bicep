@description('Region of the dedicated lab.')
param location string
@description('Allocated full lab identifier.')
param labId string
@description('Lab ownership and scenario tags.')
param tags object
@description('Resource ID of the private AAP subnet.')
param subnetId string
@description('Resource ID of the hub virtual network, for the private DNS link.')
param hubId string
@description('Lab DNS zone delegated from the owner domain: public for ACME TXT only, private for host records.')
param dnsZoneName string
@description('Name of the private lab Key Vault.')
param vaultName string
@description('Pinned RHEL 9 Gen2 image version (LVM layout: grow /home with aap/grow-disks.sh); the AAP 2.7 bundle requires RHEL 9.6 or later.')
param rhelImageVersion string
@description('Linux administrator for the AAP and MCP hosts.')
param adminUsername string = 'aapadmin'
@description('OpenSSH ed25519 public key; password authentication is disabled.')
param sshPublicKey string
@secure()
@description('Matching private key, stored only as a Key Vault secret. Empty leaves an existing secret untouched.')
param sshPrivateKey string = ''
@description('AAP growth topology host: 4 vCPU and 32 GiB for bundled installs.')
param aapVmSize string = 'Standard_E4s_v5'
@description('Dedicated MCP server host: Red Hat requires 4 vCPU, 16 GB and 40 GB disk.')
param mcpVmSize string = 'Standard_D4s_v5'

var hosts = [
  {
    role: 'aap'
    computerName: 'aap01'
    dnsName: 'aap'
    size: aapVmSize
    privateIp: '10.42.2.4'
    osDiskGb: 128
  }
  {
    role: 'mcp'
    computerName: 'mcp01'
    dnsName: 'mcp'
    size: mcpVmSize
    privateIp: '10.42.2.5'
    osDiskGb: 64
  }
]

resource nics 'Microsoft.Network/networkInterfaces@2024-05-01' = [for h in hosts: {
  name: 'nic-${labId}-${h.role}'
  location: location
  tags: tags
  properties: {
    enableIPForwarding: false
    ipConfigurations: [
      {
        name: 'private'
        properties: {
          privateIPAllocationMethod: 'Static'
          privateIPAddress: h.privateIp
          subnet: { id: subnetId }
        }
      }
    ]
  }
}]

resource vms 'Microsoft.Compute/virtualMachines@2024-07-01' = [for (h, i) in hosts: {
  name: 'vm-${labId}-${h.role}'
  location: location
  tags: tags
  // Only the AAP host needs an identity: it issues the lab certificate through the public DNS zone.
  identity: h.role == 'aap' ? { type: 'SystemAssigned' } : { type: 'None' }
  properties: {
    hardwareProfile: { vmSize: h.size }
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
        diskSizeGB: h.osDiskGb
        // Standard HDD by owner decision: tenant cost automation converts stopped VMs' disks to it nightly.
        managedDisk: { storageAccountType: 'Standard_LRS' }
      }
    }
    osProfile: {
      allowExtensionOperations: false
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

resource osDisks 'Microsoft.Compute/disks@2024-03-02' existing = [for h in hosts: {
  name: 'osdisk-${labId}-${h.role}'
}]

resource osDiskTags 'Microsoft.Resources/tags@2021-04-01' = [for (h, i) in hosts: {
  name: 'default'
  scope: osDisks[i]
  properties: { tags: tags }
  dependsOn: [vms]
}]

// Public zone exists only for Let's Encrypt DNS-01 TXT records; it holds no host records.
resource publicZone 'Microsoft.Network/dnsZones@2018-05-01' = {
  name: dnsZoneName
  location: 'global'
  tags: tags
  properties: { zoneType: 'Public' }
}

// Zone-scoped only: the AAP host can write challenge records in this lab zone and nothing else.
resource acmeDnsWriter 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(publicZone.id, vms[0].id, 'dns-zone-contributor')
  scope: publicZone
  properties: {
    principalId: vms[0].identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'befefa01-2a29-4197-83a8-272ff33ce314')
  }
}

resource privateZone 'Microsoft.Network/privateDnsZones@2020-06-01' = {
  name: dnsZoneName
  location: 'global'
  tags: tags
}

resource privateZoneLink 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2020-06-01' = {
  parent: privateZone
  name: 'link-${labId}-hub'
  location: 'global'
  tags: tags
  properties: {
    registrationEnabled: false
    virtualNetwork: { id: hubId }
  }
}

resource hostRecords 'Microsoft.Network/privateDnsZones/A@2020-06-01' = [for h in hosts: {
  parent: privateZone
  name: h.dnsName
  properties: {
    ttl: 300
    aRecords: [{ ipv4Address: h.privateIp }]
  }
}]

resource vault 'Microsoft.KeyVault/vaults@2023-07-01' existing = {
  name: vaultName
}

// Control-plane write: works although the vault's data plane is private-only.
resource sshKeySecret 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = if (!empty(sshPrivateKey)) {
  parent: vault
  name: 'aap-ssh-private-key'
  tags: tags
  properties: {
    value: sshPrivateKey
    contentType: 'application/x-openssh-key'
    attributes: {
      enabled: true
    }
  }
}

output aapPrivateIp string = nics[0].properties.ipConfigurations[0].properties.privateIPAddress
output mcpPrivateIp string = nics[1].properties.ipConfigurations[0].properties.privateIPAddress
output adminUsername string = adminUsername
output aapFqdn string = '${hosts[0].dnsName}.${dnsZoneName}'
output mcpFqdn string = '${hosts[1].dnsName}.${dnsZoneName}'
output publicZoneNameServers array = publicZone.properties.nameServers
