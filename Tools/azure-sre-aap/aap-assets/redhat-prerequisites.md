# Red Hat prerequisites

[Back to the use case](../README.md)

## What each credential does

| Item | Purpose | Storage |
| --- | --- | --- |
| Red Hat entitlement | Download and activate AAP | Customer's Red Hat account |
| Registry service account, when required | Pull entitled images | Approved secret store |
| AAP administrator | Install/configure the platform | Password manager or private Key Vault |
| SSH machine credential | AAP execution on the demo hosts | AAP credential store |
| Two limited gateway tokens | STANDARD and NORMAL MCP connectors | Separate connector secret settings |
| GitHub token, private repositories only | Read the reviewed project | AAP Source Control credential |

RHEL is the operating system; AAP is the automation platform. A playbook describes
work, an inventory defines targets, a job template binds approved work and
credentials, and a job records one execution.

## Before installation

1. Obtain a valid self-managed AAP entitlement, or evaluate the
   [self-managed trial](https://www.redhat.com/en/technologies/management/ansible/trial).
   Verify the customer's node allowance and renewal requirements. This package
   does not carry an entitlement or inherit another customer's trial.
2. Download the **AAP 2.7 containerized x86_64 bundle with MCP** from Red Hat.
   Verify supported RHEL/Ansible versions against that bundle's requirements.
   The infrastructure pins an available RHEL 9.9 Gen2 image during initialization.
3. Keep the bundle, subscription manifests and generated installer inventory
   outside the repository. Record the bundle version and publisher checksum
   privately for repeatability.
4. Ensure the RHEL hosts can reach their supported repositories over NAT.
   A bundled AAP install does not provide RHEL package repositories or activation.
5. Own a real public DNS zone and obtain trusted certificates for the private
   gateway/MCP endpoints. Example domains cannot be used for issuance.

On the Windows device that downloaded the bundle:

```powershell
$bundle = Read-Host 'Local path to the downloaded AAP containerized bundle'
$expected = Read-Host 'SHA-256 from the authenticated Red Hat download page'
if ($expected -notmatch '^[0-9a-fA-F]{64}$') { throw 'Enter the publisher checksum.' }
if ((Get-FileHash -LiteralPath $bundle -Algorithm SHA256).Hash -ne $expected) {
    throw 'Bundle checksum mismatch. Do not install.'
}
```

Recheck the checksum after transfer to the Linux host. Do not treat an old
installation record as validation of a different downloaded bundle.

## Activation and longer-term operation

Use the supported service-account or manifest activation flow in AAP
**Settings > Subscription**. If using a Red Hat service account, give it only
the subscription-view permissions needed by the activation workflow. Enter
credentials directly into the platform; do not capture them in reports.

Red Hat entitlement, certificate renewal and credential rotation are independent
of lab retention. The customer manages them for however long the lab is kept.
RHEL PAYG and BYOS billing also differ; do not assume an AAP entitlement removes
the Azure RHEL image charge.

Next: [Install AAP and MCP](aap-install.md).

## References

- [AAP 2.7 documentation](https://docs.redhat.com/en/documentation/red_hat_ansible_automation_platform/2.7)
- [MCP dedicated-node requirements](https://docs.redhat.com/en/documentation/red_hat_ansible_automation_platform/2.7/plan-plan_infrastructure_requirements_for_the_mcp_server_on_a_containerized_deployment)
