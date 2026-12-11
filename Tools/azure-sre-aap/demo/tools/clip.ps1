#requires -Version 7.0
<#
.SYNOPSIS
Copies one lab item to this trusted laptop's clipboard for a single paste into the Bastion session, then clears it.

.DESCRIPTION
For an approved transfer from a Windows workstation, secrets travel from DPAPI-protected local copies
through the Bastion clipboard. The text is excluded
from Windows clipboard history and cloud clipboard, and is cleared after -Seconds (or on Ctrl+C) unless it changed.

.EXAMPLE
.\tools\clip.ps1 aap-key
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [ValidateSet('aap-key', 'jumpbox-password', 'aap-admin-password', 'inventory-script', 'configure-aap')]
    [string]$Item,
    [ValidateRange(10, 600)]
    [int]$Seconds = 90,
    [string]$SettingsPath = (Join-Path $PSScriptRoot '..\local.settings.json')
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Lab.Common.ps1')
if (-not (Test-Path -LiteralPath $SettingsPath)) { throw 'Initialize local settings before using the clipboard helper.' }
Set-LabConfiguration (Get-Content -LiteralPath $SettingsPath -Raw | ConvertFrom-Json -AsHashtable)

$text = switch ($Item) {
    'aap-key' { Read-LabProtectedText -Path (Join-Path $LabSecretDir 'aap-ssh-key.dpapi') }
    'jumpbox-password' { Read-LabProtectedText -Path (Join-Path $LabSecretDir 'jumpbox-password.dpapi') }
    'aap-admin-password' {
        $path = Join-Path $LabSecretDir 'aap-admin-password.dpapi'
        if (-not (Test-Path -LiteralPath $path)) { Write-Host 'Generating a new AAP admin password in scoped DPAPI storage. Also save it in your password manager.' }
        Get-LabGeneratedSecret -Path $path
    }
    'inventory-script' { Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\aap\make-inventory.sh') -Raw }
    'configure-aap' { Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\aap\configure-aap.yml') -Raw }
}
if (-not $text) { throw "No local source for '$Item' on this machine." }
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    throw 'Run this from an ordinary pwsh window; the clipboard needs a single-threaded apartment.'
}

Add-Type -AssemblyName System.Windows.Forms
function New-ClipboardFlag { [IO.MemoryStream]::new([BitConverter]::GetBytes([int]0)) }
$data = [Windows.Forms.DataObject]::new()
$data.SetText($text, [Windows.Forms.TextDataFormat]::UnicodeText)
# Windows honors these registered formats: never add this value to clipboard history or cloud clipboard.
$data.SetData('CanIncludeInClipboardHistory', (New-ClipboardFlag))
$data.SetData('CanUploadToCloudClipboard', (New-ClipboardFlag))
[Windows.Forms.Clipboard]::SetDataObject($data, $true)
Write-Host "Copied '$Item'. Paste it inside the Bastion session within $Seconds seconds (allow clipboard access if Edge asks)."

try {
    for ($left = $Seconds; $left -gt 0; $left--) {
        Write-Progress -Activity "Clipboard holds '$Item'" -Status "Clearing in $left s" -SecondsRemaining $left
        Start-Sleep -Seconds 1
    }
} finally {
    Write-Progress -Activity "Clipboard holds '$Item'" -Completed
    if ([Windows.Forms.Clipboard]::ContainsText() -and [Windows.Forms.Clipboard]::GetText() -ceq $text) {
        [Windows.Forms.Clipboard]::Clear()
        Write-Host 'Clipboard cleared.'
    } else {
        Write-Host 'Clipboard already changed; left as is.'
    }
    $text = $null
}
