# Cheap guard rails that run anywhere (also on the CI runner): syntax, shared taskbar ID, no leftover hardcoded IDs.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$failed = 0

foreach ($f in Get-ChildItem (Join-Path $root 'scripts') -Filter *.ps1 -Recurse) {
    $errs = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errs)
    if ($errs.Count) { $failed++; "FAIL syntax $($f.Name): $($errs[0].Message)" } else { "ok   syntax $($f.Name)" }
}

# The window (Launch) and the shortcuts (Setup, Update-Shortcuts) share one ID from lib/Common.ps1; nobody may hardcode another.
$common = [regex]::Match((Get-Content (Join-Path $root 'scripts/lib/Common.ps1') -Raw), "\`$script:Aumid = '(Claude\.Account\d+)'")
if ($common.Success) { "ok   AppUserModelID defined once ($($common.Groups[1].Value))" } else { $failed++; 'FAIL AppUserModelID not found in lib/Common.ps1' }
$stray = Get-ChildItem (Join-Path $root 'scripts') -Recurse -Include *.ps1, *.cs | Where-Object { $_.Name -ne 'Common.ps1' -and (Select-String -Path $_.FullName -Pattern 'Claude\.Account\d+' -Quiet) }
if ($stray) { $failed++; "FAIL hardcoded AppUserModelID in: $($stray.Name -join ', ')" } else { 'ok   no hardcoded AppUserModelID elsewhere' }

# Every file the dashboard serves must exist.
foreach ($n in 'index.html', 'app.js', 'style.css') {
    if (Test-Path (Join-Path $root "dashboard/$n")) { "ok   dashboard/$n" } else { $failed++; "FAIL missing dashboard/$n" }
}
# The page must stay free of inline script/style, because the server's CSP forbids both.
$html = Get-Content (Join-Path $root 'dashboard/index.html') -Raw
if ($html -match '<script(?![^>]*\bsrc=)' -or $html -match '\sstyle=|<style') { $failed++; 'FAIL index.html has inline script/style (CSP would block it)' } else { 'ok   index.html has no inline script/style' }

if ($failed) { exit 1 }
