<#
.SYNOPSIS
    Installs the "Claude (Account 2)" launcher: coloured icon, Desktop shortcut, Start menu entries.

.DESCRIPTION
    Safe to re-run. Needs no admin rights. The shortcuts point at the scripts in this folder,
    so keep the folder where it is after installing.

.PARAMETER Color
    A preset name (red, orange, yellow, lime, green, teal, cyan, blue, indigo, violet, pink, coral, graphite, snow)
    or any hex colour such as #3b82f6. Default: blue. You can change it later from the dashboard.
#>
param([string]$Color = 'blue')
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\Common.ps1')

Import-Engine
New-Item -ItemType Directory -Force $script:DataDir | Out-Null
$hex = Resolve-Color $Color
$ico = [ClaudeAccount2.IconEngine]::Apply($script:DataDir, $hex, (Get-Glyph))
"Icon: $hex ($ico)"

$paths = Get-ShortcutPaths
New-AppShortcut $paths.Desktop 'Launch-Claude.ps1' $ico 'Claude Desktop - second account (isolated profile)' $script:Aumid
New-AppShortcut $paths.StartMenu 'Launch-Claude.ps1' $ico 'Claude Desktop - second account (isolated profile)' $script:Aumid
New-AppShortcut $paths.Dashboard 'Dashboard.ps1' $ico 'Pick the icon colour for Claude (Account 2)' $null
"Created: $($paths.Desktop)"
"Created: $($paths.StartMenu)"
"Created: $($paths.Dashboard)"
"Done. Open '$script:AppName' and sign in with email + code. Change the colour any time with '$script:AppName Colors' in the Start menu."
