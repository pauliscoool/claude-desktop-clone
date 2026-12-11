// Tiny HTTPS server for the colour dashboard. Loopback only, TLS 1.2, random per-session token.
// C# 5 syntax only (Windows PowerShell 5.1).
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

namespace ClaudeAccount2
{
    public static class TlsCert
    {
        // A fresh in-memory certificate for every run: nothing is added to any certificate store and no key is kept on disk.
        public static X509Certificate2 CreateLocalhost()
        {
            using (ECDsa key = ECDsa.Create(ECCurve.NamedCurves.nistP256))
            {
                CertificateRequest req = new CertificateRequest("CN=localhost", key, HashAlgorithmName.SHA256);
                SubjectAlternativeNameBuilder san = new SubjectAlternativeNameBuilder();
                san.AddIpAddress(IPAddress.Loopback);
                san.AddDnsName("localhost");
                req.CertificateExtensions.Add(san.Build());
                req.CertificateExtensions.Add(new X509BasicConstraintsExtension(false, false, 0, true));
                req.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.DigitalSignature, true));
                req.CertificateExtensions.Add(new X509EnhancedKeyUsageExtension(new OidCollection { new Oid("1.3.6.1.5.5.7.3.1") }, true));
                using (X509Certificate2 cert = req.CreateSelfSigned(DateTimeOffset.UtcNow.AddMinutes(-5), DateTimeOffset.UtcNow.AddDays(2)))
                {
                    // Schannel cannot use a purely ephemeral key, so round-trip through an in-memory PFX.
                    string pw = Guid.NewGuid().ToString("N");
                    return new X509Certificate2(cert.Export(X509ContentType.Pfx, pw), pw, X509KeyStorageFlags.Exportable);
                }
            }
        }

        // Base64 SHA-256 of the SubjectPublicKeyInfo: the format Chromium's --ignore-certificate-errors-spki-list expects.
        public static string SpkiPin(X509Certificate2 cert)
        {
            byte[] der = cert.RawData;
            int p = 0;
            p += HeaderLen(der, p);                 // Certificate SEQUENCE
            p += HeaderLen(der, p);                 // TBSCertificate SEQUENCE
            if (der[p] == 0xA0) p += TotalLen(der, p);  // [0] version
            p += TotalLen(der, p);                  // serialNumber
            p += TotalLen(der, p);                  // signature algorithm
            p += TotalLen(der, p);                  // issuer
            p += TotalLen(der, p);                  // validity
            p += TotalLen(der, p);                  // subject
            int len = TotalLen(der, p);             // subjectPublicKeyInfo
            byte[] spki = new byte[len];
            Array.Copy(der, p, spki, 0, len);
            using (SHA256 sha = SHA256.Create()) return Convert.ToBase64String(sha.ComputeHash(spki));
        }

        static int HeaderLen(byte[] b, int pos)
        {
            int first = b[pos + 1];
            return first < 0x80 ? 2 : 2 + (first & 0x7F);
        }

        static int TotalLen(byte[] b, int pos)
        {
            int first = b[pos + 1];
            int len = 0;
            if (first < 0x80) len = first;
            else for (int i = 0; i < (first & 0x7F); i++) len = (len << 8) | b[pos + 2 + i];
            return HeaderLen(b, pos) + len;
        }
    }

    sealed class HttpReq
    {
        public string Method;
        public string Path;
        public Dictionary<string, string> Query = new Dictionary<string, string>();
        public Dictionary<string, string> Headers = new Dictionary<string, string>();
        public string Body = "";
        public string Header(string name)
        {
            string v;
            return Headers.TryGetValue(name, out v) ? v : null;
        }
        public string Q(string name)
        {
            string v;
            return Query.TryGetValue(name, out v) ? v : null;
        }
    }

    sealed class HttpRes
    {
        public int Status = 200;
        public string ContentType = "text/plain; charset=utf-8";
        public byte[] Body = new byte[0];
        public List<string> Extra = new List<string>();
    }

    public sealed class DashServer
    {
        const int MaxHeaderBytes = 16384;
        const int MaxBodyBytes = 4096;
        const int MaxConnections = 32;

        readonly int port;
        readonly X509Certificate2 cert;
        readonly string token;
        readonly string webDir;
        readonly string dataDir;
        readonly GlyphShape shape;
        readonly JavaScriptSerializer json = new JavaScriptSerializer();
        TcpListener listener;
        volatile bool stopping;
        long lastActivityTicks = DateTime.UtcNow.Ticks;
        int active;
        readonly object cfgLock = new object();

        public DashServer(int port, X509Certificate2 cert, string token, string webDir, string dataDir, GlyphShape shape)
        {
            this.port = port;
            this.cert = cert;
            this.token = token;
            this.webDir = webDir;
            this.dataDir = dataDir;
            this.shape = shape;
        }

        public DateTime LastActivityUtc { get { return new DateTime(Interlocked.Read(ref lastActivityTicks), DateTimeKind.Utc); } }
        public bool ShutdownRequested { get; private set; }
        public string ConfigPath { get { return Path.Combine(dataDir, "config.json"); } }

        public void Start()
        {
            listener = new TcpListener(IPAddress.Loopback, port);   // loopback only, never 0.0.0.0
            listener.Start(16);
            Thread t = new Thread(AcceptLoop);
            t.IsBackground = true;
            t.Start();
        }

        public void Stop()
        {
            stopping = true;
            try { listener.Stop(); } catch (SocketException) { }
        }

        void AcceptLoop()
        {
            while (!stopping)
            {
                TcpClient c;
                try { c = listener.AcceptTcpClient(); }
                catch (SocketException) { break; }
                catch (ObjectDisposedException) { break; }
                if (Interlocked.Increment(ref active) > MaxConnections) { Interlocked.Decrement(ref active); c.Close(); continue; }
                ThreadPool.QueueUserWorkItem(Handle, c);
            }
        }

        void Handle(object state)
        {
            TcpClient c = (TcpClient)state;
            try
            {
                c.ReceiveTimeout = 5000;
                c.SendTimeout = 5000;
                using (SslStream ssl = new SslStream(c.GetStream(), false))
                {
                    ssl.AuthenticateAsServer(cert, false, SslProtocols.Tls12, false);
                    HttpRes res;
                    try
                    {
                        HttpReq req = ReadRequest(ssl);
                        res = req == null ? Text(400, "Bad request") : Route(req);
                    }
                    catch (Exception)
                    {
                        res = Text(500, "Server error");   // never leak internals
                    }
                    Write(ssl, res);
                }
            }
            catch (Exception) { /* client went away or TLS failed: nothing to report */ }
            finally
            {
                c.Close();
                Interlocked.Decrement(ref active);
            }
        }

        // ---- HTTP plumbing ---------------------------------------------------------------------------------------

        static HttpReq ReadRequest(Stream s)
        {
            byte[] buf = new byte[MaxHeaderBytes];
            int len = 0, headerEnd = -1;
            while (headerEnd < 0)
            {
                if (len == buf.Length) return null;
                int n = s.Read(buf, len, buf.Length - len);
                if (n <= 0) return null;
                len += n;
                for (int i = 0; i + 3 < len && headerEnd < 0; i++)
                    if (buf[i] == 13 && buf[i + 1] == 10 && buf[i + 2] == 13 && buf[i + 3] == 10) headerEnd = i;
            }
            string[] lines = Encoding.ASCII.GetString(buf, 0, headerEnd).Split(new string[] { "\r\n" }, StringSplitOptions.None);
            string[] rl = lines[0].Split(' ');
            if (rl.Length != 3 || !rl[2].StartsWith("HTTP/1.")) return null;
            HttpReq req = new HttpReq();
            req.Method = rl[0];
            if (req.Method != "GET" && req.Method != "POST") return null;
            string target = rl[1];
            if (!target.StartsWith("/") || target.StartsWith("//")) return null;
            int qi = target.IndexOf('?');
            req.Path = qi < 0 ? target : target.Substring(0, qi);
            if (qi >= 0)
                foreach (string pair in target.Substring(qi + 1).Split('&'))
                {
                    if (pair.Length == 0) continue;
                    int eq = pair.IndexOf('=');
                    string k = WebUtility.UrlDecode(eq < 0 ? pair : pair.Substring(0, eq));
                    string v = eq < 0 ? "" : WebUtility.UrlDecode(pair.Substring(eq + 1));
                    req.Query[k] = v;
                }
            for (int i = 1; i < lines.Length && i < 60; i++)
            {
                int c = lines[i].IndexOf(':');
                if (c <= 0) continue;
                req.Headers[lines[i].Substring(0, c).Trim().ToLowerInvariant()] = lines[i].Substring(c + 1).Trim();
            }
            int bodyLen = 0;
            string cl = req.Header("content-length");
            if (cl != null && (!int.TryParse(cl, NumberStyles.None, CultureInfo.InvariantCulture, out bodyLen) || bodyLen < 0 || bodyLen > MaxBodyBytes)) return null;
            if (req.Header("transfer-encoding") != null) return null;
            if (bodyLen > 0)
            {
                byte[] body = new byte[bodyLen];
                int have = Math.Min(len - (headerEnd + 4), bodyLen);
                Array.Copy(buf, headerEnd + 4, body, 0, have);
                while (have < bodyLen)
                {
                    int n = s.Read(body, have, bodyLen - have);
                    if (n <= 0) return null;
                    have += n;
                }
                req.Body = Encoding.UTF8.GetString(body);
            }
            return req;
        }

        static void Write(Stream s, HttpRes r)
        {
            string reason = r.Status == 200 ? "OK" : r.Status == 302 ? "Found" : r.Status == 400 ? "Bad Request" : r.Status == 401 ? "Unauthorized" : r.Status == 403 ? "Forbidden" : r.Status == 404 ? "Not Found" : "Error";
            StringBuilder sb = new StringBuilder();
            sb.Append("HTTP/1.1 " + r.Status + " " + reason + "\r\n");
            sb.Append("Content-Type: " + r.ContentType + "\r\n");
            sb.Append("Content-Length: " + r.Body.Length + "\r\n");
            sb.Append("Connection: close\r\n");
            sb.Append("Cache-Control: no-store\r\n");
            sb.Append("X-Content-Type-Options: nosniff\r\n");
            sb.Append("X-Frame-Options: DENY\r\n");
            sb.Append("Referrer-Policy: no-referrer\r\n");
            sb.Append("Cross-Origin-Resource-Policy: same-origin\r\n");
            sb.Append("Permissions-Policy: camera=(), microphone=(), geolocation=()\r\n");
            sb.Append("Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'\r\n");
            foreach (string h in r.Extra) sb.Append(h + "\r\n");
            sb.Append("\r\n");
            byte[] head = Encoding.ASCII.GetBytes(sb.ToString());
            s.Write(head, 0, head.Length);
            s.Write(r.Body, 0, r.Body.Length);
            s.Flush();
        }

        static HttpRes Text(int status, string text)
        {
            HttpRes r = new HttpRes();
            r.Status = status;
            r.Body = Encoding.UTF8.GetBytes(text);
            return r;
        }

        HttpRes Json(object o)
        {
            HttpRes r = new HttpRes();
            r.ContentType = "application/json; charset=utf-8";
            r.Body = Encoding.UTF8.GetBytes(json.Serialize(o));
            return r;
        }

        static HttpRes Bytes(string type, byte[] body, string downloadName)
        {
            HttpRes r = new HttpRes();
            r.ContentType = type;
            r.Body = body;
            if (downloadName != null) r.Extra.Add("Content-Disposition: attachment; filename=\"" + downloadName + "\"");
            return r;
        }

        static bool FixedEquals(string a, string b)
        {
            if (a == null || b == null) return false;
            int diff = a.Length ^ b.Length;
            for (int i = 0; i < Math.Min(a.Length, b.Length); i++) diff |= a[i] ^ b[i];
            return diff == 0;
        }

        // ---- routing ---------------------------------------------------------------------------------------------

        bool HostOk(HttpReq r)
        {
            string h = r.Header("host");
            return h == "127.0.0.1:" + port || h == "localhost:" + port;   // blocks DNS-rebinding
        }

        bool Authed(HttpReq r)
        {
            string cookie = r.Header("cookie");
            if (cookie == null) return false;
            foreach (string part in cookie.Split(';'))
            {
                string p = part.Trim();
                if (p.StartsWith("ca2=") && FixedEquals(p.Substring(4), token)) return true;
            }
            return false;
        }

        bool OriginOk(HttpReq r)
        {
            string o = r.Header("origin");
            return (o == "https://127.0.0.1:" + port || o == "https://localhost:" + port) && r.Header("x-requested-with") == "ca2";
        }

        HttpRes Route(HttpReq r)
        {
            if (!HostOk(r)) return Text(400, "Bad host");
            Interlocked.Exchange(ref lastActivityTicks, DateTime.UtcNow.Ticks);

            if (r.Method == "GET" && r.Path == "/" && r.Q("t") != null)
            {
                if (!FixedEquals(r.Q("t"), token)) return Text(401, "Unauthorized");
                HttpRes redirect = Text(302, "");
                redirect.Extra.Add("Location: /");
                redirect.Extra.Add("Set-Cookie: ca2=" + token + "; Path=/; HttpOnly; Secure; SameSite=Strict");
                return redirect;
            }
            if (!Authed(r)) return Text(401, "Unauthorized. Open the dashboard from its Start menu shortcut.");
            if (r.Method == "POST" && !OriginOk(r)) return Text(403, "Forbidden");

            if (r.Method == "GET")
            {
                switch (r.Path)
                {
                    case "/": return Static("index.html", "text/html; charset=utf-8");
                    case "/app.js": return Static("app.js", "text/javascript; charset=utf-8");
                    case "/style.css": return Static("style.css", "text/css; charset=utf-8");
                    case "/api/state": return Json(State());
                    case "/api/preview.svg": return Preview(r, "svg");
                    case "/api/preview.png": return Preview(r, "png");
                    case "/api/download": return Download(r);
                }
            }
            else
            {
                switch (r.Path)
                {
                    case "/api/apply": return Apply(r);
                    case "/api/build-all": return BuildAll();
                    case "/api/shutdown":
                        ShutdownRequested = true;
                        return Json(new Dictionary<string, object> { { "ok", true } });
                }
            }
            return Text(404, "Not found");
        }

        HttpRes Static(string file, string type)
        {
            string path = Path.Combine(webDir, file);   // file names are constants above: no user input reaches here
            if (!File.Exists(path)) return Text(404, "Not found");
            return Bytes(type, File.ReadAllBytes(path), null);
        }

        // ---- API -------------------------------------------------------------------------------------------------

        Dictionary<string, object> GlyphDict(string hex)
        {
            GlyphInfo g = ColorLogic.Glyph(hex);
            Dictionary<string, object> d = new Dictionary<string, object>();
            d["hex"] = g.Hex;
            d["tier"] = g.Tier;
            d["brightness"] = Math.Round(g.Brightness, 3);
            d["contrast"] = Math.Round(g.Contrast, 2);
            return d;
        }

        string CurrentHex()
        {
            try
            {
                lock (cfgLock)
                {
                    if (File.Exists(ConfigPath))
                    {
                        Dictionary<string, object> cfg = json.DeserializeObject(File.ReadAllText(ConfigPath)) as Dictionary<string, object>;
                        object h;
                        if (cfg != null && cfg.TryGetValue("hex", out h))
                        {
                            string n = ColorLogic.NormalizeHex(h as string);   // a tampered config.json cannot inject anything
                            if (n != null) return n;
                        }
                    }
                }
            }
            catch (Exception) { }
            return ColorLogic.FindPreset("blue").Hex;
        }

        Dictionary<string, object> State()
        {
            string cur = CurrentHex();
            Dictionary<string, object> st = new Dictionary<string, object>();
            st["hex"] = cur;
            Preset p = ColorLogic.FindPreset(cur);
            st["name"] = p == null ? "custom" : p.Name;
            st["glyph"] = GlyphDict(cur);
            List<object> presets = new List<object>();
            foreach (Preset pr in ColorLogic.Presets)
            {
                Dictionary<string, object> d = new Dictionary<string, object>();
                d["name"] = pr.Name;
                d["hex"] = pr.Hex;
                d["glyph"] = GlyphDict(pr.Hex);
                presets.Add(d);
            }
            st["presets"] = presets;
            st["iconsDir"] = Path.Combine(dataDir, "icons");
            st["presetsDir"] = Path.Combine(dataDir, "icons", "presets");
            return st;
        }

        HttpRes Preview(HttpReq r, string kind)
        {
            string hex = ColorLogic.NormalizeHex(r.Q("hex"));
            if (hex == null) return Text(400, "Bad colour");
            if (kind == "svg") return Bytes("image/svg+xml; charset=utf-8", Encoding.UTF8.GetBytes(IconEngine.BuildSvg(hex, shape)), null);
            int size;
            if (!int.TryParse(r.Q("size") ?? "256", NumberStyles.None, CultureInfo.InvariantCulture, out size) || Array.IndexOf(IconEngine.PngSizes, size) < 0)
                return Text(400, "Bad size");
            return Bytes("image/png", IconEngine.RenderPng(hex, shape, size), null);
        }

        HttpRes Download(HttpReq r)
        {
            string hex = ColorLogic.NormalizeHex(r.Q("hex"));
            if (hex == null) return Text(400, "Bad colour");
            string name = "claude-account2-" + hex.Substring(1);
            switch (r.Q("fmt"))
            {
                case "svg": return Bytes("image/svg+xml; charset=utf-8", Encoding.UTF8.GetBytes(IconEngine.BuildSvg(hex, shape)), name + ".svg");
                case "png": return Bytes("image/png", IconEngine.RenderPng(hex, shape, 512), name + ".png");
                case "ico": return Bytes("image/x-icon", IconEngine.BuildIco(hex, shape), name + ".ico");
            }
            return Text(400, "Bad format");
        }

        static string BodyHex(HttpReq r, JavaScriptSerializer js)
        {
            Dictionary<string, object> body = js.DeserializeObject(r.Body) as Dictionary<string, object>;
            object h;
            if (body == null || !body.TryGetValue("hex", out h)) return null;
            return ColorLogic.NormalizeHex(h as string);
        }

        HttpRes Apply(HttpReq r)
        {
            string hex;
            try { hex = BodyHex(r, json); }
            catch (Exception) { return Text(400, "Bad request"); }
            if (hex == null) return Text(400, "Bad colour");
            lock (cfgLock) IconEngine.Apply(dataDir, hex, shape);
            return Json(State());
        }

        HttpRes BuildAll()
        {
            string dir = Path.Combine(dataDir, "icons", "presets");
            foreach (Preset p in ColorLogic.Presets) IconEngine.WriteSet(dir, p.Name, p.Hex, shape);
            Dictionary<string, object> d = new Dictionary<string, object>();
            d["dir"] = dir;
            d["count"] = ColorLogic.Presets.Length;
            d["files"] = ColorLogic.Presets.Length * 3;
            return Json(d);
        }
    }
}
