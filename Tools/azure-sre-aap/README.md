# Azure SRE Agent + Red Hat AAP

**Azure SRE Agent investigates and decides. Red Hat Ansible Automation Platform
(AAP) executes approved automation.**

![Azure SRE Agent, private MCP connectivity, AAP and the two fictional workloads](assets/architecture.svg)

| | |
| --- | --- |
| **What it is** | A private, self-contained incident-response demo for ITOps and SRE teams |
| **What it demonstrates** | Evidence-based diagnosis, bounded autonomous repair, and human-approved disk cleanup |
| **Execution boundary** | The agent has no SSH or VM write tools; AAP identities and job-template permissions enforce its capabilities |
| **Demo workloads** | Fictional Contoso Storefront and Contoso Orders |
| **Status** | Runnable demo package with offline checks. A new customer deployment still requires the live validation checklist |
| **Lifetime** | Customer-controlled. No fixed end date, expiry tags, scheduled shutdown, or automatic resource removal |

> [!WARNING]
> This demo deploys billable resources and includes deliberate fault injection.
> Use a dedicated, non-production environment. Approve deployment and each
> presenter action before running it. Do not target production inventory.

## Contents

- [Why this exists](#why-this-exists)
- [How it works](#how-it-works)
- [What's in this workspace](#whats-in-this-workspace)
- [Prerequisites](#prerequisites)
- [Procedure](#procedure)
- [Safety and approvals](#safety-and-approvals)
- [Expected output](#expected-output)
- [Sample output](#sample-output)
- [Costs and resource retention](#costs-and-resource-retention)
- [Limitations](#limitations)
- [References](#references)

## Why this exists

Giving an agent an unrestricted shell makes incident response difficult to
govern. This example separates investigation from execution: Azure telemetry
explains the incident, the agent selects an appropriate action, and AAP runs a
reviewed template under an auditable identity.

| Scenario | Trigger | Decision and execution | Guide |
| --- | --- | --- | --- |
| **A. Storefront outage** | Internal load balancer reports both backends unhealthy | The operator enables a pre-approved response plan; the agent selects one matching STANDARD repair and verifies recovery | [Web outage](demo/docs/scenario-a-web-outage.md) |
| **B. Orders disk pressure** | Application log volume exceeds 90% usage | The agent investigates; a human selects paths; every NORMAL delete launch needs approval | [Disk pressure](demo/docs/scenario-b-disk-pressure.md) |

## How it works

1. **Detect:** Azure Monitor opens an incident from workload telemetry.
2. **Investigate:** SRE Agent correlates metrics, logs, AAP job history and
   read-only diagnostic jobs.
3. **Authorize:** STANDARD repairs are explicitly pre-approved for scenario A.
   Scenario B stays in Review mode and pauses for human choice and deletion approval.
4. **Execute:** AAP runs only templates granted to the connector's service account.
5. **Verify:** The agent checks Azure recovery signals and prepares an executive
   root-cause analysis (RCA), rather than treating a successful job as proof of recovery.

The private architecture uses Bastion, a Windows jumpbox, RHEL AAP/MCP hosts,
private DNS, a private Key Vault, NAT egress, Log Analytics, and dedicated
scenario subnets. See the [architecture inventory](assets/architecture.md).

## What's in this workspace

```text
azure-sre-aap/
|-- README.md
|-- assets/                # Six diagrams: SVG, PNG, Mermaid and Excalidraw
|-- sre-agent-assets/      # Agent definitions, tool policy, setup and test prompts
|-- aap-assets/            # Red Hat prerequisites, platform install and integration
`-- demo/
    |-- aap/              # Configuration, playbooks, templates and workload helpers
    |-- infra/            # Bicep modules and environment-based parameters
    |-- tools/            # Scoped operations and diagram rendering
    |-- tests/            # Offline checks
    `-- docs/             # Rebuild, scenarios, cost model and live checklist
```

| Area | Start here |
| --- | --- |
| Infrastructure and operation | [Rebuild and operate](demo/docs/rebuild.md) |
| AAP platform | [Prerequisites](aap-assets/redhat-prerequisites.md), [installation](aap-assets/aap-install.md) |
| AAP permissions and source project | [Integration setup](aap-assets/aap-integration-setup.md) |
| SRE Agent | [Instructions](sre-agent-assets/sre-agent-instructions.md), [setup](sre-agent-assets/sre-agent-setup.md), [test prompts](sre-agent-assets/test-prompts.md) |
| Acceptance | [Live validation checklist](demo/docs/validation-checklist.md) |

## Prerequisites

- A dedicated Azure subscription and permission to deploy the documented
  resources and narrowly scoped role assignments.
- An approved supported region with quota for six VMs and SRE Agent availability.
  The tooling supports Sweden Central, Spain Central and Belgium Central; availability
  must be verified for the customer's subscription.
- A Windows workstation with PowerShell 7, Azure CLI with Bicep, OpenSSH and Git.
  Node.js is needed for local diagram tests; Microsoft Edge is used only to export PNGs.
- A valid Red Hat entitlement and an AAP 2.7 containerized bundle containing MCP.
  Installers and subscription manifests are not distributed here.
- An operator-controlled public DNS zone and trusted certificates for private
  AAP/MCP endpoints. `lab.contoso.example` in illustrations is not deployable.
- Review of the [billable resources and cost model](demo/docs/plan-and-cost.md).

## Procedure

1. From the showcase repository root, enter the demo directory:

   ```powershell
   Set-Location .\Tools\azure-sre-aap\demo
   ```

2. Follow [Rebuild and operate](demo/docs/rebuild.md) to initialize local scope,
   compile, validate, review the Azure what-if, and explicitly approve deployment.
3. [Install AAP and MCP](aap-assets/aap-install.md), then
   [configure AAP](aap-assets/aap-integration-setup.md) from your reviewed showcase
   repository. Its project paths include `Tools/azure-sre-aap/demo`.
4. [Connect SRE Agent](sre-agent-assets/sre-agent-setup.md). Prove the read-only
   gate and approval boundary before enabling incident response.
5. Run the [web](demo/docs/scenario-a-web-outage.md) and
   [disk](demo/docs/scenario-b-disk-pressure.md) scenarios separately.

Local checks, from the demo directory, require no Azure login or deployment:

```powershell
pwsh -File .\tools\lab.ps1 build
pwsh -File .\tests\safety.tests.ps1
node .\tools\render-diagrams.mjs --check
node --test .\tests\diagrams.test.mjs .\tests\package.test.mjs
```

## Safety and approvals

![Separate STANDARD and NORMAL identities and approval boundaries](assets/governance.svg)

- Runtime tenant/subscription IDs come only from explicit, ignored local
  configuration. This package contains no customer's environment inventory.
- Azure scope, resource ownership and installation generation are checked before
  mutations. The scripts do not adopt an existing resource group during initialization.
- The main agent starts in **Review** with **Low** access. Resource investigation
  uses reader roles. Azure Monitor incident onboarding may additionally assign
  Monitoring Contributor for acknowledging/resolving alerts; review that separately.
- `svc-sre-std` can launch diagnostics and STANDARD repairs.
  `svc-sre-normal` can launch the NORMAL delete template only.
- Disk deletion requires both human-selected paths and approval at launch.
  Protected system paths, mount points and files in use are refused or skipped.
- Presenter reset/change jobs are not launchable by either agent identity.
- Never add SSH, Run Command, unrestricted CLI writes or public MCP fallback.
- Keep secrets in approved secret stores, not Git, reports, screenshots or chat.
  Keep real deployment outputs and validation records local.

## Expected output

Scenario A restores the storefront with one matching repair and an observed
healthy load-balancer probe. Scenario B frees only approved paths and confirms
the application volume is below 90%. Both produce auditable AAP jobs and an RCA
that separates evidence, conclusions and follow-up actions.

## Sample output

**Synthetic illustration, not a recorded customer run:**

| Field | Example |
| --- | --- |
| Incident | Contoso Storefront unavailable |
| Evidence | Both probes unhealthy; nginx responds locally; HTTP missing from firewalld |
| Decision | Apply the pre-approved firewall repair only |
| Execution | STANDARD job 104 completed |
| Verification | Both probes healthy; alert resolved |
| Follow-up | Demo operations team reviews the hardening template |

Reports use fictional workload labels, not tenant IDs, subscription IDs,
personal data, raw sensitive logs or full resource IDs.

## Costs and resource retention

The customer decides how long to retain the environment. Nothing here enforces
a lab deadline or performs automatic cleanup. Resource removal is a separate
customer-controlled operation, outside this package's scripts.

VMs can be stopped and started explicitly using the [operations guide](demo/docs/rebuild.md).
Deallocation does not eliminate storage, network, monitoring or agent charges.
Certificates, Red Hat entitlement and credentials still require normal renewal
and rotation; removing a lab deadline does not make them permanent.

## Limitations

- This is a demonstration, not a supported production platform or high-availability design.
- DPAPI and clipboard helpers require Windows. AAP installation and execution run on Linux.
- Offline checks do not prove cloud capacity, entitlement, certificate issuance,
  MCP connectivity or successful live incident handling.
- SRE Agent is evolving; portal labels and tool availability can change.
- AAP executes the last synced project revision. Sync after changing playbooks.
- The synthetic `10.42.0.0/16` address plan must not overlap any connected networks.
  Address-plan customization requires coordinated Bicep/NSG changes.

## References

- [Azure SRE Agent](https://learn.microsoft.com/azure/sre-agent/)
- [Azure Bastion](https://learn.microsoft.com/azure/bastion/bastion-overview)
- [Azure Monitor Agent](https://learn.microsoft.com/azure/azure-monitor/agents/azure-monitor-agent-overview)
- [AAP 2.7 documentation](https://docs.redhat.com/en/documentation/red_hat_ansible_automation_platform/2.7)
- [Red Hat AAP trial](https://www.redhat.com/en/technologies/management/ansible/trial)
