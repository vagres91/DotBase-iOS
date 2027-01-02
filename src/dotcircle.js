// ================= Dot circle =================
// The Dot button opens a circle from the bottom, drawn like DotPod's screen: the ring and the
// dot, rings closing in while it listens, an arc going round while DotPod thinks, and the ring
// turning to liquid while Dot answers in its own voice (the WAV DotPod sends back), moved by
// that voice. Works at home and, over Tailscale, away from home.
const DotCircle = (() => {
  const R = 55.9, PTS = 10;
  let el = null, onTap = null, onClose = null, state = 'closed', audio = null, actx = null, hideTimer = null;
  const pts = [];
  for (let i = 0; i < PTS; i++) pts.push({ o: 0, v: 0, p1: Math.random() * 6.28, p2: Math.random() * 6.28, f1: 0.0011 + Math.random() * 0.0007, f2: 0.0019 + Math.random() * 0.0009 });
  let speakLevel = 0, drive = 0, ringOn = false, meter = null;
  const $ = (s) => el.querySelector(s);

  function build() {
    el = document.createElement('div');
    el.className = 'dotc';
    el.innerHTML = `<div class="dotc-dome"></div><div class="dotc-sheet" role="dialog" aria-label="Dot">
      <button class="dotc-face" title="Talk to Dot again">
        <svg viewBox="0 0 128 128" aria-hidden="true">
          <circle class="rp1" cx="64" cy="64" r="40"/><circle class="rp2" cx="64" cy="64" r="40"/>
          <g class="ringg"><circle class="ring" cx="64" cy="64" r="55.9"/></g>
          <circle class="arc" cx="64" cy="64" r="55.9" stroke-dasharray="70 281.2"/>
          <g class="dotg"><circle class="dot" cx="64" cy="64" r="15.55"/></g>
          <path class="blob" d=""/>
        </svg>
      </button>
      <div class="dotc-label"></div>
      <div class="dotc-heard"></div>
      <div class="dotc-reply"></div>
      <div class="dotc-via"></div>
    </div>`;
    document.body.appendChild(el);
    $('.dotc-face').onclick = () => onTap && onTap();
    el.addEventListener('mousedown', (e) => { if (e.target === el) close(); });
    document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && state !== 'closed') { e.stopPropagation(); close(); } }, true);
    $('.blob').setAttribute('d', ringPath());
  }

  function show(name, label) {
    if (!el) build();
    clearTimeout(hideTimer);
    state = name;
    el.dataset.state = name;
    el.classList.add('open');
    $('.dotc-label').textContent = (label || '').toUpperCase();
    if (name === 'answer') wakeRing();
  }

  /** Opens the circle, listening. `tap`: the circle was clicked; `closed`: it was closed. */
  function open(opts = {}) {
    onTap = opts.tap || null; onClose = opts.closed || null;
    stopAudio();
    // Made during the click, so the answer may play later (iPhone needs this).
    try { actx = actx || new (window.AudioContext || window.webkitAudioContext)(); actx.resume(); } catch {}
    show('listen', opts.label || 'listening');
    $('.dotc-heard').textContent = ''; $('.dotc-reply').textContent = '';
    $('.dotc-via').textContent = opts.via || '';
  }
  const think = (heard) => { show('think', 'thinking'); $('.dotc-reply').textContent = ''; if (heard != null) $('.dotc-heard').textContent = heard; };
  function error(text) {
    stopAudio();
    show('error', 'dot');
    $('.dotc-reply').textContent = text;
    hideTimer = setTimeout(close, 6000);
  }
  /** Microphone loudness while listening (0..1): the dot swells with the voice. */
  function micLevel(v) { if (el && state === 'listen') el.style.setProperty('--mic', String(1 + Math.min(0.45, v * 6))); }

  /** Dot's answer: the text, and its voice (WAV, base64) if DotPod sent one. */
  async function answer(reply, heard, wavB64) {
    stopAudio();
    show('answer', 'dot');
    if (heard) $('.dotc-heard').textContent = heard;
    $('.dotc-reply').textContent = reply || '';
    let played = false;
    if (wavB64) { try { played = await play(wavB64); } catch { played = false; } }
    if (!played) {                                   // no voice: move the ring for about as long as it takes to read
      const until = performance.now() + Math.min(6000, 900 + (reply || '').length * 55);
      meter = () => { if (performance.now() > until) return -1; return 0.45 + Math.random() * 0.5; };
      wakeRing();
      await new Promise(r => setTimeout(r, until - performance.now()));
    }
    meter = null;
    if (state === 'answer') hideTimer = setTimeout(close, 3500);
  }

  function play(b64) {
    return new Promise(async (resolve) => {
      try {
        actx = actx || new (window.AudioContext || window.webkitAudioContext)();
        try { await actx.resume(); } catch {}
        const bin = atob(b64), buf = new Uint8Array(bin.length);
        for (let i = 0; i < bin.length; i++) buf[i] = bin.charCodeAt(i);
        const data = await actx.decodeAudioData(buf.buffer);
        const src = actx.createBufferSource(); src.buffer = data;
        const an = actx.createAnalyser(); an.fftSize = 1024;
        src.connect(an); an.connect(actx.destination);
        const frame = new Float32Array(an.fftSize);
        meter = () => { an.getFloatTimeDomainData(frame); let s = 0; for (const x of frame) s += x * x; return Math.min(1, Math.sqrt(s / frame.length) * 5); };
        audio = src;
        src.onended = () => { if (audio === src) audio = null; meter = null; resolve(true); };
        src.start();
        wakeRing();
      } catch (e) {
        // No Web Audio here: a plain <audio>, with the ring moved by a stand-in level.
        try {
          const a = new Audio('data:audio/wav;base64,' + b64);
          audio = { stop: () => a.pause() };
          meter = () => a.paused || a.ended ? -1 : 0.4 + Math.random() * 0.5;
          a.onended = a.onerror = () => { meter = null; resolve(true); };
          await a.play();
          wakeRing();
        } catch { resolve(false); }
      }
    });
  }
  function stopAudio() { try { audio && audio.stop(); } catch {} audio = null; meter = null; }

  function close() {
    if (!el || state === 'closed') return;
    stopAudio();
    clearTimeout(hideTimer);
    state = 'closed';
    el.classList.remove('open');
    el.dataset.state = 'closed';
    const f = onClose; onClose = null; onTap = null;
    if (f) f();
  }

  // The liquid ring, as on DotPod: ten points on springs, pushed by the voice, joined by one curve.
  function ringPath() {
    const xy = pts.map((p, i) => { const a = (i / PTS) * Math.PI * 2 - Math.PI / 2, r = R + p.o; return [64 + r * Math.cos(a), 64 + r * Math.sin(a)]; });
    let d = 'M' + xy[0][0].toFixed(2) + ' ' + xy[0][1].toFixed(2);
    const k = 0.55 / 3 * 2;
    for (let i = 0; i < PTS; i++) {
      const p0 = xy[(i - 1 + PTS) % PTS], p1 = xy[i], p2 = xy[(i + 1) % PTS], p3 = xy[(i + 2) % PTS];
      const c1 = [p1[0] + (p2[0] - p0[0]) * k / 2, p1[1] + (p2[1] - p0[1]) * k / 2];
      const c2 = [p2[0] - (p3[0] - p1[0]) * k / 2, p2[1] - (p3[1] - p1[1]) * k / 2];
      d += 'C' + c1[0].toFixed(2) + ' ' + c1[1].toFixed(2) + ' ' + c2[0].toFixed(2) + ' ' + c2[1].toFixed(2) + ' ' + p2[0].toFixed(2) + ' ' + p2[1].toFixed(2);
    }
    return d + 'Z';
  }
  function ringFrame(t) {
    const on = state === 'answer';
    if (meter) { const v = meter(); if (v >= 0) speakLevel = Math.max(speakLevel, v); }
    speakLevel *= 0.95;
    drive += ((on ? speakLevel : 0) - drive) * 0.08;
    let moving = false;
    for (const p of pts) {
      const want = drive * 9.5 * (0.62 * Math.sin(t * p.f1 + p.p1) + 0.38 * Math.sin(t * p.f2 + p.p2));
      p.v += (want - p.o) * 0.05; p.v *= 0.88; p.o += p.v;
      if (Math.abs(p.o) > 0.02 || Math.abs(p.v) > 0.02) moving = true;
    }
    for (let i = 0; i < PTS; i++) { const a = pts[(i - 1 + PTS) % PTS].o, b = pts[(i + 1) % PTS].o; pts[i].o = pts[i].o * 0.8 + (a + b) * 0.1; }
    $('.blob').setAttribute('d', ringPath());
    if (on || moving || drive > 0.003) requestAnimationFrame(ringFrame); else ringOn = false;
  }
  function wakeRing() { if (!ringOn) { ringOn = true; requestAnimationFrame(ringFrame); } }

  return { open, think, answer, error, micLevel, close, isOpen: () => state !== 'closed', state: () => state };
})();
