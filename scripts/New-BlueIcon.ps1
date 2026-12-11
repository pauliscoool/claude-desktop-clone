<#
.SYNOPSIS
    Builds claude-blue.ico: the installed Claude app's own logo, hue-shifted to blue, in 7 sizes.

.DESCRIPTION
    Reads the 1240px logo that ships inside the installed Claude package, crops it, recolors it and
    writes a PNG-based .ico. Nothing is downloaded and the logo is not stored in this repo.
    Built by hand instead of Icon.Save(), which drops the colour plane and yields a grey icon.

.PARAMETER Out
    Where to write the .ico. Defaults to next to this script.

.PARAMETER Hue
    Target colour in degrees (0-360). 214 = blue, 140 = green, 280 = purple.
#>
param(
    [string]$Out = (Join-Path $PSScriptRoot 'claude-blue.ico'),
    [double]$Hue = 214
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$pkg = Get-AppxPackage -Name Claude | Sort-Object Version -Descending | Select-Object -First 1
$src = if ($pkg) { Join-Path $pkg.InstallLocation 'assets\Square310x310Logo.scale-400.png' }
if (-not $src -or -not (Test-Path $src)) { throw 'Claude logo not found. Is Claude Desktop installed from claude.ai/download?' }

Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System; using System.Drawing; using System.Drawing.Imaging; using System.Runtime.InteropServices;
public static class Recolor {
  static byte[] Read(Bitmap bmp, ImageLockMode mode, out BitmapData d) {
    d = bmp.LockBits(new Rectangle(0, 0, bmp.Width, bmp.Height), mode, PixelFormat.Format32bppArgb);
    byte[] px = new byte[d.Stride * d.Height]; Marshal.Copy(d.Scan0, px, 0, px.Length); return px;
  }
  public static void Hue(Bitmap bmp, double target, double baseHue) {
    BitmapData d; byte[] px = Read(bmp, ImageLockMode.ReadWrite, out d);
    double shift = target - baseHue;
    for (int i = 0; i < px.Length; i += 4) {
      if (px[i + 3] == 0) continue;
      double b = px[i] / 255.0, g = px[i + 1] / 255.0, r = px[i + 2] / 255.0;
      double mx = Math.Max(r, Math.Max(g, b)), mn = Math.Min(r, Math.Min(g, b)), dl = mx - mn, h = 0;
      if (dl > 0) { if (mx == r) h = 60 * (((g - b) / dl) % 6); else if (mx == g) h = 60 * ((b - r) / dl + 2); else h = 60 * ((r - g) / dl + 4); }
      if (h < 0) h += 360;
      double s = mx == 0 ? 0 : dl / mx; h = (h + shift + 360) % 360;
      double c = mx * s, x = c * (1 - Math.Abs((h / 60) % 2 - 1)), m = mx - c, r1 = 0, g1 = 0, b1 = 0;
      if (h < 60) { r1 = c; g1 = x; } else if (h < 120) { r1 = x; g1 = c; } else if (h < 180) { g1 = c; b1 = x; }
      else if (h < 240) { g1 = x; b1 = c; } else if (h < 300) { r1 = x; b1 = c; } else { r1 = c; b1 = x; }
      px[i] = (byte)Math.Round((b1 + m) * 255); px[i + 1] = (byte)Math.Round((g1 + m) * 255); px[i + 2] = (byte)Math.Round((r1 + m) * 255);
    }
    Marshal.Copy(px, 0, d.Scan0, px.Length); bmp.UnlockBits(d);
  }
  public static Rectangle Bounds(Bitmap bmp) {
    BitmapData d; byte[] px = Read(bmp, ImageLockMode.ReadOnly, out d); bmp.UnlockBits(d);
    int x0 = bmp.Width, y0 = bmp.Height, x1 = 0, y1 = 0;
    for (int y = 0; y < bmp.Height; y++) for (int x = 0; x < bmp.Width; x++)
      if (px[y * d.Stride + x * 4 + 3] > 8) { if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y; }
    return new Rectangle(x0, y0, x1 - x0 + 1, y1 - y0 + 1);
  }
}
'@

function Resize1([System.Drawing.Bitmap]$b, [int]$n) {
    $o = New-Object System.Drawing.Bitmap $n, $n, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($o)
    $g.InterpolationMode = 'HighQualityBicubic'; $g.SmoothingMode = 'HighQuality'; $g.PixelOffsetMode = 'HighQuality'
    $g.DrawImage($b, 0, 0, $n, $n); $g.Dispose(); return $o
}
# Halve repeatedly so small sizes are averaged, not aliased.
function Resize([System.Drawing.Bitmap]$b, [int]$n) {
    while ($b.Width -gt 2 * $n) { $b = Resize1 $b ([int][math]::Ceiling($b.Width / 2)) }
    return (Resize1 $b $n)
}

# Bitmap(Stream) needs the stream open for the bitmap's lifetime; MemoryStream keeps WindowsApps unlocked.
$img = New-Object System.Drawing.Bitmap (New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($src)))
$bb = [Recolor]::Bounds($img)
$pad = [int]($bb.Width * 0.03)
$side = $bb.Width + 2 * $pad
$sq = New-Object System.Drawing.Bitmap $side, $side, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
$g = [System.Drawing.Graphics]::FromImage($sq)
$g.DrawImage($img, [System.Drawing.Rectangle]::new($pad, $pad, $bb.Width, $bb.Height), $bb, 'Pixel'); $g.Dispose()
# The Claude logo's base colour sits at about 15 degrees (orange).
[Recolor]::Hue($sq, $Hue, 15)

$sizes = 256, 128, 64, 48, 32, 24, 16
$pngs = foreach ($n in $sizes) { $ms = New-Object IO.MemoryStream; (Resize $sq $n).Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); , $ms.ToArray() }
$fs = [IO.File]::Create($Out); $bw = New-Object IO.BinaryWriter $fs
try {
    $bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
    $off = 6 + 16 * $sizes.Count
    for ($i = 0; $i -lt $sizes.Count; $i++) {
        $wb = if ($sizes[$i] -ge 256) { 0 } else { $sizes[$i] }
        $bw.Write([byte]$wb); $bw.Write([byte]$wb); $bw.Write([byte]0); $bw.Write([byte]0)
        $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$pngs[$i].Length); $bw.Write([uint32]$off)
        $off += $pngs[$i].Length
    }
    foreach ($p in $pngs) { $bw.Write($p) }
} finally { $bw.Close(); $fs.Close() }
"Wrote $Out"
