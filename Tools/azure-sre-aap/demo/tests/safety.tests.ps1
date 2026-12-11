#requires -Version 7.0
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $root 'tools\Lab.Common.ps1')
$passed = 0

function Assert-True {
    param([bool]$Value, [string]$Message)
    if (-not $Value) { throw "FAIL: $Message" }
}
function Expect-Rejection {
    param([scriptblock]$Operation, [string]$Expected)
    $failure = $null
    try { & $Operation } catch { $failure = $_ }
    if (-not $failure -or $failure.Exception.Message -notlike "*$Expected*") {
        throw "Expected rejection containing '$Expected'; got '$failure'."
    }
}
function Test-Case {
    param([string]$Name, [scriptblock]$Operation)
    & $Operation
    $script:passed++
    Write-Host "PASS: $Name"
}

$settings = @{
    tenantId = '11111111-1111-1111-1111-111111111111'
    subscriptionId = '22222222-2222-2222-2222-222222222222'
    labId = 'contoso-sre-aap'
    ownerTag = 'demo-team'
    labDnsZone = 'lab.contoso.com'
    location = 'spaincentral'
    presenterCidr = '198.51.100.10/32'
    operatorObjectId = '12345678-1234-1234-1234-123456789012'
    generation = 'testgeneration'
    windowsImageVersion = '20348.1000.1000'
    rhelImageVersion = '9.9.1234567890'
    aapSshPublicKey = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFakeKeyForTests showcase-aap'
}
Set-LabConfiguration $settings

Test-Case 'Missing or placeholder scope fails without invoking Azure' {
    function az { throw 'Unexpected Azure invocation' }
    foreach ($key in @('tenantId', 'subscriptionId', 'labDnsZone')) {
        $invalid = $settings.Clone()
        $invalid[$key] = ''
        Expect-Rejection { Set-LabConfiguration $invalid } 'Configure'
    }
    $invalid = $settings.Clone()
    $invalid.subscriptionId = [guid]::Empty.ToString()
    Expect-Rejection { Set-LabConfiguration $invalid } 'non-placeholder'
    $invalid = $settings.Clone()
    $invalid.labDnsZone = 'lab.contoso.example'
    Expect-Rejection { Set-LabConfiguration $invalid } 'operator-controlled'
    Set-LabConfiguration $settings
}

Test-Case 'Bastion source accepts only the Internet tag or one public /32' {
    Assert-PresenterCidr '198.51.100.10/32'
    Assert-PresenterCidr 'Internet'
    foreach ($invalid in @('0.0.0.0/0', '*', 'Any', '198.51.100.0/24', '10.0.0.1/32', '999.1.1.1/32', '::1/128')) {
        Expect-Rejection { Assert-PresenterCidr $invalid } 'IPv4 /32'
    }
}
Test-Case 'Settings cannot retarget the lab or rebuild with an unpinned image' {
    Assert-LabSettings $settings
    $wrong = $settings.Clone()
    $wrong.subscriptionId = '44444444-4444-4444-4444-444444444444'
    Expect-Rejection { Assert-LabSettings $wrong } 'approved tenant/subscription'
    $wrong = $settings.Clone()
    $wrong.windowsImageVersion = 'latest'
    Expect-Rejection { Assert-LabSettings $wrong } 'pinned Windows image'
    $wrong = $settings.Clone()
    $wrong.rhelImageVersion = 'latest'
    Expect-Rejection { Assert-LabSettings $wrong } 'pinned RHEL 9 image'
    $wrong = $settings.Clone()
    $wrong.aapSshPublicKey = 'ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQ showcase'
    Expect-Rejection { Assert-LabSettings $wrong } 'AAP SSH public key'
    $wrong = $settings.Clone()
    $wrong.Remove('aapSshPublicKey')
    Expect-Rejection { Assert-LabSettings $wrong } 'prepare-aap'
}
Test-Case 'Generated lab passwords are strong, created once and then reused' {
    $dir = Join-Path ([IO.Path]::GetTempPath()) "showcase-pw-$([guid]::NewGuid().ToString('N'))"
    $path = Join-Path $dir 'aap-admin-password.dpapi'
    try {
        $first = Get-LabGeneratedSecret -Path $path
        Assert-True ($first -cmatch '^[A-HJ-NP-Za-km-z2-9]{24}$') 'Expected 24 unambiguous letters and digits.'
        Assert-True ((Get-Content -LiteralPath $path -Raw) -notmatch [regex]::Escape($first)) 'The password must not be stored in clear text.'
        Assert-True ((Get-LabGeneratedSecret -Path $path) -ceq $first) 'An existing password must be reused, never regenerated.'
        Assert-True ((New-LabRandomPassword) -cne (New-LabRandomPassword)) 'Passwords must be random.'
    } finally {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
Test-Case 'AAP SSH key is created once, DPAPI-protected, and never replaced' {
    $dir = Join-Path ([IO.Path]::GetTempPath()) "showcase-keytest-$([guid]::NewGuid().ToString('N'))"
    $path = Join-Path $dir 'aap-ssh-key.dpapi'
    try {
        $public = New-LabAapSshKey -KeyPath $path
        Assert-True ($public -match '^ssh-ed25519 ') 'Expected an ed25519 public key.'
        $stored = Get-Content -LiteralPath $path -Raw
        Assert-True ($stored -notmatch 'OPENSSH') 'Private key must not be stored in clear text.'
        Assert-True ((Read-LabProtectedText -Path $path).StartsWith('-----BEGIN OPENSSH PRIVATE KEY-----')) 'DPAPI copy must round-trip.'
        Assert-True (@(Get-ChildItem -LiteralPath $dir).Count -eq 1) 'Only the protected key may remain.'
        Expect-Rejection { New-LabAapSshKey -KeyPath $path } 'never replaced'
        Assert-True ((Read-LabProtectedText -Path (Join-Path $dir 'missing')) -eq '') 'A missing key reads as empty.'
    } finally {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
Test-Case 'Ownership guard refuses a foreign group and a mismatched rebuild generation' {
    $group = @{
        name = $LabGroup
        tags = @{ LabId = $LabId; ManagedBy = 'LabAgent'; Owner = 'demo-team'; Generation = 'one123' }
    }
    Test-Case 'Regional restrictions are case-insensitive; a zone-only restriction permits non-zonal deployment' {
        $sku = @{ name = 'Standard_D2s_v5'; restrictions = @(
            @{ type = 'Location'; values = @('SpainCentral'); restrictionInfo = @{ locations = @('SpainCentral') } }
        ) }
        Expect-Rejection { Assert-SkuAvailable -Skus @($sku) -Location 'spaincentral' } 'restricted in'
        $sku.restrictions[0].type = 'Zone'
        Assert-SkuAvailable -Skus @($sku) -Location 'spaincentral'
        Expect-Rejection { Assert-SkuAvailable -Skus @() -Location 'spaincentral' } 'Cannot verify'
    }
    Assert-LabOwnership $group 'one123'
    Expect-Rejection { Assert-LabOwnership $group 'two123' } 'Generation mismatch'
    $group.tags.LabId = 'another-lab'
    Expect-Rejection { Assert-LabOwnership $group 'one123' } 'ownership does not match'
}
Test-Case 'Preflight reports resources that lost their required tags' {
    $full = @{ Environment = 'Lab'; ManagedBy = 'LabAgent'; Owner = 'demo-team'; Project = 'aap-sre-demo'; LabId = $LabId; Generation = 'testgeneration' }
    $partial = $full.Clone(); $partial.Remove('Generation')
    $resources = @(
        @{ name = 'tagged'; tags = $full },
        @{ name = 'stripped-disk'; tags = $null },
        @{ name = 'partial'; tags = $partial }
    )
    $missing = Get-LabUntaggedResources -Resources $resources
    Assert-True (($missing -join ',') -eq 'stripped-disk,partial') 'Untagged and partially tagged resources must be reported.'
    Assert-True (@(Get-LabUntaggedResources -Resources @($resources[0])).Count -eq 0) 'A fully tagged resource must pass.'
    $extensions = @(
        @{ name = 'vm-web1/MDE.Linux'; type = 'Microsoft.Compute/virtualMachines/extensions'; tags = $null },
        @{ name = 'vm-web1/AzureMonitorLinuxAgent'; type = 'Microsoft.Compute/virtualMachines/extensions'; tags = $null }
    )
    Assert-True ((Get-LabUntaggedResources -Resources $extensions) -join ',' -eq 'vm-web1/AzureMonitorLinuxAgent') 'Only the Defender-installed extension may be untagged; lab extensions must carry tags.'
}
Test-Case 'SRE Agent role check allows readers on the lab RG and Monitoring Contributor on the subscription only' {
    $sub = '11111111-1111-1111-1111-111111111111'; $group = 'rg-lab'
    $rgScope = "/subscriptions/$sub/resourcegroups/$group"
    $base = @('Reader', 'Monitoring Reader', 'Log Analytics Reader') | ForEach-Object { @{ roleDefinitionName = $_; scope = $rgScope } }
    $monitor = @{ roleDefinitionName = 'Monitoring Contributor'; scope = "/subscriptions/$sub" }
    Assert-True (Test-LabSreAgentRoles -Assignments ($base + $monitor) -Subscription $sub -Group $group) 'Readers plus the incident-platform role must pass.'
    Assert-True (Test-LabSreAgentRoles -Assignments $base -Subscription $sub -Group $group) 'Readers alone must pass.'
    foreach ($extra in @(
        @{ roleDefinitionName = 'Contributor'; scope = $rgScope },
        @{ roleDefinitionName = 'Monitoring Contributor'; scope = '/subscriptions/22222222-2222-2222-2222-222222222222' },
        @{ roleDefinitionName = 'Reader'; scope = "/subscriptions/$sub" })) {
        Assert-True (-not (Test-LabSreAgentRoles -Assignments ($base + $extra) -Subscription $sub -Group $group)) "Unexpected $($extra.roleDefinitionName) at $($extra.scope) must fail."
    }
    Assert-True (-not (Test-LabSreAgentRoles -Assignments @($monitor) -Subscription $sub -Group $group)) 'Missing reader roles must fail.'
}
Test-Case 'Vault role check requires the intended operator and exact vault scope' {
    $scope = '/subscriptions/test/resourceGroups/lab/providers/Microsoft.KeyVault/vaults/test'
    $principal = '12345678-1234-1234-1234-123456789012'
    $valid = @{ principalId = $principal; roleDefinitionName = 'Key Vault Secrets Officer'; scope = $scope }
    Assert-True (Test-LabOperatorVaultRole -Assignments @($valid) -PrincipalId $principal -VaultScope $scope) 'Expected exact operator role assignment.'
    $wrongAssignments = @(
        @{ principalId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'; roleDefinitionName = 'Key Vault Secrets Officer'; scope = $scope },
        @{ principalId = $principal; roleDefinitionName = 'Reader'; scope = $scope },
        @{ principalId = $principal; roleDefinitionName = 'Key Vault Secrets Officer'; scope = '/subscriptions/test' }
    )
    Assert-True (-not (Test-LabOperatorVaultRole -Assignments $wrongAssignments -PrincipalId $principal -VaultScope $scope)) 'Other principals, roles or scopes must not satisfy the vault check.'
}
Test-Case 'Operator ID comes from a lab-tenant Graph token, and a foreign-tenant ID is rejected' {
    $labOperator = '55555555-5555-5555-5555-555555555555'
    function Invoke-RestMethod { @{ id = $labOperator } }
    function az {
        $global:LASTEXITCODE = 0
        $tenantIndex = [array]::IndexOf($args, '--tenant')
        Assert-True ($args[0] -eq 'account' -and $args[1] -eq 'get-access-token' -and
            $tenantIndex -ge 0 -and $args[$tenantIndex + 1] -eq $LabTenant -and 'ms-graph' -in $args) 'Graph token must be requested for the lab tenant.'
        @{ accessToken = 'test-token'; tenant = $script:tokenTenant } | ConvertTo-Json
    }
    $script:tokenTenant = $LabTenant
    Assert-True ((Get-LabOperatorObjectId) -eq $labOperator) 'Expected the lab-tenant operator ID.'
    Assert-LabOperator -Expected $labOperator
    Expect-Rejection { Assert-LabOperator -Expected '66666666-6666-6666-6666-666666666666' } 'another tenant'
    $script:tokenTenant = '77777777-7777-7777-7777-777777777777'
    Expect-Rejection { Get-LabOperatorObjectId } 'not for the lab tenant'
}
Test-Case 'set-secret writes through ARM, keeps the value off command lines, and refuses the managed key' {
    $fixture = Join-Path ([IO.Path]::GetTempPath()) "showcase-secret-$([guid]::NewGuid().ToString('N')).json"
    $expectedGroup = "rg-$LabId-$($LabRegions[$settings.location])"
    $plain = 'Sup3r$ecret value#1'
    # Mocks run inside lab.ps1's script scope, so record into an object owned by this test.
    $capture = @{ calls = [Collections.Generic.List[string]]::new(); rest = $null }
    try {
        $settings | ConvertTo-Json | Set-Content -LiteralPath $fixture
        function az {
            $global:LASTEXITCODE = 0
            $capture.calls.Add($args -join ' ')
            if ($args[0] -eq 'account' -and $args[1] -eq 'show') {
                return '{"id":"22222222-2222-2222-2222-222222222222","tenantId":"11111111-1111-1111-1111-111111111111"}'
            }
            if ($args[0] -eq 'account' -and $args[1] -eq 'get-access-token') {
                return '{"accessToken":"test-token","tenant":"11111111-1111-1111-1111-111111111111"}'
            }
            if ($args[0] -eq 'group' -and $args[1] -eq 'exists') { return 'true' }
            if ($args[0] -eq 'group' -and $args[1] -eq 'show') {
                return @{ name = $expectedGroup; tags = @{ LabId = $LabId; ManagedBy = 'LabAgent'; Owner = 'demo-team'
                    Generation = $settings.generation } } | ConvertTo-Json
            }
            if ($args[0] -eq 'keyvault') { return '[{"name":"kv-test","id":"/subscriptions/s/resourceGroups/r/providers/Microsoft.KeyVault/vaults/kv-test"}]' }
            throw "Unexpected command: $args"
        }
        function Invoke-RestMethod {
            param($Method, $Uri, $Authentication, $Token, $ContentType, $Body)
            $capture.rest = @{ Method = $Method; Uri = $Uri; Body = $Body }
            @{ name = 'aap-admin-password' }
        }
        $value = ConvertTo-SecureString $plain -AsPlainText -Force
        $entry = Join-Path $root 'tools\lab.ps1'
        Expect-Rejection { & $entry set-secret -SettingsPath $fixture -SecretName aap-admin-password -SecretValue $value } 'requires -Approve'
        & $entry set-secret -Approve -Confirm:$false -SettingsPath $fixture -SecretName aap-admin-password -SecretValue $value
        Assert-True ($capture.rest.Method -eq 'Put' -and $capture.rest.Uri -like 'https://management.azure.com/*/vaults/kv-test/secrets/aap-admin-password?api-version=*') 'Secret must be written through ARM.'
        $sent = $capture.rest.Body | ConvertFrom-Json
        Assert-True ($sent.properties.value -ceq $plain -and
            'exp' -notin $sent.properties.attributes.PSObject.Properties.Name) 'The secret must not inherit a lab lifetime.'
        Assert-True (@($capture.calls | Where-Object { $_ -like "*$plain*" }).Count -eq 0 -and $capture.calls.Count -gt 0) 'The value must never appear on an Azure CLI command line.'
        Expect-Rejection { & $entry set-secret -Approve -Confirm:$false -SettingsPath $fixture -SecretName aap-ssh-private-key -SecretValue $value } 'managed by the deployment'
    } finally {
        if (Test-Path -LiteralPath $fixture) { Remove-Item -LiteralPath $fixture }
    }
}
Test-Case 'Azure CLI errors do not become empty successful inventories' {
    function az { $global:LASTEXITCODE = 17 }
    Expect-Rejection { Invoke-LabAz -Arguments @('group', 'list') } 'exit 17'
}
Test-Case 'Cloud mutations require approval before making Azure calls' {
    function az { throw 'Unexpected Azure invocation' }
    $entry = Join-Path $root 'tools\lab.ps1'
    Expect-Rejection { & $entry deploy } 'requires -Approve'
    Expect-Rejection { & $entry stop } 'requires -Approve'
    & $entry deploy -WhatIf
    & $entry stop -WhatIf
}
Test-Case 'Cloud mutations refuse the wrong tenant before other Azure calls' {
    function az {
        $global:LASTEXITCODE = 0
        '{"id":"22222222-2222-2222-2222-222222222222","tenantId":"wrong-tenant"}'
    }
    $fixture = Join-Path ([IO.Path]::GetTempPath()) "scope-$([guid]::NewGuid().ToString('N')).json"
    try {
        $settings | ConvertTo-Json | Set-Content -LiteralPath $fixture
        Expect-Rejection { & (Join-Path $root 'tools\lab.ps1') start -Approve -Confirm:$false -SettingsPath $fixture } 'Azure context is not'
    } finally { Remove-Item -LiteralPath $fixture }
}
Test-Case 'Lifecycle operations use the saved region rather than the current default' {
    $fixture = Join-Path ([IO.Path]::GetTempPath()) "showcase-region-$([guid]::NewGuid().ToString('N')).json"
    try {
        foreach ($location in @('spaincentral', 'swedencentral')) {
            $saved = $settings.Clone()
            $saved.location = $location
            $saved | ConvertTo-Json | Set-Content -LiteralPath $fixture
            $expectedGroup = "rg-$LabId-$($LabRegions[$location])"
            function az {
                $global:LASTEXITCODE = 0
                if ($args[0] -eq 'account') {
                    return '{"id":"22222222-2222-2222-2222-222222222222","tenantId":"11111111-1111-1111-1111-111111111111"}'
                }
                if ($args[0] -eq 'group') {
                    $nameIndex = [array]::IndexOf($args, '--name')
                    Assert-True ($nameIndex -ge 0 -and $args[$nameIndex + 1] -eq $expectedGroup) 'RG lookup must use the saved region.'
                    if ($args[1] -eq 'exists') { return 'true' }
                    if ($args[1] -eq 'show') {
                        return @{
                            name = $expectedGroup
                            tags = @{ LabId = $LabId; ManagedBy = 'LabAgent'; Owner = 'demo-team'; Generation = $saved.generation }
                        } | ConvertTo-Json
                    }
                }
                if ($args[0] -eq 'vm') {
                    $groupIndex = [array]::IndexOf($args, '--resource-group')
                    Assert-True ($groupIndex -ge 0 -and $args[$groupIndex + 1] -eq $expectedGroup) 'VM operation must use the saved region.'
                    if ($args[1] -eq 'start') { return '{}' }
                    if ($args[1] -eq 'get-instance-view') {
                        return '{"instanceView":{"statuses":[{"code":"PowerState/running"}]}}'
                    }
                }
                throw "Unexpected command: $args"
            }
            & (Join-Path $root 'tools\lab.ps1') start -Approve -Confirm:$false -SettingsPath $fixture
        }
    } finally {
        if (Test-Path -LiteralPath $fixture) { Remove-Item -LiteralPath $fixture }
    }
}
Test-Case 'A failed validation restores secret environment and writes no password file' {
    $fixture = Join-Path ([IO.Path]::GetTempPath()) "showcase-$([guid]::NewGuid().ToString('N')).json"
    $oldPassword = $env:LAB_JUMPBOX_PASSWORD
    $oldPresenter = $env:LAB_PRESENTER_CIDR
    $oldKey = $env:LAB_AAP_SSH_PRIVATE_KEY
    try {
        $settings | ConvertTo-Json | Set-Content -LiteralPath $fixture
        $env:LAB_JUMPBOX_PASSWORD = 'prior-process-value'
        $env:LAB_PRESENTER_CIDR = 'prior-presenter-value'
        $env:LAB_AAP_SSH_PRIVATE_KEY = 'prior-key-value'
        function az {
            $global:LASTEXITCODE = 0
            if ($args[0] -eq 'account') {
                return '{"id":"22222222-2222-2222-2222-222222222222","tenantId":"11111111-1111-1111-1111-111111111111"}'
            }
            if ($args[0] -eq 'group' -and $args[1] -eq 'exists') { return 'false' }
            if ($args[0] -eq 'deployment') { $global:LASTEXITCODE = 19; return }
            throw "Unexpected command: $args"
        }
        $password = [securestring]::new()
        1..20 | ForEach-Object { $password.AppendChar('x') }
        Expect-Rejection {
            & (Join-Path $root 'tools\lab.ps1') validate -SettingsPath $fixture -JumpboxPassword $password -AapKeyPath (Join-Path $fixture 'missing')
        } 'exit 19'
        Assert-True ($env:LAB_JUMPBOX_PASSWORD -eq 'prior-process-value') 'Prior password environment must be restored.'
        Assert-True ($env:LAB_PRESENTER_CIDR -eq 'prior-presenter-value') 'Prior metadata environment must be restored.'
        Assert-True ($env:LAB_AAP_SSH_PRIVATE_KEY -eq 'prior-key-value') 'Prior private-key environment must be restored.'
        $saved = Get-Content -LiteralPath $fixture -Raw | ConvertFrom-Json -AsHashtable
        Assert-True (-not $saved.ContainsKey('adminPassword')) 'No password may enter persisted settings.'
    } finally {
        $env:LAB_JUMPBOX_PASSWORD = $oldPassword
        $env:LAB_PRESENTER_CIDR = $oldPresenter
        $env:LAB_AAP_SSH_PRIVATE_KEY = $oldKey
        if (Test-Path -LiteralPath $fixture) { Remove-Item -LiteralPath $fixture }
    }
}
function Get-CompiledModule {
    param([string]$Suffix)
    $templatePath = Join-Path $root 'out\foundation.json'
    if (-not (Test-Path $templatePath)) { throw 'Run tools\lab.ps1 build before tests.' }
    $template = Get-Content $templatePath -Raw | ConvertFrom-Json -AsHashtable
    $module = @($template.resources | Where-Object { $_.type -eq 'Microsoft.Resources/deployments' -and $_.name -like "*{0}-$Suffix'*" })
    if ($module.Count -ne 1) { throw "Expected exactly one compiled '$Suffix' module." }
    return $module[0].properties.template
}
Test-Case 'Infrastructure and settings have no enforced lab lifetime' {
    Assert-LabSettings $settings
    $template = Get-Content (Join-Path $root 'out\foundation.json') -Raw | ConvertFrom-Json -AsHashtable
    Assert-True (-not @($template.parameters.Keys | Where-Object { $_ -match '(?i)expiry|teardown|createddate' }).Count) 'No lifecycle parameters may remain.'
    $group = @($template.resources | Where-Object type -eq 'Microsoft.Resources/resourceGroups')[0]
    Assert-True (-not @($template.variables.tags.Keys | Where-Object { $_ -match '(?i)expiry|teardown|createddate' }).Count) 'No lifetime tags may remain.'
    $key = @((Get-CompiledModule 'aap').resources | Where-Object type -eq 'Microsoft.KeyVault/vaults/secrets')[0]
    Assert-True (-not $key.properties.attributes.ContainsKey('exp')) 'The SSH key must not expire with a lab deadline.'
    Assert-True ($group.tags -and $template.variables.tags.Owner -eq "[parameters('ownerTag')]") 'Ownership tags must remain configured.'
    foreach ($suffix in @('foundation', 'aap', 'web', 'orders')) {
        Assert-True (-not @((Get-CompiledModule $suffix).resources | Where-Object type -eq 'Microsoft.DevTestLab/schedules').Count) 'No inherited VM shutdown schedule may remain.'
    }
}
Test-Case 'Compiled foundation does not create a public jumpbox or a public vault' {
    $template = Get-Content (Join-Path $root 'out\foundation.json') -Raw | ConvertFrom-Json -AsHashtable
    Assert-True ($template.parameters.adminPassword.type -eq 'secureString') 'Password must be secure.'
    Assert-True ($template.parameters.aapSshPrivateKey.type -eq 'secureString') 'AAP private key must be secure.'
    $foundation = Get-CompiledModule 'foundation'
    $nic = @($foundation.resources | Where-Object type -eq 'Microsoft.Network/networkInterfaces')[0]
    Assert-True (-not $nic.properties.ipConfigurations[0].properties.ContainsKey('publicIPAddress')) 'Jumpbox must have no public IP.'
    $vault = @($foundation.resources | Where-Object type -eq 'Microsoft.KeyVault/vaults')[0]
    Assert-True ($vault.properties.publicNetworkAccess -eq 'Disabled' -and $vault.properties.enablePurgeProtection) 'Vault must remain private and purge protected.'
    Assert-True ($foundation.variables.vaultName -match "format\('([^']+)'\s*,\s*uniqueString\(") 'Expected a vault name built from a prefix and uniqueString.'
    $renderedVaultName = $Matches[1].Replace('{0}', 'abcdefghijklm')
    Assert-True ($renderedVaultName.Length -le 24) 'Anonymized vault names must remain within the 24-character service limit.'
    $jumpNsg = @($foundation.resources | Where-Object { $_.type -eq 'Microsoft.Network/networkSecurityGroups' -and $_.name -like '*-jump*' })[0]
    $inbound = @($jumpNsg.properties.securityRules | Where-Object { $_.properties.direction -eq 'Inbound' -and $_.properties.access -eq 'Allow' })
    Assert-True ($inbound.Count -eq 1 -and $inbound[0].properties.destinationPortRange -eq '3389') 'Only Bastion RDP may enter jumpbox.'
    $bastion = @($foundation.resources | Where-Object type -eq 'Microsoft.Network/bastionHosts')[0]
    Assert-True ($bastion.sku.name -eq 'Basic' -and -not $bastion.properties.enableShareableLink) 'Bastion must have no shareable login links.'
}
Test-Case 'Compiled AAP hosts are private, key-only, extension-free, and reachable only from the jumpbox' {
    $foundation = Get-CompiledModule 'foundation'
    $aapNsg = @($foundation.resources | Where-Object { $_.type -eq 'Microsoft.Network/networkSecurityGroups' -and $_.name -like "*-aap'*" })
    Assert-True ($aapNsg.Count -eq 1) 'Expected one AAP NSG.'
    $allowIn = @($aapNsg[0].properties.securityRules | Where-Object { $_.properties.direction -eq 'Inbound' -and $_.properties.access -eq 'Allow' })
    $adminIn = @($allowIn | Where-Object { $_.properties.sourceAddressPrefix -ne "[variables('srePrefix')]" })
    $sources = @($adminIn | ForEach-Object { $_.properties.sourceAddressPrefix } | Sort-Object -Unique)
    Assert-True (($sources -join ',') -eq "[variables('aapPrefix')],[variables('jumpPrefix')]") 'AAP subnet may only accept the jumpbox and itself for administration.'
    $sreIn = @($allowIn | Where-Object { $_.properties.sourceAddressPrefix -eq "[variables('srePrefix')]" })
    Assert-True ($sreIn.Count -eq 1 -and $sreIn[0].properties.destinationAddressPrefix -eq "[variables('mcpPrivateIp')]" -and
        $sreIn[0].properties.destinationPortRange -eq '8448' -and -not $sreIn[0].properties.destinationPortRanges) 'The SRE Agent subnet may reach only MCP on 8448.'
    $aap = Get-CompiledModule 'aap'
    $vms = @($aap.resources | Where-Object type -eq 'Microsoft.Compute/virtualMachines')
    Assert-True ($vms.Count -eq 1 -and $vms[0].copy.count -match 'hosts') 'Expected the AAP/MCP VM loop.'
    $os = $vms[0].properties.osProfile
    Assert-True ($os.linuxConfiguration.disablePasswordAuthentication -eq $true -and $os.allowExtensionOperations -eq $false) 'AAP hosts must be key-only and extension-free.'
    Assert-True ($vms[0].properties.securityProfile.encryptionAtHost -eq $true) 'AAP hosts must use host encryption.'
    $nics = @($aap.resources | Where-Object type -eq 'Microsoft.Network/networkInterfaces')
    Assert-True (-not $nics[0].properties.ipConfigurations[0].properties.ContainsKey('publicIPAddress')) 'AAP hosts must have no public IP.'
    Assert-True ($aap.parameters.sshPrivateKey.type -eq 'secureString') 'Module private key must be secure.'
    $grants = @($aap.resources | Where-Object type -eq 'Microsoft.Authorization/roleAssignments')
    Assert-True ($grants.Count -eq 1 -and $grants[0].scope -like '*Microsoft.Network/dnsZones*' -and
        $grants[0].properties.roleDefinitionId -like '*befefa01-2a29-4197-83a8-272ff33ce314*') 'The AAP identity may only be DNS Zone Contributor on the lab public zone.'
    $zone = @($aap.resources | Where-Object type -eq 'Microsoft.Network/dnsZones')
    Assert-True ($zone.Count -eq 1 -and -not @($aap.resources | Where-Object type -like 'Microsoft.Network/dnsZones/*').Count) 'The public lab zone must hold no host records.'
}
Test-Case 'Compiled SRE Agent is read-only and reaches MCP only through its delegated private subnet' {
    $foundation = Get-CompiledModule 'foundation'
    $mcpHost = @((Get-CompiledModule 'aap').variables.hosts | Where-Object role -eq 'mcp')
    Assert-True ($mcpHost.Count -eq 1 -and $foundation.variables.mcpPrivateIp -eq $mcpHost[0].privateIp) 'NSG MCP address must match the MCP host.'
    $hub = @($foundation.resources | Where-Object type -eq 'Microsoft.Network/virtualNetworks')[0]
    $subnet = @($hub.properties.subnets | Where-Object name -eq 'snet-sre-agent')
    Assert-True ($subnet.Count -eq 1 -and $subnet[0].properties.defaultOutboundAccess -eq $false -and
        @($subnet[0].properties.delegations.properties.serviceName) -join ',' -eq 'Microsoft.App/environments') 'SRE subnet must be delegated, dedicated and without default outbound access.'
    $sreNsg = @($foundation.resources | Where-Object { $_.type -eq 'Microsoft.Network/networkSecurityGroups' -and $_.name -like '*-sre-agent*' })
    $privateOut = @($sreNsg[0].properties.securityRules | Where-Object {
        $_.properties.direction -eq 'Outbound' -and $_.properties.access -eq 'Allow' -and
        $_.properties.destinationAddressPrefix -notin @('Internet', '168.63.129.16', "[variables('srePrefix')]")
    } | ForEach-Object { "$($_.properties.destinationAddressPrefix):$($_.properties.destinationPortRange)" } | Sort-Object)
    Assert-True (($privateOut -join ',') -eq "[variables('mcpPrivateIp')]:8448,[variables('storefrontIp')]:80") 'Inside the VNet the agent subnet may reach only MCP 8448 and the storefront load balancer on HTTP 80.'
    $sre = Get-CompiledModule 'sre-agent'
    $agent = @($sre.resources | Where-Object type -eq 'Microsoft.App/agents')
    Assert-True ($agent.Count -eq 1) 'Expected one SRE Agent.'
    $egress = $agent[0].properties.sandboxConfiguration.egress
    Assert-True ($egress.mode -eq 'AzureVNet' -and $egress.allowHttpMcpServerNetworkAccess -eq $false -and
        $agent[0].properties.vnetConfiguration.subnetResourceId) 'MCP traffic must stay on the VNet path.'
    Assert-True ($agent[0].properties.actionConfiguration.accessLevel -eq 'Low' -and
        $agent[0].properties.actionConfiguration.mode -ne 'Autonomous') 'The agent must have low access and require review.'
    Assert-True ($agent[0].properties.incidentManagementConfiguration.type -eq 'AzMonitor') 'A redeploy must keep the Azure Monitor incident platform connected.'
    $readOnly = @('acdd72a7-3385-48ef-bd42-f606fba81ae7', '43d0d8ad-25c7-4714-9337-8ba259a9fe05', '73c42c96-874c-492b-b04d-ab87d138a893')
    Assert-True (@($sre.variables.readerRoles | Where-Object { $_ -notin $readOnly }).Count -eq 0) 'Agent identity may hold only reader roles.'
    $grants = @($sre.resources | Where-Object type -eq 'Microsoft.Authorization/roleAssignments')
    $other = @($grants | Where-Object { -not $_.copy })
    Assert-True ($grants.Count -eq 2 -and $other.Count -eq 1 -and $other[0].scope -like '*Microsoft.App/agents*' -and
        $other[0].properties.principalType -eq 'User') 'Only the operator gets SRE Agent Administrator, on the agent alone.'
}
Test-Case 'Compiled storefront is private, key-only, alerts only when every backend is down, and grants its identities nothing' {
    $foundation = Get-CompiledModule 'foundation'
    $web = Get-CompiledModule 'web'
    Assert-True ($foundation.variables.storefrontIp -eq $web.variables.storefrontIp) 'NSG storefront address must match the load balancer frontend.'
    $webNsg = @($foundation.resources | Where-Object { $_.type -eq 'Microsoft.Network/networkSecurityGroups' -and $_.name -like "*-web'*" })
    Assert-True ($webNsg.Count -eq 1) 'Expected one web NSG.'
    $allowIn = @($webNsg[0].properties.securityRules | Where-Object { $_.properties.direction -eq 'Inbound' -and $_.properties.access -eq 'Allow' })
    $ports = @($allowIn | ForEach-Object { $_.properties.destinationPortRange } | Sort-Object -Unique)
    Assert-True (($ports -join ',') -eq '22,80') 'Web hosts may accept only HTTP and SSH.'
    $ssh = @($allowIn | Where-Object { $_.properties.destinationPortRange -eq '22' })
    Assert-True ($ssh.Count -eq 1 -and (@($ssh[0].properties.sourceAddressPrefixes | Sort-Object) -join ',') -eq "[variables('aapPrefix')],[variables('jumpPrefix')]") 'SSH only from AAP and the jumpbox.'
    Assert-True (@($allowIn | Where-Object { $_.properties.sourceAddressPrefix -in @('*', 'Internet') }).Count -eq 0) 'No Internet-wide inbound rule.'
    $lb = @($web.resources | Where-Object type -eq 'Microsoft.Network/loadBalancers')
    Assert-True ($lb.Count -eq 1 -and -not $lb[0].properties.frontendIPConfigurations[0].properties.ContainsKey('publicIPAddress') -and
        $lb[0].properties.probes[0].properties.requestPath -eq '/health') 'Storefront load balancer must be internal and probe /health.'
    $vms = @($web.resources | Where-Object type -eq 'Microsoft.Compute/virtualMachines')
    $os = $vms[0].properties.osProfile
    Assert-True ($os.linuxConfiguration.disablePasswordAuthentication -eq $true -and $vms[0].properties.securityProfile.encryptionAtHost -eq $true) 'Web hosts must be key-only with host encryption.'
    $nics = @($web.resources | Where-Object type -eq 'Microsoft.Network/networkInterfaces')
    Assert-True (-not $nics[0].properties.ipConfigurations[0].properties.ContainsKey('publicIPAddress')) 'Web hosts must have no public IP.'
    Assert-True (@($web.resources | Where-Object type -eq 'Microsoft.Authorization/roleAssignments').Count -eq 0) 'Web host identities get no Azure role.'
    $alert = @($web.resources | Where-Object type -eq 'Microsoft.Insights/metricAlerts')
    $criterion = $alert[0].properties.criteria.allOf[0]
    Assert-True ($alert.Count -eq 1 -and $criterion.metricName -eq 'DipAvailability' -and $criterion.timeAggregation -eq 'Average' -and
        $criterion.operator -eq 'LessThan' -and $criterion.threshold -lt 50 -and -not $criterion.dimensions) 'Alert must fire only when the average across both backends is below one healthy backend (50).'
    $monitoring = Get-CompiledModule 'monitoring'
    $workspace = @($monitoring.resources | Where-Object type -eq 'Microsoft.OperationalInsights/workspaces')
    Assert-True ($workspace[0].properties.features.disableLocalAuth -eq $true -and $workspace[0].properties.workspaceCapping.dailyQuotaGb -le 1) 'Workspace must be Entra-only with a daily cap.'
}
Test-Case 'Compiled orders host is SSH-only from AAP and the jumpbox, keeps logs off the OS disk, and alerts on the log volume' {
    $foundation = Get-CompiledModule 'foundation'
    $ordersNsg = @($foundation.resources | Where-Object { $_.type -eq 'Microsoft.Network/networkSecurityGroups' -and $_.name -like "*-orders'*" })
    Assert-True ($ordersNsg.Count -eq 1) 'Expected one orders NSG.'
    $allowIn = @($ordersNsg[0].properties.securityRules | Where-Object { $_.properties.direction -eq 'Inbound' -and $_.properties.access -eq 'Allow' })
    Assert-True ($allowIn.Count -eq 1 -and $allowIn[0].properties.destinationPortRange -eq '22' -and
        (@($allowIn[0].properties.sourceAddressPrefixes | Sort-Object) -join ',') -eq "[variables('aapPrefix')],[variables('jumpPrefix')]") 'Orders host may accept only SSH from AAP and the jumpbox.'
    $orders = Get-CompiledModule 'orders'
    $vm = @($orders.resources | Where-Object type -eq 'Microsoft.Compute/virtualMachines')
    Assert-True ($vm.Count -eq 1 -and $vm[0].properties.osProfile.linuxConfiguration.disablePasswordAuthentication -eq $true -and
        $vm[0].properties.securityProfile.encryptionAtHost -eq $true) 'Orders host must be key-only with host encryption.'
    $data = @($vm[0].properties.storageProfile.dataDisks)
    Assert-True ($data.Count -eq 1 -and $data[0].diskSizeGB -le 8 -and $data[0].createOption -eq 'Empty') 'Logs need their own small data disk, never the OS disk.'
    $nic = @($orders.resources | Where-Object type -eq 'Microsoft.Network/networkInterfaces')
    Assert-True (-not $nic[0].properties.ipConfigurations[0].properties.ContainsKey('publicIPAddress')) 'Orders host must have no public IP.'
    Assert-True (@($orders.resources | Where-Object type -eq 'Microsoft.Authorization/roleAssignments').Count -eq 0) 'Orders host identity gets no Azure role.'
    $alert = @($orders.resources | Where-Object type -eq 'Microsoft.Insights/scheduledQueryRules')
    $criterion = $alert[0].properties.criteria.allOf[0]
    Assert-True ($alert.Count -eq 1 -and $alert[0].properties.severity -eq 2 -and $alert[0].properties.autoMitigate -eq $true -and
        $criterion.operator -eq 'GreaterThan' -and $criterion.threshold -eq 90 -and $criterion.query -like '*arg_max(TimeGenerated*') 'Orders alert must be Sev 2 above 90 % on the latest sample and resolve itself.'
}
Test-Case 'Responder prompts never treat an empty tool_search as missing AAP tools' {
    $files = @(Get-ChildItem (Join-Path $root '..\sre-agent-assets') -Filter '*-responder.yaml')
    Assert-True ($files.Count -eq 2) 'Both relocated custom agents must be checked.'
    foreach ($file in $files) {
        $prompt = (Get-Content $file.FullName -Raw) -replace '\s+', ' '
        $gates = @($prompt -split '(?<=[.;])\s' | Where-Object { $_ -match 'tool_search' -and $_ -match 'unavailable|stop' })
        Assert-True ($gates.Count -eq 0) "$($file.Name): tool_search only searches deferred tools, so it must never decide that the pre-loaded AAP tools are unavailable."
    }
}
Test-Case 'Responder prompts keep their safety rule' {
    $web = (Get-Content (Join-Path $root '..\sre-agent-assets\web-responder.yaml') -Raw) -replace '\s+', ' '
    $disk = (Get-Content (Join-Path $root '..\sre-agent-assets\disk-responder.yaml') -Raw) -replace '\s+', ' '
    Assert-True ($web -match 'Never launch a second repair') 'web-responder.yaml: the autonomous agent must never launch a second repair.'
    Assert-True ($disk -match 'The human decides every change') 'disk-responder.yaml: the human must decide every change.'
}
Write-Host "$passed tests passed. No Azure resource changes were made."
# Mocked az failures set LASTEXITCODE; the CI pwsh wrapper exits with it, so clear it once every test has passed.
$global:LASTEXITCODE = 0
