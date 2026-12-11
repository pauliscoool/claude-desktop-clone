# Unit tests for the star-colour rules. Pure logic, so it also runs on the Linux CI runner.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Add-Type -Path (Join-Path $root 'scripts/lib/ColorLogic.cs')
$failed = 0
function Check([string]$name, [bool]$ok, [string]$detail = '') {
    if ($ok) { "ok   $name" } else { $script:failed++; "FAIL $name $detail" }
}

Check 'normalize: #ABC -> #aabbcc' ([ClaudeAccount2.ColorLogic]::NormalizeHex('#ABC') -eq '#aabbcc')
Check 'normalize: 3B82F6 -> #3b82f6' ([ClaudeAccount2.ColorLogic]::NormalizeHex('3B82F6') -eq '#3b82f6')
Check 'normalize trims surrounding whitespace' ([ClaudeAccount2.ColorLogic]::NormalizeHex("  #fff`n") -eq '#ffffff')
foreach ($bad in '', 'red', '#12345', '#gggggg', '#1234567', '#ff ff', '"><script>', '#fff;x') {
    Check "normalize rejects '$bad'" ($null -eq [ClaudeAccount2.ColorLogic]::NormalizeHex($bad))
}

# The three tiers requested: dark -> white, in between -> gray, bright -> black.
Check 'dark (#000000) gets a white star' ([ClaudeAccount2.ColorLogic]::Glyph('#000000').Tier -eq 'white')
Check 'dark blue (#1e3a8a) gets a white star' ([ClaudeAccount2.ColorLogic]::Glyph('#1e3a8a').Tier -eq 'white')
Check 'in-between orange gets a gray star' ([ClaudeAccount2.ColorLogic]::Glyph('#f97316').Tier -eq 'gray')
Check 'bright yellow gets a black star' ([ClaudeAccount2.ColorLogic]::Glyph('#eab308').Tier -eq 'black')
Check 'white (#ffffff) gets a black star' ([ClaudeAccount2.ColorLogic]::Glyph('#ffffff').Tier -eq 'black')

"--- presets"
foreach ($p in [ClaudeAccount2.ColorLogic]::Presets) {
    $g = [ClaudeAccount2.ColorLogic]::Glyph($p.Hex)
    "{0,-9} {1}  brightness {2:N2}  star {3,-5} {4}  contrast {5:N1}" -f $p.Name, $p.Hex, $g.Brightness, $g.Tier, $g.Hex, $g.Contrast
    Check "preset $($p.Name) star is legible (>= 3:1)" ($g.Contrast -ge 3.0) "contrast $($g.Contrast)"
}

# Every colour in a coarse RGB sweep must keep a legible star, whatever tier it lands in.
$worst = 99; $worstHex = ''
foreach ($r in 0..8) { foreach ($g in 0..8) { foreach ($b in 0..8) {
    $hex = [ClaudeAccount2.ColorLogic]::ToHex([math]::Min(255, $r * 32), [math]::Min(255, $g * 32), [math]::Min(255, $b * 32))
    $c = [ClaudeAccount2.ColorLogic]::Glyph($hex).Contrast
    if ($c -lt $worst) { $worst = $c; $worstHex = $hex }
} } }
Check "sweep of 729 colours: worst contrast $([math]::Round($worst, 2)) at $worstHex (>= 3:1)" ($worst -ge 3.0)

$svg = [ClaudeAccount2.ColorLogic]::BuildSvg('#3b82f6', '10,10 500,10 255,500', 0.235)
$xml = [xml]$svg
Check 'svg is well-formed XML with a polygon' ($xml.svg.polygon.points -eq '10,10 500,10 255,500')
Check 'svg star colour follows the tier' ($xml.svg.polygon.fill -eq '#ffffff')
Check 'preset lookup by name' ([ClaudeAccount2.ColorLogic]::FindPreset('Blue').Hex -eq '#3b82f6')

if ($failed) { "$failed check(s) failed"; exit 1 }
