# Configure AAP execution boundaries

[Back to the use case](../README.md)

The [configuration playbook](../demo/aap/configure-aap.yml) creates the fictional
Contoso organization, inventories, source project, job templates, roles and two
service accounts. Run it on the AAP host as `aapadmin`, from the home directory,
not the installer directory whose logging could capture newly displayed tokens.

## Configure the source project

Use your reviewed **showcase repository**. AAP checks out the repository root;
templates live under `Tools/azure-sre-aap/demo/aap/playbooks`.
Relative helper/template paths remain inside `demo/aap`.

```bash
cd ~
read -rp 'Configured DNS zone: ' LAB_DOMAIN
read -rp 'Reviewed showcase HTTPS GitHub repository URL: ' LAB_REPO_URL
export LAB_DOMAIN LAB_REPO_URL
ANSIBLE_COLLECTIONS_PATH=$(echo ~/ansible-automation-platform-containerized-setup-bundle-2.7-*/collections) \
  ansible-playbook -i localhost, ~/configure-aap.yml
```

Defaults: branch `main`, public repository, project prefix
`Tools/azure-sre-aap/demo`. Override a different reviewed branch with
`-e repo_branch=YOUR_BRANCH`. If the source is private, add `-e repo_private=true`
and supply a fine-grained PAT with **Contents: read-only** on that one repository
when prompted. An empty PAT retains an existing credential; a first private
setup requires one. Public projects do not attach a source credential.

Do not give the agent GitHub write permissions; it does not maintain this project.
The playbook validates required configuration before contacting AAP and has no
fallback to a previous lab repository or domain.

## Objects and grants

| Identity / object | Allowed | Not allowed |
| --- | --- | --- |
| `svc-sre-std` | DIAG templates, STANDARD config/firewall/log-level repairs; view selected change history | NORMAL delete, presenter reset/change launch, ad-hoc inventory access |
| `svc-sre-normal` | NORMAL delete template only | STANDARD repairs, presenter templates, ad-hoc operations |
| `Contoso Lab Playbooks` | Reviewed Git project revision | An implicit dependency on another checkout |
| `Contoso Lab` inventory | AAP/MCP platform hosts and fictional workload groups | Production hosts |
| Presenter/admin | Explicit baseline, fault-injection and setup templates | Unreviewed use against a production inventory |

Launch-only role definitions contain `view_jobtemplate` and
`execute_jobtemplate`; no organization administrator role is granted.
The STANDARD launch permission also permits equivalent operations such as
relaunching an already-authorized template; RBAC is not a per-click approval
mechanism. The separate NORMAL connector's tool policy provides that gate.

## Gateway tokens

On first setup, the playbook creates one verified write-scope token per service
account. Write scope is required to launch jobs, but does not bypass AAP RBAC.
It checks each token's owner and visible templates before displaying it.
Failed verification revokes new tokens and stops.

Copy each token directly into its named connector secret field:

- `aap-job-management`: `svc-sre-std`
- `aap-normal-changes`: `svc-sre-normal`

Tokens are shown once. Do not capture the output in logs or screenshots.
Reruns keep existing tokens. For deliberate rotation, rerun with
`-e rotate_token=true` or `-e rotate_normal_token=true`, then update the matching
connector and test in a fresh chat. Token lifetime is governed by AAP/customer
policy, not a lab deadline.

## Verify before incident response

1. Confirm the project sync succeeds and every template resolves to its included
   playbook under the nested showcase path.
2. Run a read-only host-health template as the presenter.
3. Follow [SRE Agent setup](../sre-agent-assets/sre-agent-setup.md) and verify that
   the agent launches the same diagnostic under `svc-sre-std`.
4. Confirm attempts to launch a presenter-only template or ad-hoc command are
   refused. Do not repair a failure by granting broad privileges.
5. Prove NORMAL deletion waits for approval before enabling scenario B.

After code changes, sync the project again. AAP does not execute uncommitted
workstation files.
