// iPhone: the top bar's icons slide away while you scroll a page down and come back as
// soon as you scroll up (or reach the top). Only the page itself counts, not the tab bar.
(() => {
  if (document.documentElement.dataset.platform !== 'ios') return;
  const root = document.documentElement, bar = document.querySelector('.topbar');
  if (!bar) return;
  const last = new WeakMap();
  let hidden = false, quietUntil = 0;
  const set = (h) => {
    if (h === hidden) return;
    hidden = h; root.classList.toggle('bar-hidden', h);
    quietUntil = performance.now() + 340;   // the page grows or shrinks with the bar; don't read that as a scroll
  };
  document.addEventListener('scroll', (e) => {
    const el = e.target;
    if (!(el instanceof Element) || !el.closest('#main')) return;
    const y = el.scrollTop, prev = last.has(el) ? last.get(el) : y;
    last.set(el, y);
    if (el.scrollHeight - el.clientHeight < 140 || y < 30) return set(false);
    if (root.classList.contains('ph-search') || bar.contains(document.activeElement)) return set(false);
    if (performance.now() < quietUntil) return;
    if (y - prev > 6) set(true);
    else if (y - prev < -6) set(false);
  }, { capture: true, passive: true });
  // A new app or tab starts with the bar showing.
  new MutationObserver(() => set(false)).observe(document.body, { attributes: true, attributeFilter: ['data-cat'] });
  bar.addEventListener('focusin', () => set(false));
})();
