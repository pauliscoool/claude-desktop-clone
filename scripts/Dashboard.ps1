<#
.SYNOPSIS
    Opens the icon colour dashboard: a local, encrypted (HTTPS) web page on 127.0.0.1.

.DESCRIPTION
    - Listens on 127.0.0.1 only, on an uncommon port, with a fresh in-memory TLS certificate per run.
    - Every request needs a random per-session token; Host and Origin are checked.
    - Opens in a dedicated Microsoft Edge app window that trusts only this run's certificate key (no certificate
      is installed anywhere). Without Edge it falls back to your default browser, which shows a certificate warning.
    - Closes itself when the window closes, after the Close button, or after IdleMinutes without use.

.PARAMETER Port
    First port to try (default 48761). The next free one is used if it is taken.
#>
param(
    [int]$Port = 48761,
    [int]$IdleMinutes = 30,
    [switch]$NoBrowser
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\Common.ps1')

function Get-EdgePath {
    foreach ($base in $env:ProgramFiles, ${env:ProgramFiles(x86)}) {
        $p = Join-Path $base 'Microsoft\Edge\Application\msedge.exe'
        if (Test-Path $p) { return $p }
    }
}

function Open-Window($info) {
    $url = "https://127.0.0.1:$($info.port)/?t=$($info.token)"
    $edge = Get-EdgePath
    if ($edge -and -not $NoBrowser) {
        $profileDir = Join-Path $script:DataDir 'edge-profile'
        return Start-Process $edge -PassThru -ArgumentList @(
            "--app=$url", "--user-data-dir=`"$profileDir`"", "--ignore-certificate-errors-spki-list=$($info.pin)",
            '--no-first-run', '--no-default-browser-check', '--window-size=1120,900')
    }
    if (-not $NoBrowser) { Start-Process $url }   # certificate warning expected: the cert is self-signed and per-run
    $null
}

Import-Engine
New-Item -ItemType Directory -Force $script:DataDir | Out-Null
$infoPath = Join-Path $script:DataDir 'dashboard.json'

$mutex = New-Object System.Threading.Mutex($false, 'Local\ClaudeAccount2Dashboard')
if (-not $mutex.WaitOne(0)) {
    # Already running: just bring up another window for it.
    if (Test-Path $infoPath) { [void](Open-Window (Get-Content $infoPath -Raw | ConvertFrom-Json)) }
    exit 0
}

$server = $null; $cert = $null; $window = $null
try {
    $shape = Get-Glyph
    $cert = [ClaudeAccount2.TlsCert]::CreateLocalhost()
    $bytes = New-Object byte[] 32
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $token = -join ($bytes | ForEach-Object { $_.ToString('x2') })

    $webDir = Join-Path (Split-Path $script:ScriptsDir -Parent) 'dashboard'
    for ($p = $Port; $p -lt ($Port + 30) -and -not $server; $p++) {
        try {
            $s = New-Object ClaudeAccount2.DashServer $p, $cert, $token, $webDir, $script:DataDir, $shape
            $s.Start()
            $server = $s; $usedPort = $p
        } catch [System.Net.Sockets.SocketException] { }
    }
    if (-not $server) { throw "No free port between $Port and $($Port + 29)." }

    $info = [pscustomobject]@{ port = $usedPort; token = $token; pin = [ClaudeAccount2.TlsCert]::SpkiPin($cert); pid = $PID }
    $info | ConvertTo-Json | Set-Content $infoPath
    "Dashboard running on https://127.0.0.1:$usedPort (loopback only). Close the window to stop it."
    $window = Open-Window $info

    $lastVersion = (Get-IconConfig).version
    while ($true) {
        Start-Sleep -Milliseconds 800
        if ($server.ShutdownRequested) { break }
        if ($window -and $window.HasExited) { break }
        if (((Get-Date).ToUniversalTime() - $server.LastActivityUtc).TotalMinutes -gt $IdleMinutes) { break }
        $cfg = Get-IconConfig
        if ($cfg -and $cfg.version -ne $lastVersion) {
            $lastVersion = $cfg.version
            Update-Shortcuts ([string]$cfg.icon) | Out-Null   # the open Claude window follows via Launch-Claude.ps1
        }
    }
} finally {
    if ($server) { $server.Stop() }
    if ($cert) { $cert.Dispose() }
    Remove-Item $infoPath -ErrorAction SilentlyContinue
    # /T: Edge's renderer processes would otherwise keep the profile folder locked.
    if ($window -and -not $window.HasExited) { & taskkill.exe /PID $window.Id /T /F 2>&1 | Out-Null }
    Start-Sleep -Milliseconds 500
    Remove-Item (Join-Path $script:DataDir 'edge-profile') -Recurse -Force -ErrorAction SilentlyContinue
    $mutex.ReleaseMutex()
}
