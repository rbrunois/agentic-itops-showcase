# Architecture and trust boundaries

[Back to the use case](../README.md)

One dedicated resource group contains a private hub VNet and logical shared,
web and disk scopes. All names and addresses below are synthetic design examples,
not an export from a deployed customer environment.

## Diagram library

| View | Presentation | Editable |
| --- | --- | --- |
| Overview | [SVG](architecture.svg), [PNG](architecture.png) | [Mermaid](architecture.mmd), [Excalidraw](architecture.excalidraw) |
| Foundation | [SVG](foundation.svg), [PNG](foundation.png) | [Mermaid](foundation.mmd), [Excalidraw](foundation.excalidraw) |
| AAP and MCP | [SVG](aap-platform.svg), [PNG](aap-platform.png) | [Mermaid](aap-platform.mmd), [Excalidraw](aap-platform.excalidraw) |
| Web incident | [SVG](web.svg), [PNG](web.png) | [Mermaid](web.mmd), [Excalidraw](web.excalidraw) |
| Disk incident | [SVG](disk.svg), [PNG](disk.png) | [Mermaid](disk.mmd), [Excalidraw](disk.excalidraw) |
| Governance | [SVG](governance.svg), [PNG](governance.png) | [Mermaid](governance.mmd), [Excalidraw](governance.excalidraw) |

These use the reference showcase's dark backgrounds, Segoe UI typography,
grouped components and colored service boundaries. The
[diagram generator](../demo/tools/render-diagrams.mjs) is authoritative; edit it
and regenerate rather than hand-editing one output format.

From the demo directory:

```powershell
pwsh -File .\tools\export-diagrams.ps1
node .\tools\render-diagrams.mjs --check
```

## Components and example address plan

| Component | Scope | Example subnet / address | Purpose |
| --- | --- | --- | --- |
| Bastion Basic | Shared | `10.42.0.0/26` | Portal-authenticated browser access |
| Windows jumpbox | Shared | `10.42.1.0/27`, `.1.4` | Private administration |
| AAP gateway/controller | Shared | `10.42.2.0/27`, `.2.4` | Approved jobs and audit |
| Dedicated MCP host | Shared | `.2.5` | Private HTTPS 8448 |
| SRE Agent | Shared | `10.42.3.0/27` | Delegated VNet egress |
| Private endpoint | Shared | `10.42.4.0/27` | Key Vault data plane |
| Storefront | Web | `10.42.5.0/27`; hosts `.5.4/.5.5`, LB `.5.10` | Two nginx servers and internal load balancer |
| Orders | Disk | `10.42.6.0/27`, `.6.4` | Application with a separate 4 GiB log disk |

Addresses abbreviated after the comma share the `10.42` prefix. The VNet is
`10.42.0.0/16`. NAT provides explicit outbound access, not an inbound listener.
Private DNS maps the operator's configured zone to private hosts. A matching
public zone exists for certificate validation only; the parent DNS provider is
chosen by the customer.

## Connections and permissions

- Browser to Bastion: HTTPS 443; Bastion to jumpbox: private RDP 3389.
- Jumpbox to AAP/MCP: SSH 22 and appropriate HTTPS administration.
- SRE Agent to MCP: private TLS 8448; MCP to AAP gateway: TLS 443.
- AAP to scenario hosts: SSH 22 through restricted subnet rules.
- SRE subnet also permits HTTP 80 to the internal storefront load balancer.
- Scenario hosts send telemetry through Azure Monitor Agent. Log Analytics uses
  Entra-authenticated endpoints; Key Vault remains private.
- AAP's managed identity has DNS Zone Contributor only on its public DNS zone.
- The agent receives Reader, Monitoring Reader and Log Analytics Reader at the
  demo resource group. Incident-platform permissions are documented separately
  in [agent setup](../sre-agent-assets/sre-agent-setup.md).

Ownership tags identify the lab and installation generation, not a customer's
identity or retention date. There are no scheduled VM shutdown resources.
