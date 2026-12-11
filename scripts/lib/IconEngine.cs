// Windows-only: traces the star from the installed Claude logo once, then draws every icon from that vector shape.
// C# 5 syntax only (Windows PowerShell 5.1).
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

namespace ClaudeAccount2
{
    public sealed class GlyphShape
    {
        public string Points;       // "x,y x,y ..." in a 0..512 box
        public double RadiusRatio;  // tile corner radius / tile width
    }

    public static class IconEngine
    {
        // Shared by the dashboard server and the command line so two writers never interleave a config write.
        static readonly object applyLock = new object();

        public static readonly int[] IcoSizes = new int[] { 256, 128, 64, 48, 32, 24, 16 };
        public static readonly int[] PngSizes = new int[] { 16, 24, 32, 48, 64, 128, 256, 512 };

        // ---- tracing ---------------------------------------------------------------------------------------------

        public static GlyphShape LoadOrTrace(string sourcePng, string cacheFile)
        {
            FileInfo fi = new FileInfo(sourcePng);
            string stamp = fi.Length.ToString(CultureInfo.InvariantCulture) + ":" + fi.LastWriteTimeUtc.Ticks.ToString(CultureInfo.InvariantCulture);
            if (File.Exists(cacheFile))
            {
                string[] lines = File.ReadAllLines(cacheFile);
                double r;
                if (lines.Length >= 3 && lines[0] == stamp && double.TryParse(lines[1], NumberStyles.Float, CultureInfo.InvariantCulture, out r))
                {
                    GlyphShape cached = new GlyphShape();
                    cached.RadiusRatio = r;
                    cached.Points = lines[2];
                    return cached;
                }
            }
            GlyphShape s = Trace(sourcePng);
            Directory.CreateDirectory(Path.GetDirectoryName(cacheFile));
            File.WriteAllLines(cacheFile, new string[] { stamp, s.RadiusRatio.ToString("0.####", CultureInfo.InvariantCulture), s.Points });
            return s;
        }

        static GlyphShape Trace(string sourcePng)
        {
            int w, h, stride;
            byte[] px = ReadBgra(sourcePng, out w, out h, out stride);

            int x0 = w, y0 = h, x1 = -1, y1 = -1;
            for (int y = 0; y < h; y++)
                for (int x = 0; x < w; x++)
                    if (px[y * stride + x * 4 + 3] > 8)
                    {
                        if (x < x0) x0 = x;
                        if (x > x1) x1 = x;
                        if (y < y0) y0 = y;
                        if (y > y1) y1 = y;
                    }
            if (x1 < 0) throw new InvalidOperationException("The Claude logo is fully transparent.");
            int tw = x1 - x0 + 1, th = y1 - y0 + 1;

            // Corner radius: the left edge becomes opaque this many rows below the top of the tile.
            int ry = 0;
            while (ry < th && px[(y0 + ry) * stride + x0 * 4 + 3] <= 128) ry++;
            double ratio = (double)ry / tw;
            if (ratio < 0.10 || ratio > 0.35) ratio = ColorLogic.DefaultRadiusRatio;

            // Star pixels are the nearly colourless ones inside the tile (the tile itself is strongly coloured).
            bool[] mask = new bool[tw * th];
            for (int y = 0; y < th; y++)
                for (int x = 0; x < tw; x++)
                {
                    int i = (y0 + y) * stride + (x0 + x) * 4;
                    if (px[i + 3] <= 128) continue;
                    int mx = Math.Max(px[i], Math.Max(px[i + 1], px[i + 2]));
                    int mn = Math.Min(px[i], Math.Min(px[i + 1], px[i + 2]));
                    double sat = mx == 0 ? 0 : (double)(mx - mn) / mx;
                    mask[y * tw + x] = sat < 0.32;
                }

            int cx = tw / 2, cy = th / 2;
            if (!mask[cy * tw + cx])
            {
                bool hit = false;
                for (int rad = 1; rad < 60 && !hit; rad++)
                    for (int dy = -rad; dy <= rad && !hit; dy++)
                        for (int dx = -rad; dx <= rad && !hit; dx++)
                        {
                            int nx = cx + dx, ny = cy + dy;
                            if (nx >= 0 && ny >= 0 && nx < tw && ny < th && mask[ny * tw + nx]) { cx = nx; cy = ny; hit = true; }
                        }
                if (!hit) throw new InvalidOperationException("Could not find the star in the Claude logo.");
            }

            bool[] comp = Flood(mask, tw, th, cx, cy);
            int sx = -1, sy = -1;
            for (int i = 0; i < comp.Length && sx < 0; i++)
                if (comp[i]) { sx = i % tw; sy = i / tw; }

            List<int[]> boundary = Moore(comp, tw, th, sx, sy);
            List<double[]> poly = SimplifyClosed(boundary, 1.0);
            if (poly.Count < 6) throw new InvalidOperationException("Star outline tracing failed.");

            double scale = 512.0 / tw;
            StringBuilder sb = new StringBuilder();
            foreach (double[] p in poly)
            {
                if (sb.Length > 0) sb.Append(' ');
                sb.Append(((p[0] + 0.5) * scale).ToString("0.#", CultureInfo.InvariantCulture));
                sb.Append(',');
                sb.Append(((p[1] + 0.5) * scale).ToString("0.#", CultureInfo.InvariantCulture));
            }
            GlyphShape shape = new GlyphShape();
            shape.Points = sb.ToString();
            shape.RadiusRatio = ratio;
            return shape;
        }

        static byte[] ReadBgra(string path, out int w, out int h, out int stride)
        {
            // MemoryStream keeps the source file unlocked (it lives in the protected WindowsApps folder).
            using (Bitmap bmp = new Bitmap(new MemoryStream(File.ReadAllBytes(path))))
            {
                w = bmp.Width;
                h = bmp.Height;
                BitmapData d = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
                stride = d.Stride;
                byte[] px = new byte[d.Stride * h];
                Marshal.Copy(d.Scan0, px, 0, px.Length);
                bmp.UnlockBits(d);
                return px;
            }
        }

        static bool[] Flood(bool[] mask, int w, int h, int sx, int sy)
        {
            bool[] seen = new bool[mask.Length];
            Stack<int> st = new Stack<int>();
            st.Push(sy * w + sx);
            seen[sy * w + sx] = true;
            while (st.Count > 0)
            {
                int i = st.Pop();
                int x = i % w, y = i / w;
                int[] nbrs = new int[] { x > 0 ? i - 1 : -1, x < w - 1 ? i + 1 : -1, y > 0 ? i - w : -1, y < h - 1 ? i + w : -1 };
                foreach (int n in nbrs)
                    if (n >= 0 && mask[n] && !seen[n]) { seen[n] = true; st.Push(n); }
            }
            return seen;
        }

        static readonly int[] Dx = new int[] { -1, -1, 0, 1, 1, 1, 0, -1 };
        static readonly int[] Dy = new int[] { 0, -1, -1, -1, 0, 1, 1, 1 };

        static int DirIndex(int dx, int dy)
        {
            for (int i = 0; i < 8; i++)
                if (Dx[i] == dx && Dy[i] == dy) return i;
            return 0;
        }

        // Moore-neighbour boundary tracing with Jacob's stopping criterion. (sx,sy) must be the top-left-most pixel.
        static List<int[]> Moore(bool[] m, int w, int h, int sx, int sy)
        {
            List<int[]> pts = new List<int[]>();
            int cx = sx, cy = sy, back = 0;
            int firstBack = back;
            int limit = w * h * 4;
            for (int guard = 0; guard < limit; guard++)
            {
                pts.Add(new int[] { cx, cy });
                int found = -1;
                for (int i = 1; i <= 8; i++)
                {
                    int d = (back + i) & 7;
                    int nx = cx + Dx[d], ny = cy + Dy[d];
                    if (nx >= 0 && ny >= 0 && nx < w && ny < h && m[ny * w + nx]) { found = d; break; }
                }
                if (found < 0) break;
                int pd = (found + 7) & 7;
                int bx = cx + Dx[pd], by = cy + Dy[pd];
                cx += Dx[found];
                cy += Dy[found];
                back = DirIndex(bx - cx, by - cy);
                if (cx == sx && cy == sy && back == firstBack) break;
            }
            return pts;
        }

        static double SegDist(double[] p, double[] a, double[] b)
        {
            double dx = b[0] - a[0], dy = b[1] - a[1];
            double len2 = dx * dx + dy * dy;
            if (len2 == 0) return Math.Sqrt((p[0] - a[0]) * (p[0] - a[0]) + (p[1] - a[1]) * (p[1] - a[1]));
            return Math.Abs(dy * p[0] - dx * p[1] + b[0] * a[1] - b[1] * a[0]) / Math.Sqrt(len2);
        }

        static void Rdp(List<double[]> pts, int i, int j, double eps, bool[] keep)
        {
            if (j <= i + 1) return;
            double best = -1;
            int idx = -1;
            for (int k = i + 1; k < j; k++)
            {
                double d = SegDist(pts[k], pts[i], pts[j]);
                if (d > best) { best = d; idx = k; }
            }
            if (best > eps)
            {
                keep[idx] = true;
                Rdp(pts, i, idx, eps, keep);
                Rdp(pts, idx, j, eps, keep);
            }
        }

        static List<double[]> SimplifyClosed(List<int[]> boundary, double eps)
        {
            List<double[]> pts = new List<double[]>();
            foreach (int[] p in boundary) pts.Add(new double[] { p[0], p[1] });
            int n = pts.Count;
            if (n < 8) return pts;
            int far = 0;
            double fd = -1;
            for (int i = 1; i < n; i++)
            {
                double d = (pts[i][0] - pts[0][0]) * (pts[i][0] - pts[0][0]) + (pts[i][1] - pts[0][1]) * (pts[i][1] - pts[0][1]);
                if (d > fd) { fd = d; far = i; }
            }
            // Treat the loop as two open chains: 0..far and far..n (n wraps to 0).
            List<double[]> ring = new List<double[]>(pts);
            ring.Add(pts[0]);
            bool[] keep = new bool[ring.Count];
            keep[0] = true;
            keep[far] = true;
            keep[ring.Count - 1] = true;
            Rdp(ring, 0, far, eps, keep);
            Rdp(ring, far, ring.Count - 1, eps, keep);
            List<double[]> outPts = new List<double[]>();
            for (int i = 0; i < ring.Count - 1; i++)
                if (keep[i]) outPts.Add(ring[i]);
            return outPts;
        }

        // ---- rendering -------------------------------------------------------------------------------------------

        static Color ToColor(string hex)
        {
            int r, g, b;
            ColorLogic.ToRgb(hex, out r, out g, out b);
            return Color.FromArgb(255, r, g, b);
        }

        static GraphicsPath RoundRect(float size, float radius)
        {
            GraphicsPath p = new GraphicsPath();
            float d = radius * 2;
            p.AddArc(0, 0, d, d, 180, 90);
            p.AddArc(size - d, 0, d, d, 270, 90);
            p.AddArc(size - d, size - d, d, d, 0, 90);
            p.AddArc(0, size - d, d, d, 90, 90);
            p.CloseFigure();
            return p;
        }

        static PointF[] ParsePoints(string points, float scale)
        {
            string[] parts = points.Split(new char[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
            PointF[] pts = new PointF[parts.Length];
            for (int i = 0; i < parts.Length; i++)
            {
                string[] xy = parts[i].Split(',');
                pts[i] = new PointF(float.Parse(xy[0], CultureInfo.InvariantCulture) * scale, float.Parse(xy[1], CultureInfo.InvariantCulture) * scale);
            }
            return pts;
        }

        static Bitmap Render(string hex, GlyphShape shape, int size)
        {
            string bg = ColorLogic.NormalizeHex(hex);
            if (bg == null) throw new ArgumentException("Not a hex colour: " + hex);
            GlyphInfo gi = ColorLogic.Glyph(bg);
            Bitmap bmp = new Bitmap(size, size, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.CompositingQuality = CompositingQuality.HighQuality;
                using (GraphicsPath tile = RoundRect(size, (float)(size * shape.RadiusRatio)))
                using (LinearGradientBrush br = new LinearGradientBrush(new Rectangle(0, 0, size, size + 1), ToColor(ColorLogic.Shade(bg, 0.06)), ToColor(ColorLogic.Shade(bg, -0.06)), LinearGradientMode.Vertical))
                    g.FillPath(br, tile);
                using (SolidBrush sb = new SolidBrush(ToColor(gi.Hex)))
                    g.FillPolygon(sb, ParsePoints(shape.Points, size / 512f));
            }
            return bmp;
        }

        public static byte[] RenderPng(string hex, GlyphShape shape, int size)
        {
            using (Bitmap bmp = Render(hex, shape, size))
            using (MemoryStream ms = new MemoryStream())
            {
                bmp.Save(ms, ImageFormat.Png);
                return ms.ToArray();
            }
        }

        public static byte[] BuildIco(string hex, GlyphShape shape)
        {
            List<byte[]> frames = new List<byte[]>();
            foreach (int s in IcoSizes) frames.Add(RenderPng(hex, shape, s));
            using (MemoryStream ms = new MemoryStream())
            using (BinaryWriter bw = new BinaryWriter(ms))
            {
                bw.Write((ushort)0);
                bw.Write((ushort)1);
                bw.Write((ushort)IcoSizes.Length);
                int offset = 6 + 16 * IcoSizes.Length;
                for (int i = 0; i < IcoSizes.Length; i++)
                {
                    byte wb = (byte)(IcoSizes[i] >= 256 ? 0 : IcoSizes[i]);
                    bw.Write(wb);
                    bw.Write(wb);
                    bw.Write((byte)0);
                    bw.Write((byte)0);
                    bw.Write((ushort)1);
                    bw.Write((ushort)32);
                    bw.Write((uint)frames[i].Length);
                    bw.Write((uint)offset);
                    offset += frames[i].Length;
                }
                foreach (byte[] f in frames) bw.Write(f);
                bw.Flush();
                return ms.ToArray();
            }
        }

        public static string BuildSvg(string hex, GlyphShape shape)
        {
            return ColorLogic.BuildSvg(hex, shape.Points, shape.RadiusRatio);
        }

        // Makes the icon for hex, records it as the current colour in config.json (atomically) and returns the .ico path.
        // Everything that shows the icon (launcher window, shortcuts) reads config.json, so this is the single place that "applies" a colour.
        public static string Apply(string dataDir, string hex, GlyphShape shape)
        {
            string h = ColorLogic.NormalizeHex(hex);
            if (h == null) throw new ArgumentException("Not a hex colour: " + hex);
            string iconsDir = Path.Combine(dataDir, "icons");
            string baseName = "claude-account2-" + h.Substring(1);
            string ico = Path.Combine(iconsDir, baseName + ".ico");
            lock (applyLock)
            {
                WriteSet(iconsDir, baseName, h, shape);
                System.Web.Script.Serialization.JavaScriptSerializer js = new System.Web.Script.Serialization.JavaScriptSerializer();
                Dictionary<string, object> cfg = new Dictionary<string, object>();
                cfg["hex"] = h;
                cfg["icon"] = ico;
                cfg["version"] = DateTime.UtcNow.Ticks.ToString(CultureInfo.InvariantCulture);
                string path = Path.Combine(dataDir, "config.json");
                string tmp = path + ".tmp";
                File.WriteAllText(tmp, js.Serialize(cfg), new UTF8Encoding(false));
                if (File.Exists(path)) File.Delete(path);
                File.Move(tmp, path);
            }
            return ico;
        }

        // Writes <baseName>.svg, <baseName>.png (512 px) and <baseName>.ico into dir.
        public static void WriteSet(string dir, string baseName, string hex, GlyphShape shape)
        {
            Directory.CreateDirectory(dir);
            File.WriteAllText(Path.Combine(dir, baseName + ".svg"), BuildSvg(hex, shape), new UTF8Encoding(false));
            File.WriteAllBytes(Path.Combine(dir, baseName + ".png"), RenderPng(hex, shape, 512));
            File.WriteAllBytes(Path.Combine(dir, baseName + ".ico"), BuildIco(hex, shape));
        }
    }
}
