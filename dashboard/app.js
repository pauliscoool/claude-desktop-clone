(function () {
  'use strict';
  var $ = function (id) { return document.getElementById(id); };
  var HEX_RE = /^#?([0-9a-f]{3}|[0-9a-f]{6})$/i;
  var SIZES = [128, 64, 48, 32, 24, 16];
  var state = null;      // last state from the server
  var draft = null;      // colour being previewed (#rrggbb)
  var toastTimer = null;

  function norm(s) {
    var m = HEX_RE.exec((s || '').trim());
    if (!m) return null;
    var h = m[1].toLowerCase();
    if (h.length === 3) h = h[0] + h[0] + h[1] + h[1] + h[2] + h[2];
    return '#' + h;
  }

  function api(path, body) {
    var opts = { credentials: 'same-origin', headers: { 'X-Requested-With': 'ca2' } };
    if (body !== undefined) {
      opts.method = 'POST';
      opts.headers['Content-Type'] = 'application/json';
      opts.body = JSON.stringify(body);
    }
    return fetch(path, opts).then(function (r) {
      if (!r.ok) throw new Error(r.status === 401 ? 'Session expired. Reopen the dashboard from the Start menu.' : 'Request failed (' + r.status + ')');
      return r.json();
    });
  }

  function toast(msg, bad) {
    var t = $('toast');
    t.textContent = msg;
    t.className = 'show' + (bad ? ' bad' : '');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { t.className = ''; }, 6000);
  }

  function hslToHex(h, s, l) {
    s /= 100; l /= 100;
    var k = function (n) { return (n + h / 30) % 12; };
    var a = s * Math.min(l, 1 - l);
    var f = function (n) { return Math.round(255 * (l - a * Math.max(-1, Math.min(k(n) - 3, Math.min(9 - k(n), 1))))); };
    return '#' + [f(0), f(8), f(4)].map(function (v) { return ('0' + v.toString(16)).slice(-2); }).join('');
  }

  function rgb(hex) { return [parseInt(hex.substr(1, 2), 16), parseInt(hex.substr(3, 2), 16), parseInt(hex.substr(5, 2), 16)]; }
  function lum(hex) {
    var c = rgb(hex).map(function (v) { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); });
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
  }
  function contrast(a, b) { var x = lum(a), y = lum(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); }

  // Mirrors ColorLogic.Glyph on the server, for instant feedback; the server stays the source of truth for the icon files.
  function glyphFor(hex) {
    var c = rgb(hex), br = (0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2]) / 255;
    var tier = br < 0.50 ? 'white' : (br <= 0.62 ? 'gray' : 'black');
    var star = { white: '#ffffff', gray: '#34343a', black: '#0a0a0a' }[tier];
    if (contrast(hex, star) < 3) {
      tier = contrast(hex, '#ffffff') >= contrast(hex, '#0a0a0a') ? 'white' : 'black';
      star = tier === 'white' ? '#ffffff' : '#0a0a0a';
    }
    return { tier: tier, hex: star, contrast: contrast(hex, star) };
  }

  function url(kind, hex, extra) { return '/api/' + kind + '?hex=' + encodeURIComponent(hex) + (extra || ''); }

  function render() {
    var hex = draft;
    $('big').src = url('preview.svg', hex);
    $('logo').src = url('preview.png', hex, '&size=64');
    var tb = document.querySelectorAll('.tb');
    for (var i = 0; i < tb.length; i++) tb[i].src = url('preview.png', hex, '&size=32');
    $('f-hex').textContent = hex;
    var gl = glyphFor(hex);
    $('f-star').textContent = gl.tier + ' (' + gl.hex + ')';
    $('f-contrast').textContent = gl.contrast.toFixed(1) + ' : 1';
    $('f-applied').textContent = state ? (state.hex === hex ? 'yes, this is your current icon' : 'no, current is ' + state.hex) : '-';
    $('dl-svg').href = url('download', hex, '&fmt=svg');
    $('dl-png').href = url('download', hex, '&fmt=png');
    $('dl-ico').href = url('download', hex, '&fmt=ico');
    $('picker').value = hex;
    if (document.activeElement !== $('hex')) $('hex').value = hex;
    var sw = document.querySelectorAll('.sw');
    for (var j = 0; j < sw.length; j++) sw[j].setAttribute('aria-pressed', String(sw[j].getAttribute('data-hex') === hex));
    var figs = document.querySelectorAll('.sizes img');
    for (var k = 0; k < figs.length; k++) figs[k].src = url('preview.png', hex, '&size=' + figs[k].getAttribute('data-size'));
  }

  function setDraft(hex) {
    var n = norm(hex);
    if (!n) return false;
    draft = n;
    render();
    return true;
  }

  function buildSwatches() {
    var box = $('swatches');
    state.presets.forEach(function (p) {
      var b = document.createElement('button');
      b.type = 'button';
      b.className = 'sw';
      b.setAttribute('data-hex', p.hex);
      b.setAttribute('aria-label', p.name + ' ' + p.hex);
      var chip = document.createElement('span');
      chip.className = 'chip';
      chip.style.background = p.hex;
      var label = document.createElement('span');
      label.textContent = p.name;
      b.appendChild(chip);
      b.appendChild(label);
      b.addEventListener('click', function () { $('hex-error').hidden = true; setDraft(p.hex); });
      box.appendChild(b);
    });
    var sizes = $('sizes');
    SIZES.forEach(function (s) {
      var f = document.createElement('figure');
      var img = document.createElement('img');
      img.width = s; img.height = s; img.alt = s + ' pixel icon'; img.setAttribute('data-size', String(s));
      var c = document.createElement('figcaption');
      c.textContent = s + ' px';
      f.appendChild(img); f.appendChild(c); sizes.appendChild(f);
    });
  }

  function load() {
    return api('/api/state').then(function (s) {
      var first = state === null;
      state = s;
      if (first) { buildSwatches(); draft = s.hex; }
      $('foot').textContent = 'Icons folder: ' + s.iconsDir;
      render();
    });
  }

  $('picker').addEventListener('input', function (e) { $('hex-error').hidden = true; setDraft(e.target.value); });
  $('hue').addEventListener('input', function (e) { $('hex-error').hidden = true; setDraft(hslToHex(Number(e.target.value), 78, 55)); });
  $('hex').addEventListener('input', function (e) {
    var ok = norm(e.target.value) !== null;
    $('hex-error').hidden = ok || e.target.value === '';
    if (ok) setDraft(e.target.value);
  });
  $('hex').addEventListener('blur', function () { $('hex').value = draft; $('hex-error').hidden = true; });

  $('apply').addEventListener('click', function () {
    var btn = $('apply');
    btn.disabled = true;
    api('/api/apply', { hex: draft }).then(function (s) {
      state = s;
      render();
      toast('Applied ' + s.hex + '. Your shortcuts and the open window update within a few seconds.');
    }).catch(function (e) { toast(e.message, true); }).then(function () { btn.disabled = false; });
  });

  $('build-all').addEventListener('click', function () {
    var btn = $('build-all');
    btn.disabled = true;
    api('/api/build-all', {}).then(function (d) {
      toast('Wrote ' + d.files + ' files (' + d.count + ' colors x SVG, PNG, ICO) to ' + d.dir);
    }).catch(function (e) { toast(e.message, true); }).then(function () { btn.disabled = false; });
  });

  $('quit').addEventListener('click', function () {
    api('/api/shutdown', {}).then(function () { document.body.textContent = 'Dashboard closed. You can close this window.'; window.close(); })
      .catch(function (e) { toast(e.message, true); });
  });

  load().catch(function (e) { toast(e.message, true); });
})();
