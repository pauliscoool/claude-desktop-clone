# Launches Claude Desktop (Store/MSIX) with its own profile so a second account runs side by side,
# then stamps its windows with their own taskbar identity (separate button, coloured icon, pinnable).
# Electron keys its single-instance lock on --user-data-dir: a different dir means a separate window and login.
param([string]$ProfileDir = "$env:APPDATA\Claude-Account2")
. (Join-Path $PSScriptRoot 'lib\Common.ps1')

# Resolved on every launch because the WindowsApps path changes with each app update.
$pkg = Get-AppxPackage -Name Claude | Sort-Object Version -Descending | Select-Object -First 1
$exe = if ($pkg) { Join-Path $pkg.InstallLocation 'app\Claude.exe' }
if (-not $exe -or -not (Test-Path $exe)) {
    Add-Type -AssemblyName PresentationFramework
    [System.Windows.MessageBox]::Show("Claude Desktop not found. Install it from claude.ai/download.", 'Claude launcher') | Out-Null
    exit 1
}

# Must stay under %APPDATA%: Cowork's VM service looks for its image there, ignoring --user-data-dir.
New-Item -ItemType Directory -Force $ProfileDir | Out-Null
Start-Process $exe "--user-data-dir=`"$ProfileDir`""

Add-Type -Path (Join-Path $script:LibDir 'WinStamp.cs')
$relaunch = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $PSCommandPath
$deadline = (Get-Date).AddSeconds(60)
$seen = $false
$cfgTime = $null
$ico = $null
# Stays alive while this profile runs, to stamp any window Electron opens later and to follow colour changes
# made in the dashboard; exits when the profile closes.
while ($true) {
    $t = if (Test-Path $script:ConfigPath) { (Get-Item $script:ConfigPath).LastWriteTimeUtc }
    if ($t -ne $cfgTime) {
        $cfgTime = $t
        $cfg = Get-IconConfig
        $ico = if ($cfg -and $cfg.icon -and (Test-Path $cfg.icon)) { [string]$cfg.icon }
        [WinStamp]::Reset()
    }
    $pids = @(Get-CimInstance Win32_Process -Filter "Name='Claude.exe'" |
        Where-Object { $_.CommandLine -like "*$ProfileDir*" } | ForEach-Object { [uint32]$_.ProcessId })
    if ($pids.Count) {
        $seen = $true
        [void][WinStamp]::Apply($pids, $script:Aumid, $relaunch, $script:AppName, $ico)
    } elseif ($seen -or (Get-Date) -gt $deadline) { break }
    Start-Sleep -Milliseconds 1500
}
