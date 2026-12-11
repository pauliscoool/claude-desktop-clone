// Pure color logic: no System.Drawing, no Windows APIs, so CI can compile and test it on Linux.
// C# 5 syntax only: Windows PowerShell 5.1 compiles this with the .NET Framework compiler.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace ClaudeAccount2
{
    public sealed class Preset
    {
        public string Name;
        public string Hex;
    }

    public sealed class GlyphInfo
    {
        public string Hex;
        public string Tier;
        public double Brightness;
        public double Contrast;
    }

    public static class ColorLogic
    {
        // Perceived brightness (0..1) of the background decides the star colour:
        //   below WhiteBelow  -> white   (dark backgrounds)
        //   up to BlackAbove  -> gray    (in-between backgrounds)
        //   above BlackAbove  -> black   (bright backgrounds)
        public const double WhiteBelow = 0.50;
        public const double BlackAbove = 0.62;
        // Graphics need at least 3:1 against their background (WCAG 1.4.11); below that we fall back to white or black.
        public const double MinContrast = 3.0;
        public const string White = "#ffffff";
        public const string Gray = "#34343a";
        public const string Black = "#0a0a0a";
        // Corner radius of the tile as a fraction of its width.
        public const double DefaultRadiusRatio = 0.235;

        public static readonly Preset[] Presets = new Preset[]
        {
            P("red", "#ef4444"), P("orange", "#f97316"), P("yellow", "#eab308"), P("lime", "#84cc16"),
            P("green", "#22c55e"), P("teal", "#14b8a6"), P("cyan", "#06b6d4"), P("blue", "#3b82f6"),
            P("indigo", "#6366f1"), P("violet", "#8b5cf6"), P("pink", "#ec4899"), P("coral", "#d97757"),
            P("graphite", "#3f3f46"), P("snow", "#f4f4f5")
        };

        static Preset P(string name, string hex)
        {
            Preset p = new Preset();
            p.Name = name;
            p.Hex = hex;
            return p;
        }

        public static Preset FindPreset(string nameOrHex)
        {
            if (nameOrHex == null) return null;
            string n = nameOrHex.Trim().ToLowerInvariant();
            string hex = NormalizeHex(n);
            foreach (Preset p in Presets)
            {
                if (p.Name == n || (hex != null && p.Hex == hex)) return p;
            }
            return null;
        }

        // Accepts "abc", "#abc", "aabbcc", "#AABBCC". Returns "#aabbcc", or null when it is not a colour.
        public static string NormalizeHex(string s)
        {
            if (s == null) return null;
            s = s.Trim();
            if (s.StartsWith("#")) s = s.Substring(1);
            if (s.Length == 3) s = "" + s[0] + s[0] + s[1] + s[1] + s[2] + s[2];
            if (s.Length != 6) return null;
            foreach (char c in s)
            {
                bool ok = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
                if (!ok) return null;
            }
            return "#" + s.ToLowerInvariant();
        }

        public static void ToRgb(string hex, out int r, out int g, out int b)
        {
            string h = NormalizeHex(hex);
            if (h == null) throw new ArgumentException("Not a hex colour: " + hex);
            r = int.Parse(h.Substring(1, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture);
            g = int.Parse(h.Substring(3, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture);
            b = int.Parse(h.Substring(5, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture);
        }

        public static string ToHex(int r, int g, int b)
        {
            return "#" + Clamp(r).ToString("x2") + Clamp(g).ToString("x2") + Clamp(b).ToString("x2");
        }

        static int Clamp(int v)
        {
            return v < 0 ? 0 : (v > 255 ? 255 : v);
        }

        public static double Brightness(string hex)
        {
            int r, g, b;
            ToRgb(hex, out r, out g, out b);
            return (0.299 * r + 0.587 * g + 0.114 * b) / 255.0;
        }

        static double Channel(int c)
        {
            double v = c / 255.0;
            return v <= 0.03928 ? v / 12.92 : Math.Pow((v + 0.055) / 1.055, 2.4);
        }

        // WCAG relative luminance.
        public static double Luminance(string hex)
        {
            int r, g, b;
            ToRgb(hex, out r, out g, out b);
            return 0.2126 * Channel(r) + 0.7152 * Channel(g) + 0.0722 * Channel(b);
        }

        public static double Contrast(string hexA, string hexB)
        {
            double a = Luminance(hexA), b = Luminance(hexB);
            double hi = Math.Max(a, b), lo = Math.Min(a, b);
            return (hi + 0.05) / (lo + 0.05);
        }

        public static GlyphInfo Glyph(string bgHex)
        {
            string bg = NormalizeHex(bgHex);
            if (bg == null) throw new ArgumentException("Not a hex colour: " + bgHex);
            double br = Brightness(bg);
            GlyphInfo info = new GlyphInfo();
            info.Brightness = br;
            if (br < WhiteBelow) { info.Hex = White; info.Tier = "white"; }
            else if (br <= BlackAbove) { info.Hex = Gray; info.Tier = "gray"; }
            else { info.Hex = Black; info.Tier = "black"; }
            info.Contrast = Contrast(bg, info.Hex);
            if (info.Contrast < MinContrast)
            {
                double cw = Contrast(bg, White), cb = Contrast(bg, Black);
                if (cw >= cb) { info.Hex = White; info.Tier = "white"; info.Contrast = cw; }
                else { info.Hex = Black; info.Tier = "black"; info.Contrast = cb; }
            }
            return info;
        }

        // amount > 0 mixes towards white, amount < 0 towards black (0..1).
        public static string Shade(string hex, double amount)
        {
            int r, g, b;
            ToRgb(hex, out r, out g, out b);
            double t = Math.Abs(amount);
            int target = amount >= 0 ? 255 : 0;
            return ToHex((int)Math.Round(r + (target - r) * t), (int)Math.Round(g + (target - g) * t), (int)Math.Round(b + (target - b) * t));
        }

        // glyphPoints: "x,y x,y ..." in a 0..512 box. Returns a standalone SVG.
        public static string BuildSvg(string bgHex, string glyphPoints, double radiusRatio)
        {
            string bg = NormalizeHex(bgHex);
            if (bg == null) throw new ArgumentException("Not a hex colour: " + bgHex);
            GlyphInfo gi = Glyph(bg);
            StringBuilder sb = new StringBuilder();
            sb.Append("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 512 512\" width=\"512\" height=\"512\" role=\"img\" aria-label=\"Claude (Account 2) icon, " + bg + "\">");
            sb.Append("<defs><linearGradient id=\"g\" x1=\"0\" y1=\"0\" x2=\"0\" y2=\"1\">");
            sb.Append("<stop offset=\"0\" stop-color=\"" + Shade(bg, 0.06) + "\"/><stop offset=\"1\" stop-color=\"" + Shade(bg, -0.06) + "\"/>");
            sb.Append("</linearGradient></defs>");
            sb.Append("<rect width=\"512\" height=\"512\" rx=\"" + (512 * radiusRatio).ToString("0.##", CultureInfo.InvariantCulture) + "\" fill=\"url(#g)\"/>");
            sb.Append("<polygon points=\"" + glyphPoints + "\" fill=\"" + gi.Hex + "\"/>");
            sb.Append("</svg>");
            return sb.ToString();
        }
    }
}
