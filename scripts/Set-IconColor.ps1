<#
.SYNOPSIS
    Changes the icon colour from the command line (no dashboard needed).

.PARAMETER Color
    A preset name (red, orange, yellow, lime, green, teal, cyan, blue, indigo, violet, pink, coral, graphite, snow)
    or a hex colour such as #3b82f6.

.EXAMPLE
    .\Set-IconColor.ps1 -Color violet
#>
param([Parameter(Mandatory = $true)][string]$Color)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\Common.ps1')

Import-Engine
New-Item -ItemType Directory -Force $script:DataDir | Out-Null
$hex = Resolve-Color $Color
$ico = [ClaudeAccount2.IconEngine]::Apply($script:DataDir, $hex, (Get-Glyph))
"Icon set to $hex"
Update-Shortcuts $ico
"The open window picks up the new colour within a few seconds."
