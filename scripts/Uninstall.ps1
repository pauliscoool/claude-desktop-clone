<#
.SYNOPSIS
    Removes the "Claude (Account 2)" shortcuts, dashboard and generated icons. Your main Claude is never touched.

.PARAMETER RemoveData
    Also deletes the second account's profile (%APPDATA%\Claude-Account2): signs it out and clears its history.
#>
param([switch]$RemoveData)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\Common.ps1')

# Stop the hidden launcher, the dashboard (and its Edge window) and the second Claude window so nothing is locked.
Get-CimInstance Win32_Process | Where-Object {
    ($_.Name -eq 'Claude.exe' -and $_.CommandLine -like '*Claude-Account2*') -or
    ($_.Name -eq 'powershell.exe' -and ($_.CommandLine -like '*Launch-Claude.ps1*' -or $_.CommandLine -like '*Dashboard.ps1*')) -or
    ($_.Name -eq 'msedge.exe' -and $_.CommandLine -like '*ClaudeAccount2*')
} | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

$paths = Get-ShortcutPaths
$shell = New-Object -ComObject WScript.Shell
$targets = @($paths.Desktop, $paths.StartMenu, $paths.Dashboard)
foreach ($p in $targets) { if (Test-Path $p) { Remove-Item $p -Force; "Removed: $p" } }
if (Test-Path $paths.PinnedDir) {
    Get-ChildItem $paths.PinnedDir -Filter *.lnk | Where-Object { $shell.CreateShortcut($_.FullName).Arguments -like '*Launch-Claude.ps1*' } |
        ForEach-Object { Remove-Item $_.FullName -Force; "Removed pinned item: $($_.Name)" }
}
if (Test-Path $script:DataDir) { Remove-Item $script:DataDir -Recurse -Force; "Removed: $script:DataDir" }
if ($RemoveData) {
    $data = Join-Path $env:APPDATA 'Claude-Account2'
    if (Test-Path $data) { Remove-Item $data -Recurse -Force; "Removed: $data" }
}
"Done."
