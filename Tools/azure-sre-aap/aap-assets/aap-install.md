# Install AAP and the private MCP server

[Back to the use case](../README.md)

![Private AAP and MCP hosts, DNS and trusted HTTPS](../assets/aap-platform.svg)

Complete [infrastructure provisioning](../demo/docs/rebuild.md) and
[Red Hat prerequisites](redhat-prerequisites.md) first. These are manual,
approved installation steps, not commands run automatically by the agent.

| Execution context | Responsibility |
| --- | --- |
| Windows workstation, demo directory | Azure setup, ignored settings/outputs, protected key transfer |
| Private Windows jumpbox, via Bastion | Browser, approved source checkout, OpenSSH file transfer |
| AAP host, signed in as `aapadmin` | Certificate issuance, bundle installation and AAP configuration |

## 1. Delegate the chosen DNS zone

On the workstation, from the demo directory:

```powershell
$settings = Get-Content .\local.settings.json -Raw | ConvertFrom-Json
$outputs = Get-Content .\out\foundation.outputs.json -Raw | ConvertFrom-Json
$outputs.labDnsNameServers.value
```

Privately use the returned name servers to create an NS delegation for
`$settings.labDnsZone` at the customer's parent DNS provider. Do not copy
nameservers from another installation. Verify the delegation with a public
DNS resolver. Private DNS resolves hostnames to the demo VNet; public DNS is
for certificate validation, not public AAP host records.

## 2. Establish approved SSH access

Open the jumpbox through Bastion. In its PowerShell window, prepare this helper:

```powershell
function Save-DemoKey {
    $folder = Join-Path $HOME '.ssh'
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    $key = Join-Path $folder 'showcase-aap'
    if (Test-Path -LiteralPath $key) { throw 'A key already exists; verify it rather than overwriting it.' }
    $text = Get-Clipboard -Raw
    if (-not $text -or $text -notmatch '^-----BEGIN OPENSSH PRIVATE KEY-----') {
        throw 'Clipboard does not contain the approved SSH key.'
    }
    ($text.Trim() -replace "`r`n", "`n") + "`n" |
        Set-Content -LiteralPath $key -NoNewline -Encoding ascii
    icacls $key /inheritance:r /grant:r "${env:USERNAME}:(R)" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Key ACL setup failed. Do not continue.' }
    Set-Clipboard -Value ' '
    $text = $null
}
```

On the workstation, run `pwsh -STA -File .\tools\clip.ps1 aap-key`.
Click inside the Bastion session and **type** `Save-DemoKey`; copying another
command would overwrite the key on the clipboard.

On the jumpbox, set the zone and add these entries to its SSH configuration
without overwriting unrelated entries:

```text
Host aap mcp
  User aapadmin
  IdentityFile ~/.ssh/showcase-aap
  StrictHostKeyChecking accept-new
Host aap
  HostName aap.<your-controlled-zone>
Host mcp
  HostName mcp.<your-controlled-zone>
```

Replace both hostname placeholders with the configured zone. Validate private
resolution and SSH access to both hosts before proceeding:

```powershell
ssh aap 'cat /etc/redhat-release'
ssh mcp 'cat /etc/redhat-release'
```

## 3. Transfer reviewed sources and prepare storage

Use Git on the jumpbox to clone the reviewed showcase repository (install Git
through your approved process if necessary). Enter that checkout's
`Tools\azure-sre-aap\demo` directory. Do not clone the original lab repository.

```powershell
scp .\aap\grow-disks.sh aap:grow-disks.sh
scp .\aap\grow-disks.sh mcp:grow-disks.sh
scp .\aap\make-inventory.sh aap:make-inventory.sh
scp .\aap\configure-aap.yml aap:configure-aap.yml
scp "$HOME\.ssh\showcase-aap" aap:.ssh/id_ed25519
ssh aap 'chmod 600 ~/.ssh/id_ed25519; sed -i "s/\r$//" ~/grow-disks.sh ~/make-inventory.sh'
ssh mcp 'sed -i "s/\r$//" ~/grow-disks.sh'
ssh aap 'sudo bash ~/grow-disks.sh 14G 24G'
ssh mcp 'sudo bash ~/grow-disks.sh 8G 10G'
```

These disk operations modify only the new demo hosts. Review
[grow-disks.sh](../demo/aap/grow-disks.sh) before running it: it expands the
expected RHEL `rootvg` layout and assigns remaining capacity to `/home`.
Verify `/home`, `/tmp` and `/var` have room for the bundle and containers.
On the AAP host, verify SSH to the configured MCP hostname using the installed
key. Never use a different installation's key.

Download and verify the entitled bundle on the jumpbox using the prerequisite
guide, then transfer it:

```powershell
$bundle = Read-Host 'Path to the verified AAP bundle'
scp $bundle aap:aap-bundle.tar.gz
```

On the AAP host, run `sha256sum ~/aap-bundle.tar.gz` and compare it with the
publisher's checksum before extraction.

## 4. Issue a trusted certificate

On the AAP host, install a reviewed release of
[lego](https://github.com/go-acme/lego/releases), verify its published checksum,
and place the executable at `~/bin/lego`. Use the AAP VM's managed identity,
whose DNS rights are scoped to this lab's public DNS zone.

The following values come from the customer's ignored local configuration.
Read them interactively on the host; do not place real values in this document:

```bash
read -rp 'Configured tenant ID: ' AZURE_TENANT_ID
read -rp 'Configured subscription ID: ' AZURE_SUBSCRIPTION_ID
read -rp 'Configured resource group: ' AZURE_RESOURCE_GROUP
read -rp 'Configured DNS zone: ' LAB_DOMAIN
read -rp 'ACME contact email: ' ACME_EMAIL
export AZURE_TENANT_ID AZURE_SUBSCRIPTION_ID AZURE_RESOURCE_GROUP LAB_DOMAIN
export AZURE_AUTH_METHOD=msi AZURE_AUTH_MSI_TIMEOUT=10 AZURE_ZONE_NAME="$LAB_DOMAIN"
~/bin/lego run --accept-tos --email "$ACME_EMAIL" --dns azuredns \
  --domains "*.$LAB_DOMAIN" --key-type RSA2048 --path ~/lego \
  --dns.propagation.wait 90s
```

The public/private split DNS requires propagation to complete on public
nameservers even though the same zone is private from the VM. Do not retry
issuance repeatedly if validation fails. Public certificates expose their
DNS names through certificate transparency; use an approved lab zone.

Maintain renewal and redeploy renewed certificates to both gateway and MCP
using Red Hat's supported certificate-update procedure. No lab deadline
removes the need for normal certificate maintenance.

## 5. Install and activate

On the AAP host:

```bash
sudo dnf install -y ansible-core tmux
tmux new -s aap
tar xzf ~/aap-bundle.tar.gz -C ~
cd ~/ansible-automation-platform-containerized-setup-bundle-2.7-*/
export LAB_DOMAIN
bash ~/make-inventory.sh inventory-showcase.yml
ansible-playbook -i inventory-showcase.yml ansible.containerized_installer.install
```

In a new shell, set `LAB_DOMAIN` again. The inventory generator requires a real
configured domain, verifies certificate hostname coverage and matching key,
prompts twice for the AAP admin password, creates random internal passwords,
and refuses to overwrite an existing inventory. Keep it private with mode 600.
Use the password from your approved secret store or workstation helper consistently.

Complete Red Hat activation through the gateway at `https://aap.<your-zone>`.
Do not include installer logs, tokens, subscription manifests or inventory in Git.

## 6. Verify the private endpoints

From the jumpbox:

```powershell
$zone = Read-Host 'Configured DNS zone'
curl.exe -sS -o NUL -w "%{http_code}\n" "https://aap.$zone/api/gateway/v1/ping/"
curl.exe -sS -o NUL -w "%{http_code}\n" "https://mcp.${zone}:8448/mcp/job_management"
```

Expect a successful gateway ping and an unauthenticated MCP HTTP response.
Neither a certificate error nor a timeout is acceptable. An unauthenticated
MCP response proves connectivity only; validate token authorization next.

Next: [AAP integration setup](aap-integration-setup.md).
