# Live validation checklist

[Back to the use case](../../README.md)

This is an unfilled acceptance checklist, not historical evidence. Offline
checks cannot certify a new Azure/AAP installation. Copy this checklist to an
approved private location; do not commit customer observations, identifiers,
logs, screenshots or tokens.

## Infrastructure and platform

- [ ] Costs, scope and deployment are explicitly approved.
- [ ] All offline tests pass on the copied package.
- [ ] Preflight passes for the configured resource group.
- [ ] Bastion login and private SSH work; no VM has a public IP.
- [ ] Private DNS and trusted HTTPS resolve the actual configured AAP/MCP hosts.
- [ ] Customer entitlement is valid; AAP and the dedicated MCP server are operational.
- [ ] AAP syncs the configured showcase repository and nested playbook paths.
- [ ] Certificates and credentials have an operator-owned renewal/rotation process.

## Execution boundary

- [ ] STANDARD and NORMAL connectors use different verified service-account tokens.
- [ ] DIAG jobs launch under the expected limited account.
- [ ] Agent launch of presenter-only jobs and ad-hoc execution is refused.
- [ ] NORMAL delete pauses for approval in Review mode.
- [ ] Denied approval produces no NORMAL job.
- [ ] The web custom agent cannot access the NORMAL connector.

## Scenarios

- [ ] Config fault: one matching repair; both backends recover.
- [ ] Firewall fault: one matching repair; both backends recover.
- [ ] Disk fault: read-only diagnosis, numbered options, human choice, one approval per delete.
- [ ] Protected paths are refused and files in use are skipped.
- [ ] Disk usage falls below 90% in Azure after approved actions.
- [ ] RCAs identify evidence and uncertainty without customer data.
- [ ] Each next run starts from a healthy, resolved baseline.

## Retention

- [ ] No lab deadline, expiry tags or automatic shutdown was introduced.
- [ ] The customer owns ongoing cost monitoring and resource retention.
- [ ] Real settings, outputs and credentials remain outside source control.
