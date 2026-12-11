# Windows-only: traces the installed Claude logo and renders every preset. Not run on CI (no Claude app there).
param([string]$OutDir = (Join-Path $env:TEMP 'claude-account2-icon-test'))
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'scripts\lib\Common.ps1')
Import-Engine
$failed = 0
function Check([string]$name, [bool]$ok, [string]$detail = '') {
    if ($ok) { "ok   $name" } else { $script:failed++; "FAIL $name $detail" }
}

$pkg = Get-AppxPackage -Name Claude | Select-Object -First 1
if (-not $pkg) { 'skip: Claude Desktop is not installed'; exit 0 }
$src = Join-Path $pkg.InstallLocation 'assets\Square310x310Logo.scale-400.png'
New-Item -ItemType Directory -Force $OutDir | Out-Null
$cache = Join-Path $OutDir 'glyph.cache'
Remove-Item $cache -ErrorAction SilentlyContinue

$sw = [Diagnostics.Stopwatch]::StartNew()
$shape = [ClaudeAccount2.IconEngine]::LoadOrTrace($src, $cache)
$n = ($shape.Points -split ' ').Count
"traced in $($sw.ElapsedMilliseconds) ms: $n points, corner radius ratio $($shape.RadiusRatio)"
Check 'star outline has a plausible number of points (12..400)' ($n -ge 12 -and $n -le 400)
Check 'corner radius ratio is sane (0.10..0.35)' ($shape.RadiusRatio -ge 0.10 -and $shape.RadiusRatio -le 0.35)
$sw.Restart(); $again = [ClaudeAccount2.IconEngine]::LoadOrTrace($src, $cache)
Check "second load comes from the cache ($($sw.ElapsedMilliseconds) ms)" ($again.Points -eq $shape.Points)

foreach ($p in [ClaudeAccount2.ColorLogic]::Presets) {
    [ClaudeAccount2.IconEngine]::WriteSet($OutDir, $p.Name, $p.Hex, $shape)
}
$files = Get-ChildItem $OutDir -Include *.svg, *.png, *.ico -Recurse
Check "wrote svg+png+ico for every preset ($($files.Count) files)" ($files.Count -eq 3 * [ClaudeAccount2.ColorLogic]::Presets.Count)

$ico = [IO.File]::ReadAllBytes((Join-Path $OutDir 'blue.ico'))
Check 'ico header is valid (reserved 0, type 1, 7 images)' ($ico[0] -eq 0 -and $ico[2] -eq 1 -and $ico[4] -eq 7)
Add-Type -AssemblyName System.Drawing
$png = [System.Drawing.Image]::FromFile((Join-Path $OutDir 'blue.png'))
Check 'png is 512x512' ($png.Width -eq 512 -and $png.Height -eq 512); $png.Dispose()
$xml = [xml](Get-Content (Join-Path $OutDir 'blue.svg') -Raw)
Check 'svg parses and has the traced star' ($xml.svg.polygon.points -eq $shape.Points)
"output: $OutDir"
if ($failed) { "$failed check(s) failed"; exit 1 }
