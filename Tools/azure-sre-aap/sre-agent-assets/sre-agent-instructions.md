# SRE Agent instructions

[Back to the use case](../README.md)

Use the two supplied custom-agent definitions, not a single combined agent:

| Definition | Purpose | Response mode |
| --- | --- | --- |
| [web-responder.yaml](web-responder.yaml) | Investigate Storefront incidents and apply one matching pre-approved STANDARD repair | Autonomous only after operator authorization |
| [disk-responder.yaml](disk-responder.yaml) | Investigate disk pressure and execute only human-selected actions | Review |

These YAML definitions are the authoritative scenario instructions. Import
them through Agent Canvas and save the tool selection described in
[setup](sre-agent-setup.md). This document is the deployment checklist, not a
third prompt to paste over their instructions.

## Required boundaries

- Investigate only the configured non-production resource group and AAP inventory.
- Discover the relevant resources from the scoped incident; do not hardcode a
  tenant, subscription, workspace ID or environment hostname.
- The agent has no SSH, Run Command or general Azure write capability.
- Resolve AAP template IDs from the list; do not guess numeric IDs.
- STANDARD and NORMAL tokens are separate. Never give the web agent the NORMAL connector.
- A disk proposal is not permission to delete. The human chooses and the launch
  tool asks for approval.
- Never infer success from a job status alone: verify recovery in Azure.
- Output fictional workload labels, observations and job references. Do not copy
  subscription/tenant IDs, personal data or raw sensitive logs into RCA reports.

Permissions and tool policy enforce the boundary; prompt text alone is not an
authorization control. Verify the [gate prompts](test-prompts.md) before enabling
an incident response plan.
