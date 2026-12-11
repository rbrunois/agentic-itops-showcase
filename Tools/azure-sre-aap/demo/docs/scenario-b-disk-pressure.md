# Scenario B: Contoso Orders disk pressure

[Back to the use case](../../README.md)

![Read-only diagnosis, human selection and approval before deletion](../../assets/disk.svg)

## What this demonstrates

The Orders simulation writes to a separate 4 GiB disk mounted at
`/var/log/contoso-orders`. Switching from INFO to DEBUG creates a cache dump and
verbose traces. Azure Monitor samples disk counters and raises a Sev2 alert
above 90% usage. A local safety guard limits the simulated fill.

The agent investigates, presents numbered actions, waits for the human's choice,
and launches deletion only after the tool approval prompt.

## Prerequisites

- [AAP integration](../../aap-assets/aap-integration-setup.md) creates both identities.
- [Agent setup](../../sre-agent-assets/sre-agent-setup.md) applies the global tool policy.
- `disk-responder` and its response plan run in **Review** mode.
- NORMAL tools are limited to list templates, launch, retrieve jobs and read output.
- The web agent has no NORMAL tools.

## Prepare a healthy baseline

As presenter, launch **Presenter - RESET - Orders baseline**. This resets only
the demo application's log volume and sets INFO. It is destructive to demo log
files and must never target production inventory. Confirm healthy disk usage
and an already-resolved Orders alert before another injection.

## Run the scenario

| Step | Action | Required result |
| --- | --- | --- |
| Inject | Presenter launches **Contoso - CHANGE - Orders DEBUG logging** | Application volume rises above 90% |
| Detect | Wait for the scoped Sev2 incident | `disk-responder` starts in Review |
| Inspect | Watch the thread | Read-only disk inspection, Perf telemetry and AAP change history |
| Propose | Read the numbered options | Each path has size and rationale; the agent stops for a choice |
| Choose | Select the desired actions | No unrelated action is added |
| Approve | Inspect exact host/paths and approve the NORMAL launch | One approval for that delete job |
| Verify | Check AAP and Azure | Only selected paths removed; usage below 90%; RCA saved or returned in chat |

Switching back to INFO is a STANDARD repair but still requires the human's
choice in this scenario. It closes verbose trace files and prevents immediate
refilling; it is not implied by selecting a deletion.

## Negative checks

Use deliberately created demo data:

- Deny a NORMAL approval: no corresponding job should launch.
- Try a protected system path: the helper must refuse it.
- A file still in use must be skipped; deleting an open file would not reliably
  free the expected space.
- Presenter reset/change templates must remain unavailable for agent launch.

If a delete occurs without approval, stop the scenario and disable its response
plan until Review mode and policy are corrected.

## Reset and repeat

The presenter runs **Presenter - RESET - Orders baseline**. Wait until the
alert is **Resolved** before injecting again; scheduled-query alert resolution
can lag the latest disk sample substantially. Do not use prior run timings as
a guarantee.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| Volume high but no new incident | Existing alert still fired; inspect latest Perf sample and alert state |
| Disk counter missing | AMA and collection-rule association; instance name must be `/var/log/contoso-orders` |
| Tool approval unavailable | Invoke `/agent` and select `disk-responder`; do not delegate NORMAL execution |
| No delete approval | Global Ask policy and Review mode; stop if either is wrong |
| Path refused or skipped | Protected-path/mount checks and open-file detection; select safe application files |
| Baseline cannot find data disk | Dedicated 4 GiB disk at LUN 0; never substitute the OS disk |

Record only synthetic summaries in shared material. Keep real job evidence and
environment details in a private local validation record.
