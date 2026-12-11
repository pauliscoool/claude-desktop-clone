# Cheap guard rails that run anywhere (also on the CI runner): syntax, and the shared taskbar ID.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$failed = 0

foreach ($f in Get-ChildItem (Join-Path $root 'scripts') -Filter *.ps1) {
    $errs = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errs)
    if ($errs.Count) { $failed++; "FAIL syntax $($f.Name): $($errs[0].Message)" } else { "ok   syntax $($f.Name)" }
}

# The window (Launch) and the shortcuts (Setup) must carry the same AppUserModelID or the taskbar button splits.
$ids = foreach ($n in 'Launch-Claude.ps1', 'Setup.ps1') {
    $m = [regex]::Matches((Get-Content (Join-Path $root "scripts\$n") -Raw), "'(Claude\.Account\d+)'")
    ($m | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique) -join ','
}
if ($ids[0] -and $ids[0] -eq $ids[1]) { "ok   AppUserModelID matches ($($ids[0]))" } else { $failed++; "FAIL AppUserModelID differs: Launch='$($ids[0])' Setup='$($ids[1])'" }

if ($failed) { exit 1 }
