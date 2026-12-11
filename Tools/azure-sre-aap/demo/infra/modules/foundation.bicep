@description('Region of the dedicated lab.')
param location string
@description('Allocated full lab identifier.')
param labId string
@description('Lab ownership and scenario tags.')
param tags object
@description('Bastion HTTPS source: the Internet service tag (owner-approved) or one public IPv4 /32.')
param presenterCidr string
@description('Human operator principal ID for vault secret administration.')
param operatorObjectId string
@description('Rebuild generation used in the constrained global vault name.')
param generation string
@description('Jumpbox local administrator name.')
param adminUsername string
@secure()
@description('Runtime-only jumpbox password.')
param adminPassword string
@description('Pinned Windows Server image version.')
param windowsImageVersion string

var bastionPrefix = '10.42.0.0/26'
var jumpPrefix = '10.42.1.0/27'
var privateEndpointPrefix = '10.42.4.0/27'
var aapPrefix = '10.42.2.0/27'
var srePrefix = '10.42.3.0/27'
var webPrefix = '10.42.5.0/27'
var ordersPrefix = '10.42.6.0/27'
// Static addresses assigned in aap.bicep and web.bicep; a test fails if they drift apart.
var mcpPrivateIp = '10.42.2.5'
var storefrontIp = '10.42.5.10'
var hubName = 'vnet-${labId}-hub'
var jumpName = 'vm-${labId}-jump'
var vaultName = 'kv-sre-${uniqueString(resourceGroup().id, generation)}'

resource bastionNsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: 'nsg-${labId}-bastion'
  location: location
  tags: tags
  properties: {
    securityRules: [
      {
        name: 'PresenterHttps'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: presenterCidr
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '443'
        }
      }
      {
        name: 'GatewayManager'
        properties: {
          priority: 110
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: 'GatewayManager'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '443'
        }
      }
      {
        name: 'HealthProbe'
        properties: {
          priority: 120
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: 'AzureLoadBalancer'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '443'
        }
      }
      {
        name: 'BastionInternalInbound'
        properties: {
          priority: 130
          direction: 'Inbound'
          access: 'Allow'
          protocol: '*'
          sourceAddressPrefix: 'VirtualNetwork'
          sourcePortRange: '*'
          destinationAddressPrefix: 'VirtualNetwork'
          destinationPortRanges: [
            '8080'
            '5701'
          ]
        }
      }
      {
        name: 'TargetVm'
        properties: {
          priority: 100
          direction: 'Outbound'
          access: 'Allow'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: 'VirtualNetwork'
          destinationPortRanges: [
            '22'
            '3389'
          ]
        }
      }
      {
        name: 'PlatformHttps'
        properties: {
          priority: 110
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: 'AzureCloud'
          destinationPortRange: '443'
        }
      }
      {
        name: 'BastionInternalOutbound'
        properties: {
          priority: 120
          direction: 'Outbound'
          access: 'Allow'
          protocol: '*'
          sourceAddressPrefix: 'VirtualNetwork'
          sourcePortRange: '*'
          destinationAddressPrefix: 'VirtualNetwork'
          destinationPortRanges: [
            '8080'
            '5701'
          ]
        }
      }
      {
        name: 'CertificateValidation'
        properties: {
          priority: 130
          direction: 'Outbound'
          access: 'Allow'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: 'Internet'
          destinationPortRange: '80'
        }
      }
      {
        name: 'DenyOtherInbound'
        properties: {
          priority: 4000
          direction: 'Inbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
        }
      }
      {
        name: 'DenyOtherOutbound'
        properties: {
          priority: 4000
          direction: 'Outbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
        }
      }
    ]
  }
}

resource jumpNsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: 'nsg-${labId}-jump'
  location: location
  tags: tags
  properties: {
    securityRules: [
      {
        name: 'RdpFromBastionOnly'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: bastionPrefix
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '3389'
        }
      }
      {
        name: 'PrivateAdministration'
        properties: {
          priority: 100
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: 'VirtualNetwork'
          destinationPortRanges: [
            '22'
            '80'
            '443'
            '8448'
          ]
        }
      }
      {
        name: 'BrowserAndUpdates'
        properties: {
          priority: 110
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: 'Internet'
          destinationPortRanges: [
            '80'
            '443'
          ]
        }
      }
      {
        name: 'AzureDns'
        properties: {
          priority: 120
          direction: 'Outbound'
          access: 'Allow'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '168.63.129.16'
          destinationPortRange: '53'
        }
      }
      {
        name: 'WindowsActivation'
        properties: {
          priority: 130
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: 'AzureCloud'
          destinationPortRange: '1688'
        }
      }
      {
        name: 'TimeSynchronization'
        properties: {
          priority: 140
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Udp'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: 'Internet'
          destinationPortRange: '123'
        }
      }
      {
        name: 'DenyOtherInbound'
        properties: {
          priority: 4000
          direction: 'Inbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
        }
      }
      {
        name: 'DenyOtherOutbound'
        properties: {
          priority: 4000
          direction: 'Outbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
        }
      }
    ]
  }
}

resource aapNsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: 'nsg-${labId}-aap'
  location: location
  tags: tags
  properties: {
    securityRules: [
      {
        name: 'AdminFromJumpbox'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: jumpPrefix
          sourcePortRange: '*'
          destinationAddressPrefix: aapPrefix
          destinationPortRanges: [
            '22'
            '443'
            '8448'
          ]
        }
      }
      {
        // Installer SSH to the MCP node and MCP calls to the platform gateway.
        name: 'AapIntraSubnet'
        properties: {
          priority: 110
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: aapPrefix
          sourcePortRange: '*'
          destinationAddressPrefix: aapPrefix
          destinationPortRanges: [
            '22'
            '443'
            '8448'
          ]
        }
      }
      {
        // The SRE Agent sandbox reaches only the MCP endpoint; it never reaches the AAP gateway or SSH.
        name: 'McpFromSreAgent'
        properties: {
          priority: 120
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: srePrefix
          sourcePortRange: '*'
          destinationAddressPrefix: mcpPrivateIp
          destinationPortRange: '8448'
        }
      }
      {
        // SSH to managed hosts in future scenario spokes; gateway/MCP inside the subnet.
        name: 'PrivateAutomation'
        properties: {
          priority: 100
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: aapPrefix
          sourcePortRange: '*'
          destinationAddressPrefix: 'VirtualNetwork'
          destinationPortRanges: [
            '22'
            '443'
            '8448'
          ]
        }
      }
      {
        // RHUI repositories, Red Hat subscription/registry endpoints and Azure APIs.
        name: 'RhelUpdatesAndRedHat'
        properties: {
          priority: 110
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: aapPrefix
          sourcePortRange: '*'
          destinationAddressPrefix: 'Internet'
          destinationPortRanges: [
            '80'
            '443'
          ]
        }
      }
      {
        name: 'AzureDns'
        properties: {
          priority: 120
          direction: 'Outbound'
          access: 'Allow'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '168.63.129.16'
          destinationPortRange: '53'
        }
      }
      {
        name: 'TimeSynchronization'
        properties: {
          priority: 130
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Udp'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: 'Internet'
          destinationPortRange: '123'
        }
      }
      {
        name: 'DenyOtherInbound'
        properties: {
          priority: 4000
          direction: 'Inbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
        }
      }
      {
        name: 'DenyOtherOutbound'
        properties: {
          priority: 4000
          direction: 'Outbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
        }
      }
    ]
  }
}

// Delegated subnet for the SRE Agent sandbox (Azure VNet egress mode). The platform creates no NICs here.
resource sreNsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: 'nsg-${labId}-sre-agent'
  location: location
  tags: tags
  properties: {
    securityRules: [
      {
        name: 'SreIntraSubnetInbound'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: '*'
          sourceAddressPrefix: srePrefix
          sourcePortRange: '*'
          destinationAddressPrefix: srePrefix
          destinationPortRange: '*'
        }
      }
      {
        name: 'AzureLoadBalancer'
        properties: {
          priority: 110
          direction: 'Inbound'
          access: 'Allow'
          protocol: '*'
          sourceAddressPrefix: 'AzureLoadBalancer'
          sourcePortRange: '*'
          destinationAddressPrefix: srePrefix
          destinationPortRange: '*'
        }
      }
      {
        name: 'SreIntraSubnetOutbound'
        properties: {
          priority: 100
          direction: 'Outbound'
          access: 'Allow'
          protocol: '*'
          sourceAddressPrefix: srePrefix
          sourcePortRange: '*'
          destinationAddressPrefix: srePrefix
          destinationPortRange: '*'
        }
      }
      {
        name: 'AapMcpOnly'
        properties: {
          priority: 110
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: srePrefix
          sourcePortRange: '*'
          destinationAddressPrefix: mcpPrivateIp
          destinationPortRange: '8448'
        }
      }
      {
        name: 'AzureDns'
        properties: {
          priority: 120
          direction: 'Outbound'
          access: 'Allow'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '168.63.129.16'
          destinationPortRange: '53'
        }
      }
      {
        // Read-only customer-view check of the storefront load balancer during verification.
        name: 'StorefrontHttp'
        properties: {
          priority: 125
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: srePrefix
          sourcePortRange: '*'
          destinationAddressPrefix: storefrontIp
          destinationPortRange: '80'
        }
      }
      {
        // Azure APIs (ARM, Log Analytics) the agent queries through the VNet path, egressing via the NAT gateway.
        name: 'PublicHttps'
        properties: {
          priority: 130
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: srePrefix
          sourcePortRange: '*'
          destinationAddressPrefix: 'Internet'
          destinationPortRange: '443'
        }
      }
      {
        name: 'DenyOtherInbound'
        properties: {
          priority: 4000
          direction: 'Inbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
        }
      }
      {
        name: 'DenyOtherOutbound'
        properties: {
          priority: 4000
          direction: 'Outbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
        }
      }
    ]
  }
}

// Scenario A web tier: HTTP only from the load balancer probe, the jumpbox and the agent's read-only check; SSH only from AAP and the jumpbox.
resource webNsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: 'nsg-${labId}-web'
  location: location
  tags: union(tags, { Scenario: 'web' })
  properties: {
    securityRules: [
      {
        name: 'LoadBalancerProbe'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: 'AzureLoadBalancer'
          sourcePortRange: '*'
          destinationAddressPrefix: webPrefix
          destinationPortRange: '80'
        }
      }
      {
        name: 'HttpFromJumpboxAndAgent'
        properties: {
          priority: 110
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefixes: [
            jumpPrefix
            srePrefix
          ]
          sourcePortRange: '*'
          destinationAddressPrefix: webPrefix
          destinationPortRange: '80'
        }
      }
      {
        name: 'SshFromAapAndJumpbox'
        properties: {
          priority: 120
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefixes: [
            aapPrefix
            jumpPrefix
          ]
          sourcePortRange: '*'
          destinationAddressPrefix: webPrefix
          destinationPortRange: '22'
        }
      }
      {
        // RHUI repositories and the Azure Monitor Agent endpoints, through the NAT gateway.
        name: 'RhelUpdatesAndAzureMonitor'
        properties: {
          priority: 100
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: webPrefix
          sourcePortRange: '*'
          destinationAddressPrefix: 'Internet'
          destinationPortRanges: [
            '80'
            '443'
          ]
        }
      }
      {
        name: 'AzureDns'
        properties: {
          priority: 110
          direction: 'Outbound'
          access: 'Allow'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '168.63.129.16'
          destinationPortRange: '53'
        }
      }
      {
        name: 'TimeSynchronization'
        properties: {
          priority: 120
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Udp'
          sourceAddressPrefix: webPrefix
          sourcePortRange: '*'
          destinationAddressPrefix: 'Internet'
          destinationPortRange: '123'
        }
      }
      {
        name: 'DenyOtherInbound'
        properties: {
          priority: 4000
          direction: 'Inbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
        }
      }
      {
        name: 'DenyOtherOutbound'
        properties: {
          priority: 4000
          direction: 'Outbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
        }
      }
    ]
  }
}

// Scenario B orders host: no inbound application traffic; SSH only from AAP and the jumpbox.
resource ordersNsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: 'nsg-${labId}-orders'
  location: location
  tags: union(tags, { Scenario: 'disk' })
  properties: {
    securityRules: [
      {
        name: 'SshFromAapAndJumpbox'
        properties: {
          priority: 120
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefixes: [
            aapPrefix
            jumpPrefix
          ]
          sourcePortRange: '*'
          destinationAddressPrefix: ordersPrefix
          destinationPortRange: '22'
        }
      }
      {
        // RHUI repositories and the Azure Monitor Agent endpoints, through the NAT gateway.
        name: 'RhelUpdatesAndAzureMonitor'
        properties: {
          priority: 100
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: ordersPrefix
          sourcePortRange: '*'
          destinationAddressPrefix: 'Internet'
          destinationPortRanges: [
            '80'
            '443'
          ]
        }
      }
      {
        name: 'AzureDns'
        properties: {
          priority: 110
          direction: 'Outbound'
          access: 'Allow'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '168.63.129.16'
          destinationPortRange: '53'
        }
      }
      {
        name: 'TimeSynchronization'
        properties: {
          priority: 120
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Udp'
          sourceAddressPrefix: ordersPrefix
          sourcePortRange: '*'
          destinationAddressPrefix: 'Internet'
          destinationPortRange: '123'
        }
      }
      {
        name: 'DenyOtherInbound'
        properties: {
          priority: 4000
          direction: 'Inbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
        }
      }
      {
        name: 'DenyOtherOutbound'
        properties: {
          priority: 4000
          direction: 'Outbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
        }
      }
    ]
  }
}

// Tenant governance attaches this exact NSG to subnets without one; declaring it keeps the IaC and the policy in agreement.
// Private endpoint network policies are disabled, so the default rules do not filter endpoint traffic.
resource privateEndpointNsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: '${hubName}-snet-private-endpoints-nsg-${location}'
  location: location
  tags: tags
  properties: {
    securityRules: []
  }
}

resource bastionPip 'Microsoft.Network/publicIPAddresses@2024-05-01' = {
  name: 'pip-${labId}-bastion'
  location: location
  tags: tags
  sku: { name: 'Standard' }
  properties: {
    publicIPAllocationMethod: 'Static'
    publicIPAddressVersion: 'IPv4'
  }
}

resource natPip 'Microsoft.Network/publicIPAddresses@2024-05-01' = {
  name: 'pip-${labId}-egress'
  location: location
  tags: tags
  sku: { name: 'Standard' }
  properties: {
    publicIPAllocationMethod: 'Static'
    publicIPAddressVersion: 'IPv4'
  }
}

resource nat 'Microsoft.Network/natGateways@2024-05-01' = {
  name: 'ng-${labId}-hub'
  location: location
  tags: tags
  sku: { name: 'Standard' }
  properties: {
    idleTimeoutInMinutes: 4
    publicIpAddresses: [{ id: natPip.id }]
  }
}

resource hub 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: hubName
  location: location
  tags: tags
  properties: {
    addressSpace: { addressPrefixes: ['10.42.0.0/16'] }
    subnets: [
      {
        name: 'AzureBastionSubnet'
        properties: {
          addressPrefix: bastionPrefix
          networkSecurityGroup: { id: bastionNsg.id }
        }
      }
      {
        name: 'snet-jump'
        properties: {
          addressPrefix: jumpPrefix
          defaultOutboundAccess: false
          networkSecurityGroup: { id: jumpNsg.id }
          natGateway: { id: nat.id }
        }
      }
      {
        name: 'snet-private-endpoints'
        properties: {
          addressPrefix: privateEndpointPrefix
          defaultOutboundAccess: false
          networkSecurityGroup: { id: privateEndpointNsg.id }
          privateEndpointNetworkPolicies: 'Disabled'
        }
      }
      {
        name: 'snet-aap'
        properties: {
          addressPrefix: aapPrefix
          defaultOutboundAccess: false
          networkSecurityGroup: { id: aapNsg.id }
          natGateway: { id: nat.id }
        }
      }
      {
        name: 'snet-sre-agent'
        properties: {
          addressPrefix: srePrefix
          defaultOutboundAccess: false
          networkSecurityGroup: { id: sreNsg.id }
          natGateway: { id: nat.id }
          delegations: [
            {
              name: 'sre-agent'
              properties: { serviceName: 'Microsoft.App/environments' }
            }
          ]
        }
      }
      {
        name: 'snet-web'
        properties: {
          addressPrefix: webPrefix
          defaultOutboundAccess: false
          networkSecurityGroup: { id: webNsg.id }
          natGateway: { id: nat.id }
        }
      }
      {
        name: 'snet-orders'
        properties: {
          addressPrefix: ordersPrefix
          defaultOutboundAccess: false
          networkSecurityGroup: { id: ordersNsg.id }
          natGateway: { id: nat.id }
        }
      }
    ]
  }
}

resource bastion 'Microsoft.Network/bastionHosts@2024-05-01' = {
  name: 'bas-${labId}'
  location: location
  tags: tags
  sku: { name: 'Basic' }
  properties: {
    disableCopyPaste: false
    enableFileCopy: false
    enableIpConnect: false
    enableShareableLink: false
    enableTunneling: false
    ipConfigurations: [
      {
        name: 'bastion'
        properties: {
          publicIPAddress: { id: bastionPip.id }
          subnet: { id: '${hub.id}/subnets/AzureBastionSubnet' }
        }
      }
    ]
  }
}

resource nic 'Microsoft.Network/networkInterfaces@2024-05-01' = {
  name: 'nic-${labId}-jump'
  location: location
  tags: tags
  properties: {
    enableIPForwarding: false
    ipConfigurations: [
      {
        name: 'private'
        properties: {
          privateIPAllocationMethod: 'Static'
          privateIPAddress: '10.42.1.4'
          subnet: { id: '${hub.id}/subnets/snet-jump' }
        }
      }
    ]
  }
}

resource jump 'Microsoft.Compute/virtualMachines@2024-07-01' = {
  // checkov:skip=CKV_AZURE_178:Windows Server uses Bastion RDP; this Linux SSH rule has no OS filter.
  name: jumpName
  location: location
  tags: tags
  identity: { type: 'SystemAssigned' }
  properties: {
    hardwareProfile: { vmSize: 'Standard_D2s_v5' }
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
        publisher: 'MicrosoftWindowsServer'
        offer: 'WindowsServer'
        sku: '2022-datacenter-azure-edition'
        version: windowsImageVersion
      }
      osDisk: {
        osType: 'Windows'
        name: 'osdisk-${labId}-jump'
        createOption: 'FromImage'
        caching: 'ReadWrite'
        deleteOption: 'Delete'
        // Standard HDD by owner decision: tenant cost automation converts stopped VMs' disks to it nightly.
        managedDisk: { storageAccountType: 'Standard_LRS' }
      }
    }
    osProfile: {
      allowExtensionOperations: false
      computerName: 'srelab-jump'
      adminUsername: adminUsername
      adminPassword: adminPassword
      windowsConfiguration: {
        provisionVMAgent: true
        enableAutomaticUpdates: true
        patchSettings: {
          patchMode: 'AutomaticByOS'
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

resource osDisk 'Microsoft.Compute/disks@2024-03-02' existing = {
  name: 'osdisk-${labId}-jump'
}

resource osDiskTags 'Microsoft.Resources/tags@2021-04-01' = {
  name: 'default'
  scope: osDisk
  properties: { tags: tags }
  dependsOn: [jump]
}

resource vault 'Microsoft.KeyVault/vaults@2023-07-01' = {
  name: vaultName
  location: location
  tags: tags
  properties: {
    tenantId: tenant().tenantId
    sku: { family: 'A', name: 'standard' }
    enableRbacAuthorization: true
    enableSoftDelete: true
    softDeleteRetentionInDays: 7
    enablePurgeProtection: true
    publicNetworkAccess: 'Disabled'
    networkAcls: { bypass: 'None', defaultAction: 'Deny' }
  }
}

resource secretsOfficer 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(vault.id, operatorObjectId, 'secrets-officer')
  scope: vault
  properties: {
    principalId: operatorObjectId
    principalType: 'User'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'b86a8fe4-44ce-4948-aee5-eccb2c155cd7')
  }
}

resource vaultDns 'Microsoft.Network/privateDnsZones@2020-06-01' = {
  name: 'privatelink.vaultcore.azure.net'
  location: 'global'
  tags: tags
}

resource dnsLink 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2020-06-01' = {
  parent: vaultDns
  name: 'link-${labId}-hub'
  location: 'global'
  tags: tags
  properties: {
    registrationEnabled: false
    virtualNetwork: { id: hub.id }
  }
}

resource vaultEndpoint 'Microsoft.Network/privateEndpoints@2024-05-01' = {
  name: 'pep-${labId}-vault'
  location: location
  tags: tags
  properties: {
    customNetworkInterfaceName: 'nic-${labId}-vault'
    subnet: { id: '${hub.id}/subnets/snet-private-endpoints' }
    privateLinkServiceConnections: [{
      name: 'vault'
      properties: {
        privateLinkServiceId: vault.id
        groupIds: ['vault']
      }
    }]
  }
}

resource endpointNic 'Microsoft.Network/networkInterfaces@2024-05-01' existing = {
  name: 'nic-${labId}-vault'
}

resource endpointNicTags 'Microsoft.Resources/tags@2021-04-01' = {
  name: 'default'
  scope: endpointNic
  properties: { tags: tags }
  dependsOn: [vaultEndpoint]
}

resource vaultDnsGroup 'Microsoft.Network/privateEndpoints/privateDnsZoneGroups@2024-05-01' = {
  parent: vaultEndpoint
  name: 'default'
  properties: {
    privateDnsZoneConfigs: [{
      name: 'vault'
      properties: { privateDnsZoneId: vaultDns.id }
    }]
  }
}

output bastionId string = bastion.id
output jumpboxId string = jump.id
output jumpboxPrivateIp string = nic.properties.ipConfigurations[0].properties.privateIPAddress
output keyVaultUri string = vault.properties.vaultUri
output keyVaultName string = vault.name
output hubId string = hub.id
output aapSubnetId string = '${hub.id}/subnets/snet-aap'
output sreSubnetId string = '${hub.id}/subnets/snet-sre-agent'
output webSubnetId string = '${hub.id}/subnets/snet-web'
output ordersSubnetId string = '${hub.id}/subnets/snet-orders'
