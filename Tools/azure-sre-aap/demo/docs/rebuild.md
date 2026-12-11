# Initialize, deploy and operate

[Back to the use case](../../README.md)

Run these commands from `Tools\azure-sre-aap\demo` in PowerShell 7 on Windows.
Only the offline build/test commands are safe without an approved Azure scope.
Do not paste personal configuration or command output into shared issues.

## Initialize explicit local scope

Tenant, subscription and DNS are operator inputs. They are never inferred from
another lab or stored in tracked examples. The owner tag is a non-personal team
label; the installation generation prevents accidental adoption of another build.

```powershell
$tenant = Read-Host 'Approved tenant ID'
$subscription = Read-Host 'Approved non-production subscription ID'
$zone = Read-Host 'Operator-controlled public DNS zone for this lab'
az login --tenant $tenant --output none
if ($LASTEXITCODE -ne 0) { throw 'Azure sign-in failed.' }
az account set --subscription $subscription
if ($LASTEXITCODE -ne 0) { throw 'Subscription selection failed.' }

.\tools\lab.ps1 init -TenantId $tenant -SubscriptionId $subscription `
    -DnsZone $zone -LabName contoso-sre-aap -OwnerTag demo-team `
    -Location swedencentral -PresenterCidr Internet
$tenant = $null; $subscription = $null
```

Use the approved supported region, not necessarily the example above. For stable
egress, use one public IPv4 `/32` instead of `Internet`. Bastion still requires
Azure authentication; the `Internet` service tag is not permission to log in.

Initialization checks scope, VM SKU capacity and pinned image availability before
creating ignored `local.settings.json` and a DPAPI-protected SSH key. It refuses
an existing resource group. Keep private backups of settings and the protected
key on the same Windows identity/machine, or use an approved recoverable secret
store: DPAPI files alone are not portable backups.

Different installations require different lab names/settings paths. Do not edit
an existing settings file to adopt a different deployment. Never commit it.

## Build, review and deploy

```powershell
.\tools\lab.ps1 build
.\tests\safety.tests.ps1
node --test .\tests\diagrams.test.mjs .\tests\package.test.mjs

.\tools\lab.ps1 validate
.\tools\lab.ps1 plan
# Only after reviewing cost, exact scope and the what-if:
.\tools\lab.ps1 deploy -Approve
.\tools\lab.ps1 preflight
```

Validation, plan and deployment prompt for the Windows administrator password
(14+ characters). Keep it in your password manager and reuse it for updates.
Azure what-if and deployment output may contain customer resource IDs; review
locally and do not publish those outputs.

The subscription needs `Microsoft.Compute/EncryptionAtHost` registered. The tool
checks but never registers it silently. Review any prerequisite change with the
subscription administrator. Permissions must allow resource provisioning and
the specific role assignments in Bicep.

The script deploys infrastructure, not AAP software. Continue with
[AAP installation](../../aap-assets/aap-install.md). The ignored
`out\foundation.outputs.json` contains the installation's connection details.

## Access and credentials

In the Azure portal, open the deployed jumpbox and select **Connect > Bastion**.
Use `laboperator` and the password supplied at deployment. The jumpbox has no
public IP.

The optional clipboard helper transfers the scoped SSH key or AAP password for
90 seconds, excluding clipboard history and cloud clipboard:

```powershell
pwsh -STA -File .\tools\clip.ps1 aap-key
pwsh -STA -File .\tools\clip.ps1 aap-admin-password
```

The AAP password helper creates a protected value only if missing. Use that
same value when the installer asks for the gateway administrator password.
It does not reset a password already configured in AAP.

To store a secret in the private vault through ARM, with an unechoed prompt:

```powershell
.\tools\lab.ps1 set-secret -SecretName aap-admin-password -Approve
```

The SSH key secret is managed by deployment and cannot be replaced with this
command. Credential rotation and certificate renewal follow customer policy,
not a built-in lab lifetime.

## Retain and operate

There is no end date, deadline condition, expiry tag, automatic shutdown or
resource-removal command. The customer retains the lab for as long as needed.

Explicit VM operations, always scoped to the saved installation:

```powershell
.\tools\lab.ps1 stop -WhatIf
.\tools\lab.ps1 stop -Approve
.\tools\lab.ps1 start -Approve
.\tools\lab.ps1 preflight
```

Stopping deallocates all six VMs; it does not stop every billable service.
Restore service health before presenting a scenario. Do not change the region,
resource identity or DNS zone on an existing installation.

## Updating content

After reviewing and publishing changes to your chosen showcase repository,
sync **Contoso Lab Playbooks** in AAP. Rerun
[integration setup](../../aap-assets/aap-integration-setup.md) only when its
objects or permissions need to change. Reapply changed custom-agent definitions
in the portal; existing sessions may retain old instructions/tools.

Use a fresh chat for gate tests and record results privately using the
[validation checklist](validation-checklist.md).
