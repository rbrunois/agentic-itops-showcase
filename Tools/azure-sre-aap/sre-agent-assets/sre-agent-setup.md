# Connect Azure SRE Agent to AAP

[Back to the use case](../README.md)

Complete [AAP integration](../aap-assets/aap-integration-setup.md) first.
The deployment creates the main SRE Agent in **Review**, with **Low** access
and VNet egress. Remote/public MCP fallback stays disabled.

## 1. Connect the two identities

In the deployed agent's **Builder > Connectors**, add two Streamable-HTTP MCP
connectors using the same private endpoint:

```text
https://mcp.<your-controlled-zone>:8448/mcp/job_management
```

| Connector name (must match exactly) | Bearer token |
| --- | --- |
| `aap-job-management` | Verified token for `svc-sre-std` |
| `aap-normal-changes` | Verified token for `svc-sre-normal` |

Select the MCP toolsets, save, and verify an authenticated template-list call.
Connected status by itself proves neither token validity nor correct RBAC.
Do not paste tokens into agent chat.

## 2. Apply the global tool policy

[tool-permissions.json](tool-permissions.json) allows STANDARD launches, asks
for every NORMAL delete launch, and denies NORMAL relaunch/schedule/ad-hoc
alternatives. Apply it in **Build + setup > Extensions > Tools > Advanced
permissions**, then read it back.

On a new demo instance where the UI cannot save its first policy, the following
explicit operator action uses the configured local scope. Run it from
`Tools\azure-sre-aap\demo` only after approval. It writes the package policy to
that instance; review any existing custom policy before replacing permissions.

```powershell
$s = Get-Content .\local.settings.json -Raw | ConvertFrom-Json -AsHashtable
. .\tools\Lab.Common.ps1
Set-LabConfiguration $s
Assert-LabSettings $s
Assert-LabContext
$agent = Invoke-LabAz -Arguments @(
    'resource', 'show', '--resource-group', $LabGroup,
    '--resource-type', 'Microsoft.App/agents', '--name', "sre-$LabId",
    '--api-version', '2026-07-01'
)
$endpoint = $agent.properties.agentEndpoint.TrimEnd('/')
$grant = Invoke-LabAz -Arguments @('account', 'get-access-token',
    '--resource', 'https://azuresre.dev', '--tenant', $LabTenant)
$token = ConvertTo-SecureString $grant.accessToken -AsPlainText -Force
$grant = $null
try {
    $policy = Get-Content ..\sre-agent-assets\tool-permissions.json -Raw
    Invoke-RestMethod -Method Put -Uri "$endpoint/api/v2/agent/settings/global" `
        -Authentication Bearer -Token $token -Headers @{ 'If-Match' = '*' } `
        -ContentType 'application/json' -Body $policy | Out-Null
    $saved = Invoke-RestMethod -Uri "$endpoint/api/v2/agent/settings/global" `
        -Authentication Bearer -Token $token
    if ('aap-normal-changes_job_templates_launch_create' -notin $saved.permissions.ask) {
        throw 'NORMAL launch approval policy was not confirmed.'
    }
} finally { $token = $null }
```

**Review mode is mandatory for scenario B.** An Ask policy in an Autonomous
response does not provide the intended human gate.

## 3. Import the custom agents

In **Workflows > Agent Canvas**, create each custom agent using its YAML file,
then select tools and save:

| Custom agent | AAP tools | Built-in tools |
| --- | --- | --- |
| `web-responder` | `aap-job-management` tools only | `QueryLogAnalyticsByWorkspaceId`, `RunAzCliReadCommands` |
| `disk-responder` | STANDARD tools plus exactly four NORMAL tools listed below | The same read-only built-ins |

The four NORMAL tools are `job_templates_list`, `job_templates_launch_create`,
`jobs_retrieve`, and `jobs_stdout_retrieve`. Do not select all tools from both
connectors: unnecessary tool volume can defer required tools. Tool counts can
change with the platform; verify names rather than a historical count.

The platform may provide `SaveReport`. If unavailable, the agent returns the RCA
in the thread instead. Avoid importing the presenter runbooks as diagnostic
knowledge; this demo is intended to show investigation from telemetry and job evidence.

## 4. Connect Azure Monitor and response plans

Use **Incidents > Triggers & response plans** to connect Azure Monitor.
Resource investigation remains reader-scoped to the demo resource group.
The incident platform may assign **Monitoring Contributor at subscription
scope** for acknowledge/resolve operations. Review this permission; it is not
permission for VM changes. Preflight permits precisely that documented addition.

| Plan | Alert filter | Custom agent | Autonomy |
| --- | --- | --- | --- |
| `storefront-outage` | Sev1; title contains `Contoso Storefront`; only this demo scope | `web-responder` | Autonomous only after the gate tests and explicit pre-authorization |
| `orders-disk` | Sev2; title contains `Contoso Orders`; only this demo scope | `disk-responder` | Review |

Restrict the monitored scope to the dedicated demo resources. Enable repeated
investigation only when deliberately rehearsing repeated alerts.

Start with [test prompts](test-prompts.md). If a required refusal or approval
does not occur, disable the response plan and correct the permissions before
injecting another fault. Never broaden rights to make a demonstration pass.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| MCP timeout or certificate error | Private DNS, NSGs, VNet egress and trusted certificate; never disable TLS checks |
| Tools listed but calls fail | Token identity/rotation; test a real call in a fresh chat |
| No incident thread | Azure Monitor connection, response-plan enabled state, scope, severity and title filter |
| Delete launches without approval | Stop the scenario; verify Review mode and the global Ask policy |
| Approval cannot reach the user | Invoke the actual custom agent with `/agent`; do not delegate NORMAL execution |
| YAML change has no effect | Save the updated definition/tool selection and use a new thread |
