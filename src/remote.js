// ================= DotBase Remote (iPhone only) =================
// A remote for the Samsung (Tizen) TV: touchpad or arrow pad, volume and channel,
// numbers, typing, media keys, power (Wake-on-LAN), and app shortcuts — including
// your own TV apps such as DB Music and DotKick. The work is done in tvremote.rs.
const RemoteView = (() => {
  const R = {
    loaded: false, tvs: [], apps: [], ip: null, connected: null, busy: '', error: '',
    pad: localStorage.getItem('db.remote.pad') || 'touch',     // 'touch' | 'arrows'
    panel: '',                                                 // '' | 'num' | 'kbd'
    playing: true, scanning: false, found: null,
  };
  let C = null, root = null;
  const api = () => window.dotbase.remote;
  const esc = (s) => C.esc(s);
  const ic = (n) => C.icon(n);
  const tv = () => R.tvs.find((t) => t.ip === R.ip);

  // Ready-made shortcuts (Samsung store app ids).
  const PRESETS = [
    { name: 'YouTube', id: '111299001912', c: '#ff3b30' },
    { name: 'Netflix', id: '3201907018807', c: '#e50914' },
    { name: 'Prime Video', id: '3201910019365', c: '#1f9bd8' },
    { name: 'Disney+', id: '3201901017640', c: '#1d3fa8' },
    { name: 'Spotify', id: '3201606009684', c: '#1db954' },
    { name: 'Internet', id: 'org.tizen.browser', c: '#6b7280' },
  ];

  async function load() {
    try {
      const s = await api().state();
      R.tvs = s.tvs || []; R.apps = s.apps || [];
      R.ip = s.connected || s.last || (R.tvs[0] && R.tvs[0].ip) || null;
      R.connected = s.connected || null;
    } catch (e) { R.error = String(e); }
    R.loaded = true;
    if (R.ip && !R.connected) connect(R.ip, true);
  }
  const rerender = () => { if (root && root.isConnected) render(currentTab, root, C); };

  async function connect(ip, quiet) {
    R.busy = 'connect'; R.error = ''; rerender();
    try {
      const s = await api().connect(ip);
      R.tvs = s.tvs; R.ip = ip; R.connected = ip;
      if (!quiet) C.toast('remote', 'Connected', (tv() || {}).name || ip);
    } catch (e) {
      R.connected = null; R.ip = ip;
      R.error = String(e);
    }
    R.busy = ''; rerender();
  }

  // ---------- sending keys ----------
  let lastErr = 0;
  async function key(k, cmd) {
    if (!R.ip) { C.toast('remote', 'No TV yet', 'Pick your TV in the TVs tab.'); return; }
    try { await api().key(R.ip, k, cmd); if (!R.connected) { R.connected = R.ip; R.error = ''; rerender(); } }
    catch (e) {
      R.connected = null; R.error = String(e);
      if (Date.now() - lastErr > 3000) { lastErr = Date.now(); C.toast('remote', 'TV not reachable', String(e)); rerender(); }
    }
  }
  // Hold to repeat (volume, arrows): first after 380 ms, then every 110 ms.
  function holdable(el, k) {
    let t1 = null, t2 = null;
    const stop = () => { clearTimeout(t1); clearInterval(t2); el.classList.remove('down'); };
    el.addEventListener('pointerdown', (e) => {
      e.preventDefault(); el.classList.add('down'); key(k);
      t1 = setTimeout(() => { t2 = setInterval(() => key(k), 110); }, 380);
    });
    ['pointerup', 'pointerleave', 'pointercancel'].forEach((ev) => el.addEventListener(ev, stop));
  }

  // ---------- touchpad: swipe = arrow, tap = OK, long swipe keeps moving ----------
  function bindPad(pad) {
    let sx = 0, sy = 0, moved = false, steps = 0, t0 = 0;
    const STEP = 42;
    pad.addEventListener('pointerdown', (e) => { sx = e.clientX; sy = e.clientY; moved = false; steps = 0; t0 = Date.now(); pad.setPointerCapture(e.pointerId); pad.classList.add('touch'); dot(e); });
    pad.addEventListener('pointermove', (e) => {
      if (!pad.hasPointerCapture(e.pointerId)) return;
      dot(e);
      const dx = e.clientX - sx, dy = e.clientY - sy;
      if (Math.max(Math.abs(dx), Math.abs(dy)) < STEP) return;
      moved = true; steps++;
      key(Math.abs(dx) > Math.abs(dy) ? (dx > 0 ? 'KEY_RIGHT' : 'KEY_LEFT') : (dy > 0 ? 'KEY_DOWN' : 'KEY_UP'));
      sx = e.clientX; sy = e.clientY;
    });
    pad.addEventListener('pointerup', () => {
      pad.classList.remove('touch');
      if (!moved && Date.now() - t0 < 450) { key('KEY_ENTER'); pad.classList.add('tap'); setTimeout(() => pad.classList.remove('tap'), 180); }
    });
    pad.addEventListener('pointercancel', () => pad.classList.remove('touch'));
    function dot(e) { const r = pad.getBoundingClientRect(); pad.style.setProperty('--x', (e.clientX - r.left) + 'px'); pad.style.setProperty('--y', (e.clientY - r.top) + 'px'); }
  }

  // ---------- sidebar (bottom bar on iPhone) ----------
  function tabs() { return [['remote', 'Remote', 'remote'], ['apps', 'Apps', 'grid'], ['tvs', 'TVs', 'tv']]; }
  function counts() { return { tvs: R.tvs.length || null }; }
  const homeCount = () => R.connected ? ((tv() || {}).name || 'Connected') : (R.tvs.length ? 'Tap to connect' : 'Samsung TV');
  const sideFoot = () => '';
  const bindSidebar = () => {};

  let currentTab = 'remote';
  function render(tab, el, ctx) {
    C = ctx; root = el; currentTab = tab || 'remote';
    if (!R.loaded) { el.innerHTML = '<div class="rm-wrap"><div class="rm-note">Loading…</div></div>'; load().then(rerender); return; }
    if (currentTab === 'apps') return renderApps(el);
    if (currentTab === 'tvs') return renderTvs(el);
    renderRemote(el);
  }

  function status() {
    const t = tv();
    const state = R.busy === 'connect' ? 'Connecting… check the TV for “Allow”' : R.connected ? 'Connected' : t ? 'Not connected · tap to retry' : 'No TV · tap to find one';
    return `<button class="rm-tvpill ${R.connected ? 'on' : ''}" data-r="pill">
      <span class="rm-dot"></span><span class="rm-tvname"><b>${esc(t ? t.name || t.ip : 'Choose a TV')}</b><small>${esc(state)}</small></span>${ic('chevronRight')}</button>`;
  }

  function renderRemote(el) {
    const b = (k, label, cls = '', attr = '') => `<button class="rm-btn ${cls}" data-k="${k}" ${attr}>${label}</button>`;
    el.innerHTML = `<div class="rm-wrap">
      <div class="rm-top">
        ${b('KEY_MUTE', ic('volumeX'), 'round')}
        ${status()}
        <button class="rm-btn round power" data-r="power" title="Power">${ic('power')}</button>
      </div>
      ${R.error && !R.connected ? `<div class="rm-err">${esc(R.error)}</div>` : ''}

      ${R.panel === 'num' ? `<div class="rm-num">${[1, 2, 3, 4, 5, 6, 7, 8, 9].map((n) => b('KEY_' + n, n)).join('')}
          ${b('KEY_PRECH', 'Prev', 'sm')}${b('KEY_0', '0')}${b('KEY_ENTER', 'OK', 'sm')}</div>`
        : R.panel === 'kbd' ? `<div class="rm-kbd"><p>Open a search box on the TV, then type here.</p>
          <div class="rm-kbd-row"><input id="rmText" placeholder="Type for the TV…" autocomplete="off" autocapitalize="off"><button class="rm-btn send" data-r="send">${ic('send')}</button></div></div>`
        : R.pad === 'arrows' ? `<div class="rm-dpad">
          ${b('KEY_UP', ic('chevronUp'), 'up', 'data-hold')}${b('KEY_LEFT', ic('chevronLeft'), 'left', 'data-hold')}
          ${b('KEY_ENTER', 'OK', 'ok')}
          ${b('KEY_RIGHT', ic('chevronRight'), 'right', 'data-hold')}${b('KEY_DOWN', ic('chevronDown'), 'down', 'data-hold')}</div>`
        : `<div class="rm-pad" id="rmPad"><span class="rm-pad-hint">Swipe to move · tap to select</span></div>`}

      <div class="rm-modes">
        <button class="${!R.panel && R.pad === 'touch' ? 'on' : ''}" data-mode="touch">Touch</button>
        <button class="${!R.panel && R.pad === 'arrows' ? 'on' : ''}" data-mode="arrows">Arrows</button>
        <button class="${R.panel === 'num' ? 'on' : ''}" data-mode="num">123</button>
        <button class="${R.panel === 'kbd' ? 'on' : ''}" data-mode="kbd">Type</button>
      </div>

      <div class="rm-row3">
        ${b('KEY_RETURN', ic('arrowLeft'), 'big')}
        ${b('KEY_HOME', ic('home'), 'big')}
        <button class="rm-btn big" data-r="play">${ic(R.playing ? 'pause' : 'play')}</button>
      </div>

      <div class="rm-rockers">
        <div class="rm-rocker">${b('KEY_VOLUP', ic('plus'), '', 'data-hold')}<span>VOL</span>${b('KEY_VOLDOWN', ic('minus'), '', 'data-hold')}</div>
        <div class="rm-mid">
          ${b('KEY_SOURCE', ic('input') || 'Source', 'sm', 'title="Source"')}
          ${b('KEY_MENU', ic('settings'), 'sm', 'title="TV settings"')}
          ${b('KEY_GUIDE', ic('list'), 'sm', 'title="Guide"')}
          ${b('KEY_INFO', ic('info'), 'sm', 'title="Info"')}
        </div>
        <div class="rm-rocker">${b('KEY_CHUP', ic('chevronUp'), '', 'data-hold')}<span>CH</span>${b('KEY_CHDOWN', ic('chevronDown'), '', 'data-hold')}</div>
      </div>

      <div class="rm-media">
        ${b('KEY_REWIND', ic('rewind'), 'sm')}${b('KEY_STOP', ic('square'), 'sm')}${b('KEY_FF', ic('fastForward'), 'sm')}
      </div>
    </div>`;
    el.querySelectorAll('[data-k]').forEach((x) => {
      if (x.hasAttribute('data-hold')) holdable(x, x.dataset.k);
      else x.onclick = () => key(x.dataset.k);
    });
    const pad = el.querySelector('#rmPad'); if (pad) bindPad(pad);
    el.querySelectorAll('[data-mode]').forEach((x) => x.onclick = () => {
      const m = x.dataset.mode;
      if (m === 'num' || m === 'kbd') R.panel = R.panel === m ? '' : m;
      else { R.panel = ''; R.pad = m; localStorage.setItem('db.remote.pad', m); }
      rerender();
      if (R.panel === 'kbd') setTimeout(() => { const i = el.querySelector('#rmText'); if (i) i.focus(); }, 50);
    });
    el.querySelector('[data-r="pill"]').onclick = () => { if (R.ip && !R.connected) connect(R.ip); else { C.goTab('tvs'); } };
    el.querySelector('[data-r="power"]').onclick = power;
    el.querySelector('[data-r="play"]').onclick = () => { key(R.playing ? 'KEY_PAUSE' : 'KEY_PLAY'); R.playing = !R.playing; rerender(); };
    const send = el.querySelector('[data-r="send"]');
    if (send) {
      const inp = el.querySelector('#rmText');
      const go = async () => { const t = inp.value; if (!t || !R.ip) return; try { await api().text(R.ip, t); inp.value = ''; C.toast('remote', 'Sent to TV', t); } catch (e) { C.toast('remote', 'Could not type', String(e)); } };
      send.onclick = go; inp.onkeydown = (e) => { if (e.key === 'Enter') go(); };
    }
  }

  // Power: if the socket is up the TV is on → KEY_POWER turns it off. Otherwise wake it.
  async function power() {
    if (!R.ip) return C.goTab('tvs');
    if (R.connected) return key('KEY_POWER');
    try { await api().wake(R.ip); C.toast('remote', 'Waking the TV…', 'Needs “Power On with Mobile” on the TV.'); setTimeout(() => connect(R.ip, true), 6000); }
    catch (e) { C.toast('remote', 'Could not wake the TV', String(e)); }
  }

  // ---------- Apps ----------
  function renderApps(el) {
    const tile = (a, own) => `<button class="rm-app" data-app="${esc(a.id)}" ${own ? `data-own="${esc(a.id)}"` : ''}>
      <span class="rm-app-ic" style="--c:${a.c || 'var(--rm)'}">${esc(a.name.slice(0, 1))}</span><b>${esc(a.name)}</b></button>`;
    el.innerHTML = `<div class="rm-wrap">
      <div class="page-head"><div><div class="eyebrow">Remote</div><h1>Apps</h1><div class="sub">${esc((tv() || {}).name || 'No TV selected')}</div></div></div>
      <div class="rm-apps">${PRESETS.map((a) => tile(a)).join('')}</div>
      <h4 class="rm-h">My TV apps</h4>
      ${R.apps.length ? `<div class="rm-apps">${R.apps.map((a) => tile(a, true)).join('')}</div><p class="rm-note">Long-press one of yours to remove it.</p>` : '<p class="rm-note">Add DB Music, DotKick or any other app on your TV.</p>'}
      <div class="rm-form">
        <input id="rmAppName" placeholder="Name (e.g. DB Music)">
        <input id="rmAppId" placeholder="App id (e.g. AbCd12345.DBMusic)" autocapitalize="off" autocorrect="off">
        <button class="btn primary" data-r="addapp">${ic('plus')}Add app</button>
        <p class="rm-note">The id is in the app's <code>config.xml</code>: <code>&lt;tizen:application id="…"&gt;</code>.</p>
      </div>
    </div>`;
    el.querySelectorAll('[data-app]').forEach((x) => x.onclick = async () => {
      if (!R.ip) return C.goTab('tvs');
      try { await api().launch(R.ip, x.dataset.app); C.toast('remote', 'Opening on TV', x.textContent.trim().slice(1)); }
      catch (e) { C.toast('remote', 'Could not open the app', String(e)); }
    });
    el.querySelectorAll('[data-own]').forEach((x) => x.addEventListener('contextmenu', async (e) => {
      e.preventDefault();
      R.apps = R.apps.filter((a) => a.id !== x.dataset.own);
      await api().saveApps(R.apps); rerender();
    }));
    el.querySelector('[data-r="addapp"]').onclick = async () => {
      const name = el.querySelector('#rmAppName').value.trim(), id = el.querySelector('#rmAppId').value.trim();
      if (!name || !id) return C.toast('remote', 'Name and id needed', '');
      const cols = ['#ff5b37', '#8b4af0', '#19c0e6', '#2f93d6', '#e2449a'];
      R.apps.push({ name, id, c: cols[R.apps.length % cols.length] });
      await api().saveApps(R.apps); rerender();
    };
  }

  // ---------- TVs ----------
  function renderTvs(el) {
    const list = R.found && R.found.length ? R.found : R.tvs;
    el.innerHTML = `<div class="rm-wrap">
      <div class="page-head"><div><div class="eyebrow">Remote</div><h1>TVs</h1><div class="sub">Samsung TVs on your Wi-Fi</div></div>
        <button class="btn primary" data-r="scan" ${R.scanning ? 'disabled' : ''}>${ic('search')}${R.scanning ? 'Searching…' : 'Find TVs'}</button></div>
      ${R.scanning ? '<div class="rm-scan"><span></span>Searching your network…</div>' : ''}
      ${R.found && !R.found.length && !R.scanning ? '<p class="rm-err">No TV found. Is it on and on the same Wi-Fi? You can also type its IP below.</p>' : ''}
      <div class="rm-tvs">${list.map((t) => `<div class="rm-tv ${t.ip === R.connected ? 'on' : ''}">
          <span class="rm-tv-ic">${ic('tv')}</span>
          <div><b>${esc(t.name || 'Samsung TV')}</b><small>${esc([t.model, t.ip].filter(Boolean).join(' · '))}</small></div>
          ${t.ip === R.connected ? '<span class="rm-tag">Connected</span>' : `<button class="btn" data-conn="${esc(t.ip)}">${R.busy === 'connect' && R.ip === t.ip ? 'Connecting…' : 'Connect'}</button>`}
          <button class="icon-btn" data-forget="${esc(t.ip)}" title="Forget">${ic('trash')}</button>
        </div>`).join('')}</div>
      <div class="rm-form"><input id="rmIp" placeholder="TV IP address (e.g. 192.168.1.40)" inputmode="decimal">
        <button class="btn" data-r="ip">Connect</button></div>
      <div class="rm-help"><b>First time</b>
        <p>1. TV and iPhone on the same Wi-Fi. When iOS asks for Local Network access, allow it.</p>
        <p>2. Press Connect, then choose <b>Allow</b> on the TV screen. DotRemote is remembered after that.</p>
        <p>3. To turn the TV on from the phone: TV Settings › General › Network › Expert Settings › <b>Power On with Mobile</b>.</p>
      </div>
    </div>`;
    el.querySelector('[data-r="scan"]').onclick = async () => {
      R.scanning = true; R.found = null; rerender();
      try { R.found = await api().scan(); const s = await api().state(); R.tvs = s.tvs; }
      catch (e) { R.found = []; C.toast('remote', 'Search failed', String(e)); }
      R.scanning = false; rerender();
    };
    el.querySelectorAll('[data-conn]').forEach((x) => x.onclick = () => connect(x.dataset.conn));
    el.querySelectorAll('[data-forget]').forEach((x) => x.onclick = async () => {
      await api().forget(x.dataset.forget);
      R.tvs = R.tvs.filter((t) => t.ip !== x.dataset.forget);
      if (R.found) R.found = R.found.filter((t) => t.ip !== x.dataset.forget);
      if (R.ip === x.dataset.forget) { R.ip = null; R.connected = null; }
      rerender();
    });
    el.querySelector('[data-r="ip"]').onclick = () => { const ip = el.querySelector('#rmIp').value.trim(); if (ip) connect(ip); };
  }

  return { tabs, counts, homeCount, sideFoot, bindSidebar, render };
})();
