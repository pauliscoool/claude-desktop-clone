<#
.SYNOPSIS
    Removes the "Claude (Account 2)" shortcuts and generated icon. Your main Claude is never touched.

.PARAMETER RemoveData
    Also deletes the second account's profile (%APPDATA%\Claude-Account2): signs it out and clears its history.
#>
param([switch]$RemoveData)
$ErrorActionPreference = 'Stop'
$name = 'Claude (Account 2)'

# Stop the hidden launcher (and its Claude window) so files and the profile are not locked.
Get-CimInstance Win32_Process |
    Where-Object { ($_.Name -eq 'Claude.exe' -and $_.CommandLine -like '*Claude-Account2*') -or ($_.Name -eq 'powershell.exe' -and $_.CommandLine -like '*Launch-Claude.ps1*') } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

foreach ($p in (Join-Path ([Environment]::GetFolderPath('Desktop')) "$name.lnk"),
               (Join-Path ([Environment]::GetFolderPath('Programs')) "$name.lnk"),
               (Join-Path $PSScriptRoot 'claude-blue.ico')) {
    if (Test-Path $p) { Remove-Item $p -Force; "Removed: $p" }
}
if ($RemoveData) {
    $data = Join-Path $env:APPDATA 'Claude-Account2'
    if (Test-Path $data) { Remove-Item $data -Recurse -Force; "Removed: $data" }
}
"Done. If you pinned it to the taskbar, right-click the pinned icon and choose Unpin."
