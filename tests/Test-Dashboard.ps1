# Windows-only integration test for the dashboard server: starts it for real and probes the security rules.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'scripts\lib\Common.ps1')
Import-Engine
Add-Type -TypeDefinition @'
public static class TrustAnyCert {
  public static System.Net.Security.RemoteCertificateValidationCallback Callback = delegate { return true; };
}
'@
[System.Net.ServicePointManager]::ServerCertificateValidationCallback = [TrustAnyCert]::Callback
[System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12

$failed = 0
function Check([string]$name, [bool]$ok, [string]$detail = '') {
    if ($ok) { "ok   $name" } else { $script:failed++; "FAIL $name $detail" }
}

$data = Join-Path $env:TEMP ("ca2-test-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $data | Out-Null
$shape = New-Object ClaudeAccount2.GlyphShape
$shape.Points = '10,10 500,10 255,500'; $shape.RadiusRatio = 0.235
$cert = [ClaudeAccount2.TlsCert]::CreateLocalhost()
$token = 'a' * 64
$server = $null
# Windows reserves some port ranges (Hyper-V, WSL), so try a few.
foreach ($try in 1..20) {
    $port = 47000 + (Get-Random -Maximum 1500)
    try {
        $server = New-Object ClaudeAccount2.DashServer $port, $cert, $token, (Join-Path $root 'dashboard'), $data, $shape
        $server.Start(); break
    } catch [System.Net.Sockets.SocketException] { $server = $null }
}
if (-not $server) { throw 'Could not find a free port.' }

function Send([string]$Method, [string]$Path, [hashtable]$Headers = @{}, [string]$Body = $null, [string]$HostHeader = "127.0.0.1:$port") {
    $r = [System.Net.HttpWebRequest]::Create("https://127.0.0.1:$port$Path")
    $r.Method = $Method; $r.AllowAutoRedirect = $false; $r.Timeout = 8000; $r.Host = $HostHeader
    foreach ($k in $Headers.Keys) {
        if ($k -eq 'Content-Type') { $r.ContentType = $Headers[$k] } else { $r.Headers[$k] = $Headers[$k] }
    }
    if ($Body) { $bytes = [Text.Encoding]::UTF8.GetBytes($Body); $r.ContentLength = $bytes.Length; $s = $r.GetRequestStream(); $s.Write($bytes, 0, $bytes.Length); $s.Close() }
    try { $resp = $r.GetResponse() } catch [System.Net.WebException] { $resp = $_.Exception.Response; if (-not $resp) { return [pscustomobject]@{ Status = 0; Headers = @{}; Bytes = @(); Text = $_.Exception.Message } } }
    $ms = New-Object IO.MemoryStream; $resp.GetResponseStream().CopyTo($ms); $b = $ms.ToArray()
    $out = [pscustomobject]@{ Status = [int]$resp.StatusCode; Headers = $resp.Headers; Bytes = $b; Text = [Text.Encoding]::UTF8.GetString($b) }
    $resp.Close(); $out
}

try {
    $cookie = @{ Cookie = "ca2=$token" }
    $post = @{ Cookie = "ca2=$token"; Origin = "https://127.0.0.1:$port"; 'X-Requested-With' = 'ca2'; 'Content-Type' = 'application/json' }

    # --- authentication
    Check 'no token -> 401' ((Send GET '/').Status -eq 401)
    Check 'wrong token -> 401' ((Send GET '/?t=nope').Status -eq 401)
    $login = Send GET "/?t=$token"
    Check 'right token -> 302 to / (token leaves the URL)' ($login.Status -eq 302 -and $login.Headers['Location'] -eq '/')
    $sc = $login.Headers['Set-Cookie']
    Check 'cookie is HttpOnly, Secure, SameSite=Strict' ($sc -match 'HttpOnly' -and $sc -match 'Secure' -and $sc -match 'SameSite=Strict')
    Check 'page needs the cookie' ((Send GET '/').Status -eq 401)
    Check 'api needs the cookie' ((Send GET '/api/state').Status -eq 401)

    # --- pages and headers
    $page = Send GET '/' $cookie
    Check 'index.html served with the cookie' ($page.Status -eq 200 -and $page.Text -match 'Icon colors')
    Check 'CSP forbids inline script and other origins' ($page.Headers['Content-Security-Policy'] -match "default-src 'none'" -and $page.Headers['Content-Security-Policy'] -match "script-src 'self'")
    Check 'frame, sniff and referrer protections' ($page.Headers['X-Frame-Options'] -eq 'DENY' -and $page.Headers['X-Content-Type-Options'] -eq 'nosniff' -and $page.Headers['Referrer-Policy'] -eq 'no-referrer')
    Check 'no CORS header is ever sent' (-not $page.Headers['Access-Control-Allow-Origin'])
    Check 'app.js and style.css served' ((Send GET '/app.js' $cookie).Status -eq 200 -and (Send GET '/style.css' $cookie).Status -eq 200)

    # --- host and origin (DNS rebinding / CSRF)
    Check 'foreign Host header -> 400' ((Send GET '/api/state' $cookie $null 'evil.example').Status -eq 400)
    Check 'POST without Origin -> 403' ((Send POST '/api/apply' @{ Cookie = "ca2=$token"; 'Content-Type' = 'application/json' } '{"hex":"#ff0000"}').Status -eq 403)
    Check 'POST from another origin -> 403' ((Send POST '/api/apply' @{ Cookie = "ca2=$token"; Origin = 'https://evil.example'; 'X-Requested-With' = 'ca2'; 'Content-Type' = 'application/json' } '{"hex":"#ff0000"}').Status -eq 403)
    Check 'POST without X-Requested-With -> 403' ((Send POST '/api/apply' @{ Cookie = "ca2=$token"; Origin = "https://127.0.0.1:$port"; 'Content-Type' = 'application/json' } '{"hex":"#ff0000"}').Status -eq 403)

    # --- api
    $st = (Send GET '/api/state' $cookie).Text | ConvertFrom-Json
    Check 'state lists all 14 presets with a star colour each' ($st.presets.Count -eq 14 -and ($st.presets | Where-Object { -not $_.glyph.hex }).Count -eq 0)
    $svg = Send GET '/api/preview.svg?hex=%23ef4444' $cookie
    Check 'svg preview is valid XML and white-on-red' ($svg.Status -eq 200 -and ([xml]$svg.Text).svg.polygon.fill -eq '#ffffff')
    $png = Send GET '/api/preview.png?hex=%2322c55e&size=64' $cookie
    Check 'png preview has PNG magic bytes' ($png.Status -eq 200 -and $png.Bytes[1] -eq 80 -and $png.Bytes[2] -eq 78 -and $png.Bytes[3] -eq 71)
    $dl = Send GET '/api/download?hex=%238b5cf6&fmt=ico' $cookie
    Check 'ico download is an attachment with an ICO header' ($dl.Status -eq 200 -and $dl.Headers['Content-Disposition'] -match 'attachment; filename="claude-account2-8b5cf6.ico"' -and $dl.Bytes[2] -eq 1)

    # --- input validation
    foreach ($bad in 'zzz', '%23gggggg', '%22%3E%3Cscript%3E', '%23fff%0d%0aX-Evil:1', '') {
        Check "bad hex '$bad' -> 400" ((Send GET "/api/preview.svg?hex=$bad" $cookie).Status -eq 400)
    }
    Check 'unsupported size -> 400' ((Send GET '/api/preview.png?hex=%23ffffff&size=9999' $cookie).Status -eq 400)
    Check 'unsupported download format -> 400' ((Send GET '/api/download?hex=%23ffffff&fmt=exe' $cookie).Status -eq 400)
    Check 'path traversal -> 404' ((Send GET '/..%2f..%2fWindows%2fwin.ini' $cookie).Status -eq 404 -or (Send GET '/..%2f..%2fWindows%2fwin.ini' $cookie).Status -eq 400)
    Check 'unknown path -> 404' ((Send GET '/api/nope' $cookie).Status -eq 404)
    Check 'invalid JSON body -> 400' ((Send POST '/api/apply' $post '{not json').Status -eq 400)
    Check 'bad colour in body -> 400' ((Send POST '/api/apply' $post '{"hex":"red; calc"}').Status -eq 400)
    Check 'oversized body is refused' ((Send POST '/api/apply' $post ('{"hex":"' + ('a' * 6000) + '"}')).Status -ne 200)

    # --- apply writes the icon files and config
    $ap = Send POST '/api/apply' $post '{"hex":"#F97316"}'
    $cfg = Get-Content (Join-Path $data 'config.json') -Raw | ConvertFrom-Json
    Check 'apply -> 200, normalised colour saved' ($ap.Status -eq 200 -and $cfg.hex -eq '#f97316')
    Check 'apply wrote svg, png and ico' ((Test-Path ([IO.Path]::ChangeExtension($cfg.icon, 'svg'))) -and (Test-Path ([IO.Path]::ChangeExtension($cfg.icon, 'png'))) -and (Test-Path $cfg.icon))
    $all = Send POST '/api/build-all' $post '{}'
    Check 'build-all writes 3 files per preset' ($all.Status -eq 200 -and (Get-ChildItem (Join-Path $data 'icons\presets')).Count -eq 42)

    # --- transport
    $plain = $false
    try { $c = New-Object Net.Sockets.TcpClient('127.0.0.1', $port); $c.ReceiveTimeout = 3000; $s = $c.GetStream(); $b = [Text.Encoding]::ASCII.GetBytes("GET / HTTP/1.1`r`nHost: 127.0.0.1:$port`r`n`r`n"); $s.Write($b, 0, $b.Length); $buf = New-Object byte[] 64; $n = $s.Read($buf, 0, 64); $plain = ($n -gt 0 -and [Text.Encoding]::ASCII.GetString($buf, 0, $n) -match 'HTTP/1') ; $c.Close() } catch { $plain = $false }
    Check 'cleartext HTTP is never answered' (-not $plain)
    $listeners = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue
    Check 'listens on 127.0.0.1 only' (($listeners | Where-Object { $_.LocalAddress -ne '127.0.0.1' }).Count -eq 0 -and ($listeners | Measure-Object).Count -ge 1)
    Check 'shutdown request is honoured' ((Send POST '/api/shutdown' $post '{}').Status -eq 200 -and $server.ShutdownRequested)
}
finally {
    $server.Stop(); $cert.Dispose()
    Remove-Item $data -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failed) { "$failed check(s) failed"; exit 1 }
