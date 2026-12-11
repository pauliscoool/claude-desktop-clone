# Shared helpers. Dot-source it: . "$PSScriptRoot\lib\Common.ps1"
$script:LibDir = $PSScriptRoot
$script:ScriptsDir = Split-Path $PSScriptRoot -Parent
$script:DataDir = Join-Path $env:LOCALAPPDATA 'ClaudeAccount2'
$script:ConfigPath = Join-Path $script:DataDir 'config.json'
# Must equal the ID the launcher stamps on the window; tests/Test-Scripts.ps1 checks all scripts agree.
$script:Aumid = 'Claude.Account2'
$script:AppName = 'Claude (Account 2)'
$script:PowerShellExe = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"

function Import-Engine {
    if ('ClaudeAccount2.IconEngine' -as [type]) { return }
    Add-Type -ReferencedAssemblies System.Drawing, System.Web.Extensions -Path @(
        (Join-Path $script:LibDir 'ColorLogic.cs'), (Join-Path $script:LibDir 'IconEngine.cs'), (Join-Path $script:LibDir 'DashServer.cs'))
}

function Import-LnkId {
    if ('LnkId' -as [type]) { return }
    Add-Type -Path (Join-Path $script:LibDir 'LnkId.cs')
}

# Traces the star from the installed Claude logo (cached after the first run).
function Get-Glyph {
    $pkg = Get-AppxPackage -Name Claude | Sort-Object Version -Descending | Select-Object -First 1
    if (-not $pkg) { throw 'Claude Desktop is not installed. Get it from claude.ai/download first.' }
    $src = Join-Path $pkg.InstallLocation 'assets\Square310x310Logo.scale-400.png'
    if (-not (Test-Path $src)) { throw "Claude logo not found at $src" }
    [ClaudeAccount2.IconEngine]::LoadOrTrace($src, (Join-Path $script:DataDir 'glyph.cache'))
}

# Accepts a preset name (blue, red, ...) or a hex colour (#3b82f6, 3b82f6, #38f); returns #rrggbb.
function Resolve-Color([string]$Color) {
    $preset = [ClaudeAccount2.ColorLogic]::FindPreset($Color)
    if ($preset) { return $preset.Hex }
    $hex = [ClaudeAccount2.ColorLogic]::NormalizeHex($Color)
    if (-not $hex) {
        $names = ([ClaudeAccount2.ColorLogic]::Presets | ForEach-Object { $_.Name }) -join ', '
        throw "'$Color' is not a colour. Use a hex like #3b82f6 or one of: $names"
    }
    $hex
}

function Get-IconConfig {
    if (-not (Test-Path $script:ConfigPath)) { return $null }
    try { Get-Content $script:ConfigPath -Raw | ConvertFrom-Json } catch { $null }
}

function New-AppShortcut([string]$Path, [string]$ScriptName, [string]$Icon, [string]$Description, [string]$AppId) {
    $sc = (New-Object -ComObject WScript.Shell).CreateShortcut($Path)
    $sc.TargetPath = $script:PowerShellExe
    $sc.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$(Join-Path $script:ScriptsDir $ScriptName)`""
    $sc.WindowStyle = 7
    $sc.IconLocation = "$Icon,0"
    $sc.Description = $Description
    $sc.Save()
    if ($AppId) { Import-LnkId; [LnkId]::Set($Path, $AppId) }
}

function Get-ShortcutPaths {
    $pinned = Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'
    [pscustomobject]@{
        Desktop   = Join-Path ([Environment]::GetFolderPath('Desktop')) "$script:AppName.lnk"
        StartMenu = Join-Path ([Environment]::GetFolderPath('Programs')) "$script:AppName.lnk"
        Dashboard = Join-Path ([Environment]::GetFolderPath('Programs')) "$script:AppName Colors.lnk"
        PinnedDir = $pinned
    }
}

# Points every Claude (Account 2) shortcut (Desktop, Start menu, pinned taskbar item, dashboard) at a new icon file.
function Update-Shortcuts([string]$Icon) {
    $paths = Get-ShortcutPaths
    $shell = New-Object -ComObject WScript.Shell
    $targets = @($paths.Desktop, $paths.StartMenu, $paths.Dashboard)
    if (Test-Path $paths.PinnedDir) {
        $targets += Get-ChildItem $paths.PinnedDir -Filter *.lnk | Where-Object { $shell.CreateShortcut($_.FullName).Arguments -like '*Launch-Claude.ps1*' } | ForEach-Object FullName
    }
    foreach ($p in $targets) {
        if (-not (Test-Path $p)) { continue }
        $sc = $shell.CreateShortcut($p)
        $sc.IconLocation = "$Icon,0"
        $sc.Save()
        if ($sc.Arguments -like '*Launch-Claude.ps1*') { Import-LnkId; [LnkId]::Set($p, $script:Aumid) }   # Save can drop the ID
        "updated icon: $p"
    }
    # Old colour files are no longer referenced by anything.
    Get-ChildItem (Split-Path $Icon -Parent) -Filter 'claude-account2-*' -ErrorAction SilentlyContinue |
        Where-Object { $_.BaseName -ne [IO.Path]::GetFileNameWithoutExtension($Icon) } | Remove-Item -Force -ErrorAction SilentlyContinue
    & "$env:SystemRoot\System32\ie4uinit.exe" -show   # refresh Explorer's icon cache
}
