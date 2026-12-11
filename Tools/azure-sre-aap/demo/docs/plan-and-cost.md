# Design scope and cost model

[Back to the use case](../../README.md)

## Scope

One dedicated resource group, six private VMs, one private hub VNet, and two
fictional workloads. The design preserves a private execution path from SRE
Agent through MCP to AAP, with no direct agent SSH or VM writes.

No subscription inventory, previous customer spend, entitlement dates or
time-limited lab conditions are included. The deployment has no expiration or
scheduled shutdown.

## Billable resources

| Resource | Sizing / billing input |
| --- | --- |
| Windows jumpbox | One D2s v5, Windows licensing and OS disk |
| AAP platform | One E4s v5 RHEL host, 128 GiB OS disk |
| MCP server | One D4s v5 RHEL host, 64 GiB OS disk |
| Workloads | Three D2s v5 RHEL hosts, OS disks and one 4 GiB data disk |
| Private access and egress | Bastion Basic, NAT gateway, public IPs, private endpoint |
| Traffic | Internal Standard load balancer and network data processing |
| DNS and credentials | Public/private DNS zones and Key Vault operations |
| Monitoring | Log ingestion/retention, metric alerts and scheduled-query alerts |
| SRE Agent | Current service allocation, baseline and active-flow charges |
| Red Hat | AAP entitlement and any RHEL PAYG/BYOS charges applicable to the selected images |

Estimate before deployment using the customer's region, operating hours and
agreement. A simple monthly model is:

```text
sum(VM hourly price * planned VM running hours)
+ disks and retained storage
+ network, Bastion, DNS, Key Vault and monitoring
+ SRE Agent usage
+ applicable Red Hat licensing
```

Deallocation reduces VM compute charges but does not remove disks or other
always-provisioned resources. Keeping the lab longer increases ongoing charges.
Budgets and alerts are customer decisions; the package does not create a billing
cap or claim that a trial waives Azure charges.

## Operational choices

- Keep trusted HTTPS for private MCP; do not disable certificate checks.
- Use an operator-controlled DNS delegation, with no dependency on a particular
  external DNS provider.
- Keep both response identities separate and demonstrate the approval boundary.
- Use one fault at a time; a successful AAP job is not sufficient recovery evidence.
- Review capacity and service availability for the selected subscription/region.

## References

- [Azure pricing calculator](https://azure.microsoft.com/en-us/pricing/calculator/)
- [Azure SRE Agent pricing](https://azure.microsoft.com/en-us/pricing/details/sre-agent/)
- [Azure Bastion pricing](https://azure.microsoft.com/en-us/pricing/details/azure-bastion/)
- [Azure Monitor pricing](https://azure.microsoft.com/en-us/pricing/details/monitor/)
- [Red Hat AAP](https://www.redhat.com/en/technologies/management/ansible)
