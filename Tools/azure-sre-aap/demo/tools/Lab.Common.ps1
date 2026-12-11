$LabTenant = ''
$LabSubscription = ''
$LabId = ''
$LabOwner = ''
$LabRegions = @{ spaincentral = 'spc'; belgiumcentral = 'bec'; swedencentral = 'swc' }
$LabGroup = ''
$LabSecretDir = ''
$LabVmRoles = @('jump', 'aap', 'mcp', 'web1', 'web2', 'orders1')

function Set-LabConfiguration {
    param([Parameter(Mandatory)][hashtable]$Settings)
    foreach ($key in @('tenantId', 'subscriptionId')) {
        $id = [guid]::Empty
        if (-not [guid]::TryParse($Settings[$key], [ref]$id) -or $id -eq [guid]::Empty) {
            throw "Configure a non-placeholder $key explicitly. No Azure calls were made."
        }
    }
    if ($Settings.labId -notmatch '^[a-z][a-z0-9-]{2,30}$' -or
        $Settings.ownerTag -notmatch '^[a-zA-Z0-9-]{3,40}$') {
        throw 'Configure a labId and a non-personal ownerTag (letters, digits and hyphens).'
    }
    if (-not $Settings.location -or -not $LabRegions.ContainsKey($Settings.location)) {
        throw 'Region is outside the permitted candidates.'
    }
    if ($Settings.labDnsZone -notmatch '^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$' -or
        $Settings.labDnsZone -match '(?i)(^|\.)(example|invalid|test|localhost|local)$|(^|\.)example\.(com|net|org)$') {
        throw 'Configure an operator-controlled DNS zone, not an example or private-only suffix.'
    }
    $script:LabTenant = $Settings.tenantId
    $script:LabSubscription = $Settings.subscriptionId
    $script:LabId = $Settings.labId
    $script:LabOwner = $Settings.ownerTag
    $script:LabGroup = "rg-$LabId-$($LabRegions[$Settings.location])"
    $script:LabSecretDir = Join-Path $env:LOCALAPPDATA "azure-sre-aap\$LabTenant\$LabSubscription\$LabId"
}

function Invoke-LabAz {
    param(
        [Parameter(Mandatory)][string[]]$Arguments,
        [string]$Subscription = $LabSubscription
    )
    if (-not $Subscription) { throw 'Configure the lab scope before invoking Azure CLI.' }
    $result = & az @Arguments --subscription $Subscription --only-show-errors --output json
    if ($LASTEXITCODE -ne 0) {
        throw "Azure CLI failed: $($Arguments[0..([Math]::Min(1, $Arguments.Count - 1))] -join ' ') (exit $LASTEXITCODE). See the error above."
    }
    if ($result) { ($result -join "`n") | ConvertFrom-Json -AsHashtable }
}

function Assert-LabContext {
    $context = Invoke-LabAz -Arguments @('account', 'show')
    if ($context.tenantId -ne $LabTenant -or $context.id -ne $LabSubscription) {
        throw 'Azure context is not the approved tenant and workload subscription. No changes were made.'
    }
}

function Get-LabOperatorObjectId {
    # az rest/az ad use the CLI's active tenant for Graph and ignore --subscription; a guest has a different object ID per tenant.
    $raw = & az account get-access-token --tenant $LabTenant --resource-type ms-graph --only-show-errors --output json
    if ($LASTEXITCODE -ne 0 -or -not $raw) { throw 'Cannot obtain a Microsoft Graph token for the lab tenant.' }
    $grant = ($raw -join "`n") | ConvertFrom-Json
    $raw = $null
    if ($grant.tenant -ne $LabTenant -or -not $grant.accessToken) {
        throw 'The Graph token is not for the lab tenant. No operator ID was resolved.'
    }
    $token = ConvertTo-SecureString -String $grant.accessToken -AsPlainText -Force
    $grant = $null
    $me = Invoke-RestMethod -Method Get -Uri 'https://graph.microsoft.com/v1.0/me?$select=id' -Authentication Bearer -Token $token
    if ($me.id -notmatch '^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$') {
        throw 'Microsoft Graph returned no valid operator object ID for the lab tenant.'
    }
    return $me.id
}

function Assert-LabOperator {
    param([string]$Expected)
    $actual = Get-LabOperatorObjectId
    if ($actual -ne $Expected) {
        throw 'Saved operatorObjectId does not match the signed-in operator in the configured tenant. It may come from another tenant; correct local settings before deployment.'
    }
}

function Assert-PresenterCidr {
    param([string]$Value)
    if ($Value -ceq 'Internet') { return }
    if ($Value -notmatch '^(?<ip>\d{1,3}(?:\.\d{1,3}){3})/32$') {
        throw "PresenterCidr must be the 'Internet' service tag or one public IPv4 /32, never an arbitrary range."
    }
    $octets = @($Matches.ip.Split('.') | ForEach-Object { [int]$_ })
    if (@($octets | Where-Object { $_ -gt 255 }).Count -gt 0 -or
        $octets[0] -in @(0, 10, 127) -or $octets[0] -ge 224 -or
        ($octets[0] -eq 169 -and $octets[1] -eq 254) -or
        ($octets[0] -eq 172 -and $octets[1] -ge 16 -and $octets[1] -le 31) -or
        ($octets[0] -eq 192 -and $octets[1] -eq 168)) {
        throw 'PresenterCidr must be a valid public IPv4 /32.'
    }
}

function Assert-LabSettings {
    param([hashtable]$Settings)
    foreach ($key in @('tenantId', 'subscriptionId', 'labId', 'ownerTag', 'labDnsZone', 'location', 'presenterCidr', 'operatorObjectId',
            'generation', 'windowsImageVersion')) {
        if (-not $Settings.ContainsKey($key) -or -not $Settings[$key]) {
            throw "Local settings are missing '$key'. Run init or correct the local settings."
        }
    }
    foreach ($key in @('rhelImageVersion', 'aapSshPublicKey')) {
        if (-not $Settings.ContainsKey($key) -or -not $Settings[$key]) {
            throw "Local settings are missing '$key'. Run tools\lab.ps1 prepare-aap once; it never replaces an existing key."
        }
    }
    if ($Settings.rhelImageVersion -notmatch '^9\.\d+\.\d+$' -or
        $Settings.aapSshPublicKey -notmatch '^ssh-ed25519 [A-Za-z0-9+/]+={0,2}( \S+)?$') {
        throw 'Invalid pinned RHEL 9 image version or AAP SSH public key.'
    }
    if ($Settings.tenantId -ne $LabTenant -or $Settings.subscriptionId -ne $LabSubscription -or
        $Settings.labId -ne $LabId -or $Settings.ownerTag -ne $LabOwner) {
        throw 'Local settings do not identify this lab in the approved tenant/subscription.'
    }
    Assert-PresenterCidr $Settings.presenterCidr
    if (-not $LabRegions.ContainsKey($Settings.location)) { throw 'Region is outside the permitted candidates.' }
    if ($Settings.operatorObjectId -notmatch '^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$' -or
        $Settings.generation -notmatch '^[a-z0-9]{6,16}$' -or
        $Settings.windowsImageVersion -notmatch '^\d+\.\d+\.\d+$') {
        throw 'Invalid operator ID, generation, or pinned Windows image version.'
    }
}

$LabRequiredTags = @('Environment', 'ManagedBy', 'Owner', 'Project', 'LabId', 'Generation')

# Preflight reports resources that lost their ownership tags.
function Get-LabUntaggedResources {
    param([object[]]$Resources)
    @($Resources | Where-Object {
        $tags = $_.tags
        -not (Test-LabTenantManagedResource $_) -and
            @($LabRequiredTags | Where-Object { -not $tags -or -not $tags[$_] }).Count -gt 0
    } | ForEach-Object { $_.name })
}

# Defender for Servers may install these extensions. The lab does not create or own them.
$LabTenantManagedExtensions = @('MDE.Linux', 'MDE.Windows')

function Test-LabTenantManagedResource {
    param([object]$Resource)
    $Resource.type -eq 'Microsoft.Compute/virtualMachines/extensions' -and
        ($Resource.name -split '/')[-1] -in $LabTenantManagedExtensions
}

# Reader roles on the lab RG (deployed by Bicep), plus Monitoring Contributor on the lab subscription, which
# sre.azure.com assigns when Azure Monitor is connected as the incident platform (alert acknowledge/resolve).
function Test-LabSreAgentRoles {
    param([object[]]$Assignments, [string]$Subscription, [string]$Group)
    $groupScope = "/subscriptions/$Subscription/resourceGroups/$Group"
    $readers = @('Reader', 'Monitoring Reader', 'Log Analytics Reader')
    $unexpected = @($Assignments | Where-Object {
        -not (($_.roleDefinitionName -in $readers -and $_.scope -eq $groupScope) -or
            ($_.roleDefinitionName -eq 'Monitoring Contributor' -and $_.scope -eq "/subscriptions/$Subscription"))
    })
    @($Assignments | Where-Object { $_.roleDefinitionName -in $readers }).Count -eq 3 -and $unexpected.Count -eq 0
}

function Test-LabOperatorVaultRole {
    param([object[]]$Assignments, [string]$PrincipalId, [string]$VaultScope)
    @($Assignments | Where-Object {
        $_.principalId -eq $PrincipalId -and
        $_.roleDefinitionName -eq 'Key Vault Secrets Officer' -and
        $_.scope -eq $VaultScope
    }).Count -gt 0
}

function Get-LabRhelImageVersion {
    param([string]$Location)
    $images = @(Invoke-LabAz -Arguments @(
        'vm', 'image', 'list', '--location', $Location, '--publisher', 'RedHat', '--offer', 'RHEL',
        '--sku', '9_9-gen2', '--all'
    ))
    $versions = @($images | Where-Object { $_.publisher -eq 'RedHat' -and $_.offer -eq 'RHEL' } |
        ForEach-Object { $_.version } | Sort-Object { [version]$_ })
    if ($versions.Count -eq 0) { throw "No RHEL 9.9 Gen2 image found in $Location." }
    return $versions[-1]
}

function New-LabAapSshKey {
    param([Parameter(Mandatory)][string]$KeyPath)
    # The VM osProfile is immutable: replacing a key would break incremental redeployments.
    if (Test-Path -LiteralPath $KeyPath) { throw 'An AAP SSH key already exists for this local installation. It is never replaced.' }
    $work = Join-Path ([IO.Path]::GetTempPath()) "showcase-key-$([guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Path $work | Out-Null
    try {
        $file = Join-Path $work 'id'
        & ssh-keygen -q -t ed25519 -N '' -C "$LabId-aap" -f $file | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "ssh-keygen failed (exit $LASTEXITCODE)." }
        $public = (Get-Content -LiteralPath "$file.pub" -Raw).Trim()
        New-Item -ItemType Directory -Path (Split-Path $KeyPath) -Force | Out-Null
        Get-Content -LiteralPath $file -Raw | ConvertTo-SecureString -AsPlainText -Force |
            ConvertFrom-SecureString | Set-Content -LiteralPath $KeyPath -Encoding ascii
        return $public
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Read-LabProtectedText {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    $secure = (Get-Content -LiteralPath $Path -Raw).Trim() | ConvertTo-SecureString
    return [pscredential]::new('protected', $secure).GetNetworkCredential().Password
}

function New-LabRandomPassword {
    param([ValidateRange(16, 64)][int]$Length = 24)
    # Unambiguous letters and digits: safe to paste into any prompt, YAML or URL (about 139 bits at 24 characters).
    $chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789'
    -join (1..$Length | ForEach-Object { $chars[[Security.Cryptography.RandomNumberGenerator]::GetInt32($chars.Length)] })
}

function Get-LabGeneratedSecret {
    param([Parameter(Mandatory)][string]$Path)
    $existing = Read-LabProtectedText -Path $Path
    if ($existing) { return $existing }
    $value = New-LabRandomPassword
    New-Item -ItemType Directory -Path (Split-Path $Path) -Force | Out-Null
    $value | ConvertTo-SecureString -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -LiteralPath $Path -Encoding ascii
    return $value
}

function Assert-SkuAvailable {
    param([array]$Skus, [string]$Location, [string]$Size = 'Standard_D2s_v5')
    $matches = @($Skus | Where-Object name -eq $Size)
    if ($matches.Count -ne 1) { throw "Cannot verify the exact $Size SKU in $Location." }
    foreach ($restriction in $matches[0].restrictions) {
        if ($restriction.type -eq 'Location' -and
            ($Location -in @($restriction.restrictionInfo.locations) -or $Location -in @($restriction.values))) {
            throw "$Size is restricted in $Location. Obtain approval for a verified fallback; no region is switched automatically."
        }
    }
}

# Keep in sync with the VM size parameters in infra/modules/foundation.bicep, aap.bicep, web.bicep and orders.bicep.
$LabVmSizes = @{
    jump = @{ size = 'Standard_D2s_v5'; cores = 2; family = 'standardDSv5Family' }
    aap = @{ size = 'Standard_E4s_v5'; cores = 4; family = 'standardESv5Family' }
    mcp = @{ size = 'Standard_D4s_v5'; cores = 4; family = 'standardDSv5Family' }
    web1 = @{ size = 'Standard_D2s_v5'; cores = 2; family = 'standardDSv5Family' }
    web2 = @{ size = 'Standard_D2s_v5'; cores = 2; family = 'standardDSv5Family' }
    orders1 = @{ size = 'Standard_D2s_v5'; cores = 2; family = 'standardDSv5Family' }
}

function Assert-FoundationCapacity {
    param([string]$Location, [string[]]$MissingRoles = $LabVmRoles)
    if (-not $MissingRoles) { return }
    $needed = @{ cores = 0 }
    foreach ($role in $MissingRoles) {
        $vm = $LabVmSizes[$role]
        $skus = @(Invoke-LabAz -Arguments @(
            'vm', 'list-skus', '--location', $Location, '--size', $vm.size,
            '--resource-type', 'virtualMachines', '--all'
        ))
        Assert-SkuAvailable -Skus $skus -Location $Location -Size $vm.size
        $needed.cores += $vm.cores
        $needed[$vm.family] = $needed[$vm.family] + $vm.cores
    }
    $quotas = @(Invoke-LabAz -Arguments @('vm', 'list-usage', '--location', $Location))
    foreach ($name in $needed.Keys) {
        $quota = @($quotas | Where-Object { $_.name.value -eq $name })
        if ($quota.Count -ne 1 -or $quota[0].limit - $quota[0].currentValue -lt $needed[$name]) {
            throw "Insufficient or unverified $name quota in $Location for $($needed[$name]) new vCPUs ($($MissingRoles -join ', '))."
        }
    }
}

function Assert-LabOwnership {
    param([hashtable]$Group, [string]$Generation)
    if ($Group.name -ne $LabGroup -or $Group.tags.LabId -ne $LabId -or
        $Group.tags.ManagedBy -ne 'LabAgent' -or $Group.tags.Owner -ne $LabOwner) {
        throw 'Resource group ownership does not match this lab. Refusing to modify it.'
    }
    if ($Generation -and $Group.tags.Generation -ne $Generation) {
        throw 'Generation mismatch. Recover the matching local settings; do not overwrite another build.'
    }
}

function Get-OwnedLabGroup {
    param([string]$Generation)
    $exists = Invoke-LabAz -Arguments @('group', 'exists', '--name', $LabGroup)
    if (-not $exists) { return $null }
    $group = Invoke-LabAz -Arguments @('group', 'show', '--name', $LabGroup)
    Assert-LabOwnership -Group $group -Generation $Generation
    return $group
}

function Invoke-FoundationDeployment {
    param([ValidateSet('validate', 'what-if', 'create')][string]$Operation, [string]$Root, [string]$Location)
    $arguments = @(
        'deployment', 'sub', $Operation, '--location', $Location,
        '--name', "$LabId-foundation-$($LabRegions[$Location])",
        '--parameters', (Join-Path $Root 'infra\main.bicepparam')
    )
    if ($Operation -eq 'what-if') { $arguments += '--no-pretty-print' }
    Invoke-LabAz -Arguments $arguments
}
