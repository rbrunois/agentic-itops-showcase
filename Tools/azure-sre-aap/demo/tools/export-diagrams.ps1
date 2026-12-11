#requires -Version 7.0
[CmdletBinding()]
param(
    [string]$EdgePath = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe"
)
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$assets = [IO.Path]::GetFullPath((Join-Path $root '..\assets'))
if (-not (Test-Path -LiteralPath $EdgePath)) { throw 'Microsoft Edge not found. Specify its executable with -EdgePath.' }
& node (Join-Path $PSScriptRoot 'render-diagrams.mjs')
if ($LASTEXITCODE -ne 0) { throw 'Diagram generation failed.' }
$profile = Join-Path ([IO.Path]::GetTempPath()) "showcase-diagrams-$([guid]::NewGuid().ToString('N'))"
try {
    foreach ($name in @('architecture', 'foundation', 'aap-platform', 'web', 'disk', 'governance')) {
        $target = Join-Path $assets "$name.png"
        $uri = [uri]::new((Join-Path $assets "$name.svg")).AbsoluteUri
        # A fresh file prevents an unsuccessful export from passing on a stale PNG.
        if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target }
        $imageProfile = Join-Path $profile ([guid]::NewGuid().ToString('N'))
        $start = [Diagnostics.ProcessStartInfo]::new($EdgePath)
        $start.UseShellExecute = $false
        foreach ($argument in @('--headless=new', '--disable-gpu', '--disable-background-networking',
                '--no-first-run', '--no-default-browser-check', '--hide-scrollbars',
                '--force-device-scale-factor=1', '--window-size=1600,900',
                "--user-data-dir=$imageProfile", "--screenshot=$target", $uri)) {
            $start.ArgumentList.Add($argument)
        }
        $renderer = [Diagnostics.Process]::Start($start)
        $timer = [Diagnostics.Stopwatch]::StartNew()
        $complete = $false
        while ($timer.Elapsed.TotalSeconds -lt 30 -and -not $complete) {
            if (Test-Path -LiteralPath $target) {
                $bytes = [IO.File]::ReadAllBytes($target)
                $complete = $bytes.Length -ge 12 -and
                    [Text.Encoding]::ASCII.GetString($bytes, $bytes.Length - 8, 4) -eq 'IEND'
            }
            if (-not $complete) { Start-Sleep -Milliseconds 250 }
        }
        if (-not $complete) { throw "PNG export timed out or was incomplete: $target" }
        # Edge can retain a background process after writing a complete screenshot.
        if (-not $renderer.HasExited) {
            try {
                Stop-Process -Id $renderer.Id -ErrorAction Stop
            } catch {
                if (-not $renderer.HasExited) { throw }
            }
            if (-not $renderer.WaitForExit(10000)) { throw "Edge did not exit after rendering: $target" }
        }
        Write-Host "Exported $name.png"
    }
    & node --test (Join-Path $root 'tests\diagrams.test.mjs')
    if ($LASTEXITCODE -ne 0) { throw 'Export validation failed.' }
} finally {
    $processes = Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" |
        Where-Object { $_.CommandLine -and $_.CommandLine.Contains($profile) }
    foreach ($process in $processes) {
        try {
            Stop-Process -Id $process.ProcessId -ErrorAction Stop
        } catch {
            if (Get-Process -Id $process.ProcessId -ErrorAction SilentlyContinue) { throw }
        }
        try {
            Wait-Process -Id $process.ProcessId -Timeout 10 -ErrorAction Stop
        } catch {
            if (Get-Process -Id $process.ProcessId -ErrorAction SilentlyContinue) { throw }
        }
    }
    $remaining = Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" |
        Where-Object { $_.CommandLine -and $_.CommandLine.Contains($profile) }
    if ($remaining) { throw "Edge still has processes using the disposable profile: $($remaining.ProcessId -join ', ')" }
    if (Test-Path -LiteralPath $profile) { Remove-Item -LiteralPath $profile -Recurse -Force }
}
