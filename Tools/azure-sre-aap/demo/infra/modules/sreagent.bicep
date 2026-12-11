@description('Region of the dedicated lab; the agent and its delegated subnet must share it.')
param location string
@description('Allocated full lab identifier.')
param labId string
@description('Required lab tags.')
param tags object
@description('Subnet delegated to Microsoft.App/environments for the agent sandbox.')
param subnetId string
@description('Human operator granted SRE Agent Administrator on this agent only.')
param operatorObjectId string

// Read-only Azure access: the agent investigates and decides; AAP executes approved playbooks.
var readerRoles = [
  'acdd72a7-3385-48ef-bd42-f606fba81ae7' // Reader
  '43d0d8ad-25c7-4714-9337-8ba259a9fe05' // Monitoring Reader
  '73c42c96-874c-492b-b04d-ab87d138a893' // Log Analytics Reader
]
var sreAgentAdministrator = 'e79298df-d852-4c6d-84f9-5d13249d1e55'

resource identity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: 'id-${labId}-sre'
  location: location
  tags: tags
}

resource readerGrants 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for role in readerRoles: {
  name: guid(resourceGroup().id, identity.id, role)
  properties: {
    principalId: identity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', role)
  }
}]

resource agent 'Microsoft.App/agents@2026-07-01' = {
  name: 'sre-${labId}'
  location: location
  tags: tags
  identity: {
    type: 'SystemAssigned,UserAssigned'
    userAssignedIdentities: { '${identity.id}': {} }
  }
  properties: {
    upgradeChannel: 'Stable'
    actionConfiguration: {
      accessLevel: 'Low'
      mode: 'Review'
      identity: identity.id
    }
    knowledgeGraphConfiguration: {
      identity: identity.id
      managedResources: [resourceGroup().id]
    }
    // Set by "Connect an incident platform > Azure Monitor" in sre.azure.com; declared so a redeploy (PUT) keeps it.
    incidentManagementConfiguration: {
      type: 'AzMonitor'
      connectionName: 'azmonitor'
    }
    vnetConfiguration: { subnetResourceId: subnetId }
    sandboxConfiguration: {
      egress: {
        mode: 'AzureVNet'
        // Off: MCP traffic stays on the VNet path, so the private zone resolves mcp.lab.contoso.example to 10.42.2.5.
        allowHttpMcpServerNetworkAccess: false
        allowedHosts: []
        allowedRegistries: []
        allowedCodeRepositories: []
      }
    }
  }
  dependsOn: [readerGrants]
}

resource operatorAdmin 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(agent.id, operatorObjectId, sreAgentAdministrator)
  scope: agent
  properties: {
    principalId: operatorObjectId
    principalType: 'User'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', sreAgentAdministrator)
  }
}

output agentName string = agent.name
output agentId string = agent.id
output identityPrincipalId string = identity.properties.principalId
