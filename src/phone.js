// ================= DotBase · iPhone =================
// Only active when theme.js has set data-platform="ios" (the iPhone app, or "?ios=1" in a browser).
// Loaded before app.js: IOS is used by app.js, nowplaying.js and iptv.js.

const IOS = document.documentElement.dataset.platform === 'ios';

(() => {
  if (!IOS) return;
  const root = document.documentElement;

  // ---------- Long press = right click ----------
  // iOS never fires "contextmenu", so the menus of Link, IPTV, Media… open with a 0.5 s press.
  let timer = null, startX = 0, startY = 0, fired = false;
  const cancel = () => { clearTimeout(timer); timer = null; };
  document.addEventListener('touchstart', (e) => {
    if (e.touches.length !== 1) return cancel();
    const t = e.touches[0], target = e.target;
    if (target.closest('input, textarea, select, video, .leaflet-container')) return;
    startX = t.clientX; startY = t.clientY; fired = false;
    cancel();
    timer = setTimeout(() => {
      timer = null;
      const ev = new MouseEvent('contextmenu', { bubbles: true, cancelable: true, clientX: startX, clientY: startY, button: 2 });
      fired = !target.dispatchEvent(ev);          // only counts when a menu handled it
      if (fired) root.classList.add('lp-fired');
    }, 500);
  }, { passive: true });
  document.addEventListener('touchmove', (e) => {
    const t = e.touches[0];
    if (timer && t && Math.hypot(t.clientX - startX, t.clientY - startY) > 10) cancel();
  }, { passive: true });
  document.addEventListener('touchend', () => { cancel(); setTimeout(() => root.classList.remove('lp-fired'), 400); }, { passive: true });
  document.addEventListener('touchcancel', cancel, { passive: true });
  // The tap that ends a long press must not also open the card.
  document.addEventListener('click', (e) => {
    if (fired) { fired = false; e.preventDefault(); e.stopPropagation(); }
  }, true);

  // ---------- Search: a magnifier in the top bar opens a full-width row ----------
  document.addEventListener('DOMContentLoaded', () => {
    const bar = document.querySelector('.topbar'), actions = document.querySelector('.top-actions');
    if (!bar || !actions) return;
    const btn = document.createElement('button');
    btn.className = 'icon-btn ph-search-btn'; btn.title = 'Search';
    btn.onclick = () => {
      const open = !root.classList.contains('ph-search');
      root.classList.toggle('ph-search', open);
      const inp = document.getElementById('search');
      if (open) inp.focus(); else if (!inp.value) inp.blur();
    };
    actions.prepend(btn);
    const add = document.createElement('button');
    add.className = 'icon-btn ph-add-btn'; add.title = 'Add from Photos';
    add.onclick = phonePickMedia;
    actions.prepend(add);
    // Icons exist once icons.js has run (it is loaded before this file).
    if (typeof icon === 'function') { btn.innerHTML = icon('search'); add.innerHTML = icon('plus'); }
  });

  // ---------- Fake safe areas for the "?ios=1" browser preview (iPhone 14 Pro) ----------
  if (root.dataset.fakeIos) {
    const landscape = () => innerWidth > innerHeight;
    const paint = () => {
      root.style.setProperty('--sat', landscape() ? '0px' : '59px');
      root.style.setProperty('--sab', landscape() ? '21px' : '34px');
      root.style.setProperty('--sal', landscape() ? '59px' : '0px');
      root.style.setProperty('--sar', landscape() ? '59px' : '0px');
    };
    paint(); addEventListener('resize', paint);
  }
})();

// Files added in the Files app appear when DotBase comes back to the front (no folder watching on iOS).
function phoneRescanOnReturn() {
  let hiddenAt = 0;
  document.addEventListener('visibilitychange', async () => {
    if (document.hidden) { hiddenAt = Date.now(); return; }
    if (Date.now() - hiddenAt < 1500) return;
    try {
      const lib = await api.scanAll();
      lib.music = [];
      S.lib = lib;
      if (!document.querySelector('.modal-bg')) render();
    } catch { }
  });
}

// "+" in Media: the iOS picker offers Photo Library, Take Photo and Files.
function phonePickMedia() {
  const inp = document.createElement('input');
  inp.type = 'file'; inp.accept = 'image/*,video/*'; inp.multiple = true;
  inp.style.display = 'none';
  document.body.appendChild(inp);
  inp.onchange = async () => {
    const files = [...inp.files];
    inp.remove();
    if (!files.length || !api.mediaImport) return;
    let done = 0;
    toast('photos', 'Adding to Media', `${files.length} file${files.length > 1 ? 's' : ''}…`);
    for (const f of files) {
      try { await api.mediaImport(f.name, new Uint8Array(await f.arrayBuffer())); done++; }
      catch (e) { toast('photos', 'Could not add ' + f.name, String(e)); }
    }
    if (done) {
      S.lib.photos = await api.scan('photos');
      if (S.view === 'photos' || S.view === 'home') render();
      toast('photos', done === 1 ? 'Added to Media' : `${done} files added to Media`, '');
    }
  };
  inp.click();
}

// Music lives in the separate DB Music app; its tile hands over to it.
function openDbMusic() {
  if (!api.openExternal) return;
  api.openExternal('dbmusic://open')
    .catch(() => toast('music', 'DB Music is not on this iPhone', 'Install the DB Music app to play your music.'));
}
