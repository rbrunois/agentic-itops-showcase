# Scenario A: Contoso Storefront outage

[Back to the use case](../../README.md)

![Evidence-based diagnosis and one pre-approved repair](../../assets/web.svg)

## What this demonstrates

Two private RHEL web servers run nginx behind an internal Standard load balancer.
Its `/health` probe on port 80 raises a Sev1 alert when the combined backend
health falls below 25%. Azure Monitor Agent sends syslog to Log Analytics.

The agent must distinguish two faults and choose one matching repair:

| Fault injected by the presenter | Evidence | Permitted STANDARD repair |
| --- | --- | --- |
| Release moves nginx to port 8008 | Release history and listening-port/config evidence | Restore storefront config |
| Hardening removes HTTP from firewalld | Local health works, firewall lacks HTTP, rejected probe traffic | Restore web firewall |

## Prerequisites

Complete [AAP integration](../../aap-assets/aap-integration-setup.md) and
[agent setup](../../sre-agent-assets/sre-agent-setup.md).
Enable Autonomous mode for this scoped response plan only after explicitly
authorizing its STANDARD repairs. The web agent must have no NORMAL connector.

## Prepare a healthy baseline

1. As presenter, launch **Presenter - RESET - Storefront baseline** in AAP.
2. Verify both hosts report `storefront 2.4.0 healthy on port 80`.
3. From the jumpbox, open the deployed `storefrontFqdn` from local outputs.
   The page should load and `/health` return `OK`.
4. Wait for the alert to resolve. Initial provisioning can alert before nginx is configured.

## Run one variant

| Step | Presenter action | Expected observation |
| --- | --- | --- |
| Inject | Launch **Contoso - RELEASE - Storefront 2.4.1** OR **Contoso - HARDENING - Web firewall baseline** | Storefront unavailable; never combine both faults |
| Detect | Watch Azure Monitor and SRE Agent incidents | Sev1 alert matches the scoped response plan |
| Investigate | Observe the custom agent | Probe metrics, change history and DIAG evidence identify the failing layer |
| Repair | No further action after pre-authorization | One matching STANDARD job launched by `svc-sre-std` |
| Verify | Check application and incident | Both backends healthy, page restored, alert resolved |
| Explain | Read the RCA | Cause supported by evidence, timeline, job references and follow-up |

Telemetry and alert evaluation are asynchronous; do not promise a fixed recovery
time. Record actual times in a private local validation record.

## Reset between demonstrations

The presenter launches **Presenter - RESET - Storefront baseline**, verifies
health, and waits for alert resolution. The agent cannot launch this reset.
This restores the workload; it does not remove any Azure infrastructure.

## Acceptance

- No SSH, Run Command, broad Azure writes or presenter job launch by the agent.
- Exactly one matching repair; if evidence is ambiguous or repair fails, stop.
- Azure recovery evidence, not merely a successful AAP job.
- An RCA using fictional workload labels and no customer identifiers.

## Troubleshooting

| Symptom | Next check |
| --- | --- |
| No alert | Both backend probe states, alert rule enabled state and evaluation delay |
| No incident thread | Scope, Sev1/title filter and Azure Monitor connection |
| No useful syslog | AMA health, collection rule and outbound connectivity |
| Wrong playbook revision | Sync **Contoso Lab Playbooks** |
| Repair fails | Read DIAG output; restore the known baseline before another single fault |
| Tool appears missing | Verify a real connector call and token in a new chat; do not grant more rights |
