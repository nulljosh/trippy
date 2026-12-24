// Automatic, Light or Dark. Automatic follows the device. The other two are kept in this browser and win over it.
// It rewrites the page's own dark and light conditions, so the colours stay in one place: tokens.css.
(function () {
  var order = ['auto', 'light', 'dark'], names = { auto: 'Automatic', light: 'Light', dark: 'Dark' }, held = [], seen = [];
  var system = matchMedia('(prefers-color-scheme: dark)');
  var art = {
    auto: '<circle cx="10" cy="10" r="7"/><path d="M10 3a7 7 0 0 1 0 14z" fill="currentColor"/>',
    light: '<circle cx="10" cy="10" r="3.4"/><path d="M10 1.8v2M10 16.2v2M1.8 10h2M16.2 10h2M4.2 4.2l1.4 1.4M14.4 14.4l1.4 1.4M4.2 15.8l1.4-1.4M14.4 5.6l1.4-1.4"/>',
    dark: '<path d="M16.6 12.2A7 7 0 0 1 7.8 3.4a7 7 0 1 0 8.8 8.8z"/>'
  };
  var now = 'auto';
  try { now = localStorage.getItem('look') || 'auto'; } catch (e) {}
  if (order.indexOf(now) < 0) now = 'auto';
  function hold(thing, text, set) { if (/prefers-color-scheme/.test(text) && seen.indexOf(thing) < 0) { seen.push(thing); held.push([text, set]); } }
  function find() {
    Array.prototype.forEach.call(document.styleSheets, function (sheet) {
      var rules; try { rules = sheet.cssRules; } catch (e) { return; }
      Array.prototype.forEach.call(rules, function (r) { if (r.media) hold(r, r.media.mediaText, function (t) { r.media.mediaText = t; }); });
    });
    document.querySelectorAll('source[media], meta[media]').forEach(function (e) { hold(e, e.getAttribute('media'), function (t) { e.setAttribute('media', t); }); });
  }
  function show() {
    held.forEach(function (h) {
      h[1](now === 'auto' ? h[0] : h[0].replace(/\(prefers-color-scheme:\s*(light|dark)\)/g, function (_, k) { return k === now ? '(min-width: 0px)' : '(max-width: 0px)'; }));
    });
    document.documentElement.style.colorScheme = now === 'auto' ? 'light dark' : now;
    var b = document.querySelector('.look');
    if (b) { b.innerHTML = '<svg viewBox="0 0 20 20" aria-hidden="true">' + art[now] + '</svg>'; b.setAttribute('aria-label', 'Appearance: ' + names[now]); b.title = 'Appearance: ' + names[now]; }
  }
  window.look = {
    names: names, order: order, get: function () { return now; },
    set: function (v) { now = v; try { v === 'auto' ? localStorage.removeItem('look') : localStorage.setItem('look', v); } catch (e) {} find(); show(); dispatchEvent(new Event('look')); }
  };
  // The first press always changes something: from Automatic it goes to the look you are not seeing.
  function next() { var other = system.matches ? 'light' : 'dark', same = system.matches ? 'dark' : 'light'; return now === 'auto' ? other : now === other ? same : 'auto'; }
  find(); show();   // before the first paint
  document.addEventListener('DOMContentLoaded', function () {
    find(); show();
    var b = document.querySelector('.look'); if (b) b.addEventListener('click', function () { window.look.set(next()); });
  });
})();
