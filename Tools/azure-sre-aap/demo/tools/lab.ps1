#requires -Version 7.0
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory, Position = 0)]
    [ValidateSet('init', 'prepare-aap', 'build', 'validate', 'plan', 'deploy', 'preflight', 'start', 'stop', 'set-secret')]
    [string]$Action,
    [string]$PresenterCidr,
    [ValidateSet('spaincentral', 'belgiumcentral', 'swedencentral')]
    [string]$Location = 'swedencentral',
    [string]$TenantId,
    [string]$SubscriptionId,
    [string]$LabName = 'contoso-sre-aap',
    [string]$OwnerTag = 'demo-team',
    [string]$DnsZone,
    [switch]$Approve,
    [securestring]$JumpboxPassword,
    [string]$SettingsPath = (Join-Path $PSScriptRoot '..\local.settings.json'),
    [string]$AapKeyPath,
    [ValidatePattern('^[A-Za-z0-9-]{1,127}$')]
    [string]$SecretName,
    [securestring]$SecretValue
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Lab.Common.ps1')
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$settingsFile = [IO.Path]::GetFullPath($SettingsPath)
if ($Action -ne 'init' -and @('Location', 'TenantId', 'SubscriptionId', 'LabName', 'OwnerTag', 'DnsZone').Where({ $PSBoundParameters.ContainsKey($_) }).Count) {
    throw 'Deployment identity, DNS and location are selected only at init. Existing deployments are not retargeted implicitly.'
}

if ($Action -eq 'build') {
    $out = Join-Path $root 'out'
    New-Item -ItemType Directory -Path $out -Force | Out-Null
    & az bicep build --file (Join-Path $root 'infra\main.bicep') --outfile (Join-Path $out 'foundation.json')
    if ($LASTEXITCODE -ne 0) { throw "Bicep build failed (exit $LASTEXITCODE)." }
    Write-Host 'PASS: foundation Bicep compiled. No Azure resource was changed.'
    return
}

$mutating = $Action -in @('deploy', 'start', 'stop', 'set-secret')
if ($mutating -and -not $Approve -and -not $WhatIfPreference) {
    throw "Action '$Action' requires -Approve after review of cost and scope. No Azure changes were attempted."
}
if ($mutating -and $WhatIfPreference) {
    $dryTarget = 'Uninitialized lab (no target resource group inferred)'
    if (Test-Path -LiteralPath $settingsFile) {
        $drySettings = Get-Content -LiteralPath $settingsFile -Raw | ConvertFrom-Json -AsHashtable
        Set-LabConfiguration $drySettings
        Assert-LabSettings $drySettings
        $dryTarget = "rg-$LabId-$($LabRegions[$drySettings.location])"
    }
    [void]$PSCmdlet.ShouldProcess($dryTarget, $Action)
    Write-Host 'Dry run only. No Azure calls, password prompts, or local deletions.'
    return
}

if ($Action -eq 'init') {
    if (Test-Path -LiteralPath $settingsFile) {
        throw 'Local settings already exist. Retain them for updates; use a different settings path and lab name for a separate installation.'
    }
    $settings = @{
        tenantId = $TenantId
        subscriptionId = $SubscriptionId
        labId = $LabName
        ownerTag = $OwnerTag
        labDnsZone = $DnsZone
        location = $Location
    }
    Set-LabConfiguration $settings
    Assert-PresenterCidr $PresenterCidr
    Assert-LabContext
    if (-not $AapKeyPath) { $AapKeyPath = Join-Path $LabSecretDir 'aap-ssh-key.dpapi' }
    if (Invoke-LabAz -Arguments @('group', 'exists', '--name', $LabGroup)) {
        throw 'The target RG already exists. Recover its settings; init must not adopt a live deployment.'
    }
    Assert-FoundationCapacity -Location $Location
    $operatorObjectId = Get-LabOperatorObjectId
    $image = Invoke-LabAz -Arguments @(
        'vm', 'image', 'show', '--location', $Location,
        '--urn', 'MicrosoftWindowsServer:WindowsServer:2022-datacenter-azure-edition:latest'
    )
    $rhelImageVersion = Get-LabRhelImageVersion -Location $Location
    if (-not $PSCmdlet.ShouldProcess($LabGroup, 'Create ignored local settings and a scoped DPAPI-protected SSH key')) { return }
    $settings.presenterCidr = $PresenterCidr
    $settings.operatorObjectId = $operatorObjectId
    $settings.generation = [guid]::NewGuid().ToString('N').Substring(0, 12)
    $settings.windowsImageVersion = $image.name
    $settings.rhelImageVersion = $rhelImageVersion
    $settings.aapSshPublicKey = 'pending'
    $settings.aapSshPublicKey = New-LabAapSshKey -KeyPath $AapKeyPath
    Assert-LabSettings $settings
    $settings | ConvertTo-Json | Set-Content -LiteralPath $settingsFile -Encoding utf8
    Write-Host 'Created ignored local settings and a scoped DPAPI-protected SSH key. Keep private backups; no password is stored in settings.'
    return
}

if (-not (Test-Path -LiteralPath $settingsFile)) { throw 'Run init first. Local settings are intentionally not in Git.' }
$settings = Get-Content -LiteralPath $settingsFile -Raw | ConvertFrom-Json -AsHashtable
Set-LabConfiguration $settings
Assert-LabContext
if (-not $AapKeyPath) { $AapKeyPath = Join-Path $LabSecretDir 'aap-ssh-key.dpapi' }
$vmNames = @($LabVmRoles | ForEach-Object { "vm-$LabId-$_" })

if ($Action -eq 'prepare-aap') {
    # Upgrades settings created before the AAP hosts existed; never replaces a pinned image or key.
    $changed = $false
    if (-not $settings.rhelImageVersion) {
        $settings.rhelImageVersion = Get-LabRhelImageVersion -Location $settings.location
        $changed = $true
    }
    if (-not $settings.aapSshPublicKey) {
        if (-not $PSCmdlet.ShouldProcess($LabGroup, 'Create a scoped DPAPI-protected AAP SSH key')) { return }
        $settings.aapSshPublicKey = New-LabAapSshKey -KeyPath $AapKeyPath
        $changed = $true
    } elseif (-not (Test-Path -LiteralPath $AapKeyPath)) {
        Write-Warning 'The local AAP private key is missing. Deployments keep the existing Key Vault secret.'
    }
    Assert-LabSettings $settings
    if ($changed) { $settings | ConvertTo-Json | Set-Content -LiteralPath $settingsFile -Encoding utf8 }
    Write-Host "RHEL image $($settings.rhelImageVersion); AAP key $($settings.aapSshPublicKey.Split(' ')[0]) ready. $(if ($changed) { 'Settings updated.' } else { 'No change.' })"
    return
}

Assert-LabSettings $settings
$LabGroup = "rg-$LabId-$($LabRegions[$settings.location])"
if ($PresenterCidr) {
    Assert-PresenterCidr $PresenterCidr
    $settings.presenterCidr = $PresenterCidr
}
$group = Get-OwnedLabGroup -Generation $settings.generation

if ($Action -in @('start', 'stop')) {
    if (-not $group) { throw 'Foundation is not deployed.' }
    $operation = if ($Action -eq 'stop') { 'deallocate' } else { 'start' }
    $expected = if ($Action -eq 'stop') { 'PowerState/deallocated' } else { 'PowerState/running' }
    foreach ($vmName in $vmNames) {
        if (-not $PSCmdlet.ShouldProcess("$LabGroup / $vmName", $operation)) { continue }
        Invoke-LabAz -Arguments @('vm', $operation, '--resource-group', $LabGroup, '--name', $vmName) | Out-Null
        $status = Invoke-LabAz -Arguments @('vm', 'get-instance-view', '--resource-group', $LabGroup, '--name', $vmName)
        $power = @($status.instanceView.statuses | Where-Object code -like 'PowerState/*')
        if ($power.Count -ne 1 -or $power[0].code -ne $expected) { throw "$vmName did not reach $expected." }
        Write-Host "Verified $vmName $($power[0].code)."
    }
    Write-Host 'Bastion, NAT, disks, private endpoints and SRE Agent may continue billing. Review current service pricing.'
    return
}

if ($Action -eq 'set-secret') {
    # Control-plane writes do not require access to the private vault data plane.
    if (-not $group) { throw 'Foundation is not deployed.' }
    if (-not $SecretName) { throw 'Specify -SecretName.' }
    if ($SecretName -eq 'aap-ssh-private-key') { throw 'aap-ssh-private-key is managed by the deployment; it is never replaced.' }
    $vaults = @(Invoke-LabAz -Arguments @('keyvault', 'list', '--resource-group', $LabGroup))
    if ($vaults.Count -ne 1) { throw 'Expected exactly one lab Key Vault.' }
    if (-not $SecretValue) { $SecretValue = Read-Host "Value for $SecretName (not shown, not stored locally)" -AsSecureString }
    if ($SecretValue.Length -eq 0) { throw 'An empty secret value was entered. Nothing was written.' }
    $target = "$($vaults[0].id)/secrets/$SecretName"
    if (-not $PSCmdlet.ShouldProcess("$($vaults[0].name)/$SecretName", 'Write secret through ARM')) { return }
    $grant = Invoke-LabAz -Arguments @('account', 'get-access-token')
    if ($grant.tenant -ne $LabTenant -or -not $grant.accessToken) { throw 'No ARM token for the lab tenant.' }
    $token = ConvertTo-SecureString -String $grant.accessToken -AsPlainText -Force
    $grant = $null
    $body = @{
        tags = $group.tags
        properties = @{
            value = [pscredential]::new('secret', $SecretValue).GetNetworkCredential().Password
            contentType = 'text/plain'
            attributes = @{ enabled = $true }
        }
    } | ConvertTo-Json -Depth 5
    try {
        $result = Invoke-RestMethod -Method Put -Uri "https://management.azure.com${target}?api-version=2023-07-01" `
            -Authentication Bearer -Token $token -ContentType 'application/json' -Body $body
    } finally { $body = $null }
    if ($result.name -ne $SecretName) { throw "Key Vault did not confirm $SecretName." }
    Write-Host "Stored $SecretName in the private vault. Manage credential rotation under your own policy; keep a protected backup."
    return
}

if ($Action -eq 'preflight') {
    if (-not $group) { throw 'FAIL: foundation resource group does not exist.' }
    $bastion = Invoke-LabAz -Arguments @('network', 'bastion', 'show', '--resource-group', $LabGroup, '--name', "bas-$LabId")
    $views = @($vmNames | ForEach-Object { Invoke-LabAz -Arguments @('vm', 'get-instance-view', '--resource-group', $LabGroup, '--name', $_) })
    $nics = @($LabVmRoles | ForEach-Object { Invoke-LabAz -Arguments @('network', 'nic', 'show', '--resource-group', $LabGroup, '--name', "nic-$LabId-$_") })
    $vaults = @(Invoke-LabAz -Arguments @('keyvault', 'list', '--resource-group', $LabGroup))
    if ($vaults.Count -ne 1) { throw 'FAIL: expected exactly one foundation Key Vault.' }
    $vault = Invoke-LabAz -Arguments @('keyvault', 'show', '--name', $vaults[0].name)
    $roleAssignments = Invoke-LabAz -Arguments @(
        'role', 'assignment', 'list', '--scope', $vault.id, '--include-inherited'
    )
    # ARM metadata only; the vault data plane stays private.
    $keySecret = try {
        Invoke-LabAz -Arguments @('resource', 'show', '--ids', "$($vault.id)/secrets/aap-ssh-private-key")
    } catch { $null }
    $linux = @($views | Where-Object { $_.name -ne "vm-$LabId-jump" })
    $resources = @(Invoke-LabAz -Arguments @('resource', 'list', '--resource-group', $LabGroup))
    $untagged = Get-LabUntaggedResources -Resources $resources
    $tenantManaged = @($resources | Where-Object { Test-LabTenantManagedResource $_ } | ForEach-Object { $_.name })
    $agent = try {
        Invoke-LabAz -Arguments @('rest', '--method', 'get', '--url',
            "https://management.azure.com/subscriptions/$LabSubscription/resourceGroups/$LabGroup/providers/Microsoft.App/agents/sre-${LabId}?api-version=2026-07-01")
    } catch { $null }
    $sreSubnet = try {
        Invoke-LabAz -Arguments @('network', 'vnet', 'subnet', 'show', '--resource-group', $LabGroup,
            '--vnet-name', "vnet-$LabId-hub", '--name', 'snet-sre-agent')
    } catch { @{} }
    $sreIdentity = try {
        Invoke-LabAz -Arguments @('identity', 'show', '--resource-group', $LabGroup, '--name', "id-$LabId-sre")
    } catch { $null }
    $sreRoles = if ($sreIdentity) {
        @(Invoke-LabAz -Arguments @('role', 'assignment', 'list', '--assignee-object-id', $sreIdentity.principalId, '--all'))
    } else { @() }
    $storefrontLb = try {
        Invoke-LabAz -Arguments @('network', 'lb', 'show', '--resource-group', $LabGroup, '--name', "lbi-$LabId-web")
    } catch { @{} }
    $storefrontAlert = try {
        Invoke-LabAz -Arguments @('monitor', 'metrics', 'alert', 'show', '--resource-group', $LabGroup, '--name', 'Contoso Storefront - all backends down')
    } catch { @{} }
    $monitorAgents = @($vmNames | Where-Object { $_ -like '*-web*' -or $_ -like '*-orders*' } | ForEach-Object {
        try { Invoke-LabAz -Arguments @('vm', 'extension', 'show', '--resource-group', $LabGroup, '--vm-name', $_, '--name', 'AzureMonitorLinuxAgent') } catch { $null }
    } | Where-Object { $_ -and $_.provisioningState -eq 'Succeeded' })
    $ordersVm = try {
        Invoke-LabAz -Arguments @('vm', 'show', '--resource-group', $LabGroup, '--name', "vm-$LabId-orders1")
    } catch { @{} }
    $ordersAlert = try {
        Invoke-LabAz -Arguments @('resource', 'show', '--resource-group', $LabGroup, '--resource-type', 'Microsoft.Insights/scheduledQueryRules',
            '--name', 'Contoso Orders - log volume above 90 percent')
    } catch { @{} }
    $checks = [ordered]@{
        'Bastion provisioned' = $bastion.provisioningState -eq 'Succeeded'
        "All lab resources carry the required tags$(if ($untagged) { " (missing: $($untagged -join ', '); redeploy to restore)" })" = $untagged.Count -eq 0
        'All lab VMs running' = @($views | Where-Object { 'PowerState/running' -notin @($_.instanceView.statuses.code) }).Count -eq 0 -and $views.Count -eq $LabVmRoles.Count
        'No public IP on any lab VM' = @($nics.ipConfigurations | Where-Object { $_.publicIPAddress }).Count -eq 0
        'RHEL hosts accept SSH keys only' = $linux.Count -eq ($LabVmRoles.Count - 1) -and @($linux | Where-Object { $_.osProfile.linuxConfiguration.disablePasswordAuthentication -ne $true }).Count -eq 0
        'AAP SSH key stored in Key Vault' = $keySecret.name -eq 'aap-ssh-private-key'
        'Vault public access disabled' = $vault.properties.publicNetworkAccess -eq 'Disabled'
        'Vault purge protection enabled' = $vault.properties.enablePurgeProtection -eq $true
        'Operator has Key Vault Secrets Officer at vault scope' = (Test-LabOperatorVaultRole `
            -Assignments $roleAssignments -PrincipalId $settings.operatorObjectId -VaultScope $vault.id)
        'SRE Agent running with Azure VNet egress; MCP kept on the VNet path' = $agent -and
            $agent.properties.provisioningState -eq 'Succeeded' -and $agent.properties.runningState -eq 'Running' -and
            $agent.properties.sandboxConfiguration.egress.mode -eq 'AzureVNet' -and
            $agent.properties.sandboxConfiguration.egress.allowHttpMcpServerNetworkAccess -eq $false -and
            $agent.properties.vnetConfiguration.subnetResourceId -eq $sreSubnet.id
        'SRE subnet delegated and joined by the agent' = @($sreSubnet.delegations.serviceName) -contains 'Microsoft.App/environments' -and
            @($sreSubnet.serviceAssociationLinks).Count -ge 1
        'SRE Agent identity: readers on the lab RG; only Monitoring Contributor (alert lifecycle) on the subscription' = (Test-LabSreAgentRoles `
            -Assignments $sreRoles -Subscription $LabSubscription -Group $LabGroup)
        'Storefront load balancer internal, two backends, /health probe' = @($storefrontLb.frontendIPConfigurations | Where-Object { $_.publicIPAddress }).Count -eq 0 -and
            @($storefrontLb.frontendIPConfigurations).Count -eq 1 -and
            @($storefrontLb.backendAddressPools.backendIPConfigurations).Count -eq 2 -and
            @($storefrontLb.probes | Where-Object requestPath -eq '/health').Count -eq 1
        'Storefront all-backends-down alert enabled' = $storefrontAlert.enabled -eq $true
        'Azure Monitor Agent provisioned on the web and orders hosts' = $monitorAgents.Count -eq 3
        'Orders host has its separate 4 GiB log disk' = @($ordersVm.storageProfile.dataDisks | Where-Object { $_.diskSizeGB -eq 4 -and $_.lun -eq 0 }).Count -eq 1
        'Orders log-volume alert enabled' = $ordersAlert.properties.enabled -eq $true
    }
    foreach ($check in $checks.GetEnumerator()) {
        Write-Host "$(if ($check.Value) { 'PASS' } else { 'FAIL' }): $($check.Key)"
    }
    if ($tenantManaged) { Write-Host "INFO: not checked for tags, installed by Defender for Servers: $($tenantManaged -join ', ')" }
    if ($false -in @($checks.Values)) { throw 'Foundation preflight failed. See failures above.' }
    Write-Host 'Infrastructure checks only. Still test Bastion login, private DNS/vault access and SSH to the AAP hosts from the jumpbox. This does not certify AAP, SRE Agent, or the scenarios.'
    return
}

if ($Action -eq 'deploy') {
    Assert-LabOperator -Expected $settings.operatorObjectId
    $existingVms = if ($group) { @(Invoke-LabAz -Arguments @('vm', 'list', '--resource-group', $LabGroup) | ForEach-Object { $_.name }) } else { @() }
    Assert-FoundationCapacity -Location $settings.location -MissingRoles @($LabVmRoles | Where-Object { "vm-$LabId-$_" -notin $existingVms })
    $feature = Invoke-LabAz -Arguments @('feature', 'show', '--namespace', 'Microsoft.Compute', '--name', 'EncryptionAtHost')
    if ($feature.properties.state -ne 'Registered') {
        throw 'EncryptionAtHost is not registered. Obtain approval for that subscription prerequisite first; this script never registers features silently.'
    }
}
if (-not $JumpboxPassword) { $JumpboxPassword = Read-Host 'Jumpbox password (14+ characters; not stored)' -AsSecureString }
if ($JumpboxPassword.Length -lt 14) { throw 'Use a Windows password of at least 14 characters with the required complexity.' }

$values = @{
    LAB_LOCATION = $settings.location
    LAB_PRESENTER_CIDR = $settings.presenterCidr
    LAB_OPERATOR_OBJECT_ID = $settings.operatorObjectId
    LAB_GENERATION = $settings.generation
    LAB_ID = $settings.labId
    LAB_OWNER = $settings.ownerTag
    LAB_DNS_ZONE = $settings.labDnsZone
    LAB_WINDOWS_IMAGE_VERSION = $settings.windowsImageVersion
    LAB_RHEL_IMAGE_VERSION = $settings.rhelImageVersion
    LAB_AAP_SSH_PUBLIC_KEY = $settings.aapSshPublicKey
}
$previous = @{}
$names = @($values.Keys) + 'LAB_JUMPBOX_PASSWORD' + 'LAB_AAP_SSH_PRIVATE_KEY'
foreach ($name in $names) { $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
try {
    foreach ($name in $values.Keys) { [Environment]::SetEnvironmentVariable($name, $values[$name], 'Process') }
    [Environment]::SetEnvironmentVariable('LAB_JUMPBOX_PASSWORD', [pscredential]::new('unused', $JumpboxPassword).GetNetworkCredential().Password, 'Process')
    $privateKey = Read-LabProtectedText -Path $AapKeyPath
    if (-not $privateKey) { Write-Warning 'No local AAP private key; the existing Key Vault secret is left unchanged.' }
    [Environment]::SetEnvironmentVariable('LAB_AAP_SSH_PRIVATE_KEY', $privateKey, 'Process')
    $privateKey = $null
    if ($Action -eq 'validate') {
        Invoke-FoundationDeployment -Operation validate -Root $root -Location $settings.location | Out-Host
    } elseif ($Action -eq 'plan') {
        Invoke-FoundationDeployment -Operation what-if -Root $root -Location $settings.location | Out-Host
    } elseif ($Action -eq 'deploy') {
        Invoke-FoundationDeployment -Operation validate -Root $root -Location $settings.location | Out-Host
        Invoke-FoundationDeployment -Operation what-if -Root $root -Location $settings.location | Out-Host
        if ($PSCmdlet.ShouldProcess($LabGroup, 'Deploy private infrastructure and SRE Agent (AAP software and scenario setup are separate)')) {
            $result = Invoke-FoundationDeployment -Operation create -Root $root -Location $settings.location
            if ($result.properties.provisioningState -ne 'Succeeded' -or
                -not $result.properties.outputs.jumpboxId.value -or
                -not $result.properties.outputs.bastionId.value -or
                -not $result.properties.outputs.aapPrivateIp.value -or
                -not $result.properties.outputs.sreAgentName.value -or
                -not $result.properties.outputs.storefrontFqdn.value -or
                -not $result.properties.outputs.ordersFqdn.value) {
                throw 'Deployment did not return a successful state and the expected foundation, AAP, SRE Agent, storefront and orders outputs.'
            }
            $out = Join-Path $root 'out'
            New-Item -ItemType Directory -Path $out -Force | Out-Null
            $result.properties.outputs | ConvertTo-Json -Depth 10 | Set-Content (Join-Path $out 'foundation.outputs.json')
            if ($PresenterCidr) { $settings | ConvertTo-Json | Set-Content -LiteralPath $settingsFile -Encoding utf8 }
            Write-Host 'Deployment completed. Run preflight, then follow ..\aap-assets\aap-install.md and the scenario guides in docs\.'
        }
    }
} finally {
    foreach ($name in $names) { [Environment]::SetEnvironmentVariable($name, $previous[$name], 'Process') }
}
