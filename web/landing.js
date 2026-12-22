// Landing behaviour: fade-up on scroll, and the drifting wall of diff cards behind the issue. Nothing here is needed to read the page.
(function () {
  document.documentElement.classList.add('js');
  var still = window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches;
  function ready(fn) { if (document.readyState !== 'loading') fn(); else document.addEventListener('DOMContentLoaded', fn); }
  ready(function () {
    // the wall: columns of the small diffs tripwire actually files
    var diffs = [['customer_id', 'customer'], ['legacy_id', 'external_id'], ['DELETE /v1/charges', 3], ['webhook_secret?', 'webhook_secret'],
      ['GET /v2/messages', 1], ['amount_cents', 'amount'], ['Bearer {token}', 'ApiKey {token}'], ['POST /v1/refunds', 2],
      ['currency?', 'currency'], ['rate_limit_remaining', 'x-ratelimit-remaining'], ['GET /users/{id}', 4], ['card.brand', 'card.network']];
    function tile(d) {
      return typeof d[1] === 'number'
        ? '<div class="wtile">' + d[0] + '<br>&minus; gone, ' + d[1] + ' file' + (d[1] === 1 ? '' : 's') + '</div>'
        : '<div class="wtile">&minus; ' + d[0] + '<br>+ ' + d[1] + '</div>';
    }
    document.querySelectorAll('.wall').forEach(function (host) {
      var cols = Math.max(3, Math.min(8, Math.round(host.offsetWidth / 170)));
      for (var c = 0; c < cols; c++) {
        var items = '';
        for (var i = 0; i < 7; i++) items += tile(diffs[(c * 5 + i) % diffs.length]);
        var col = document.createElement('div');
        col.className = 'wall-col' + (c % 2 ? ' down' : '');
        col.style.setProperty('--dur', (60 + c * 9) + 's');
        col.innerHTML = items + items; // doubled so the loop is seamless
        host.appendChild(col);
      }
    });

    var items = Array.prototype.slice.call(document.querySelectorAll('.reveal'));
    if (still || !('IntersectionObserver' in window)) { items.forEach(function (e) { e.classList.add('in'); }); return; }
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (e) { if (e.isIntersecting) { e.target.classList.add('in'); io.unobserve(e.target); } });
    }, { rootMargin: '0px 0px -8% 0px' });
    items.forEach(function (e) { io.observe(e); });
  });
})();

// The footer: the icon drawn in dots. Its ripples run outward, and the dots lean away from the pointer. One still picture when motion is reduced.
(function () {
  var box = document.querySelector('.foot-dots'), cv = box && box.querySelector('canvas'), cx = cv && cv.getContext('2d');
  if (!cx) return;
  var still = matchMedia('(prefers-reduced-motion: reduce)').matches, GAP = 9, W = 0, H = 0, dots = [], mouse = null, on = false, last = 0;
  function mix(a, b, t) { return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t]; }
  function clamp(v) { return v < 0 ? 0 : v > 1 ? 1 : v; }
  // how far a point is from the stroke between two others
  function seg(x, y, a, b, c, d) { var t = clamp(((x - a) * (c - a) + (y - b) * (d - b)) / ((c - a) * (c - a) + (d - b) * (d - b))); return Math.hypot(x - a - t * (c - a), y - b - t * (d - b)); }
  // how far a point is from the icon's four strokes, measured off the icon itself
  function hash(x, y) { return Math.min(seg(x, y, -.427, -.16, .427, -.16), seg(x, y, -.427, .16, .427, .16), seg(x, y, -.12, -.433, -.247, .433), seg(x, y, .247, -.433, .12, .433)); }
  function size() {
    var r = Math.min(2, devicePixelRatio || 1); W = box.clientWidth; H = box.clientHeight;
    cv.width = W * r; cv.height = H * r; cx.setTransform(r, 0, 0, r, 0, 0); dots = [];
    var high = H * .8, cxm = W / 2, cym = H * .5;
    for (var y = GAP / 2; y < H; y += GAP) for (var x = GAP / 2; x < W; x += GAP) {
      var u = (x - cxm) / high, v = (y - cym) / high, a = Math.atan2(v, u);
      var c = mix(mix([39, 183, 245], [11, 111, 224], clamp(y / H)), [37, 200, 150], clamp(1 - Math.hypot(x / W, (y - H) / H) * 1.5));
      c = mix(c, [255, 107, 139], clamp(1 - Math.hypot((x - W) / W, y / H) * 1.4));
      dots.push({ x: x, y: y, d: Math.hypot(u, v) * (1 + .09 * Math.sin(a * 3 + 1) + .06 * Math.sin(a * 5)), m: hash(u, v),
        fade: clamp(x / (W * .14)) * clamp((W - x) / (W * .14)) * clamp(y / (H * .16)) * clamp((H - y) / (H * .12)), c: 'rgb(' + c.map(Math.round).join() + ')' });
    }
  }
  function draw(t) {
    cx.clearRect(0, 0, W, H);
    for (var i = 0; i < dots.length; i++) {
      var p = dots[i], x = p.x, y = p.y, r;
      if (p.m < .067) r = GAP * .46;
      else { var w = .5 + .5 * Math.cos((p.d * 2.4 - t * .22) * 6.283); r = GAP * .36 * (.16 + .84 * w * w) * p.fade * clamp(1.25 - p.d * .26) * clamp((p.m - .09) * 9); }
      if (mouse) { var dx = x - mouse.x, dy = y - mouse.y, k = Math.exp(-(dx * dx + dy * dy) / 5200), l = Math.hypot(dx, dy) + .01; x += dx / l * k * 9; y += dy / l * k * 9; }
      if (r < .35) continue;
      cx.fillStyle = p.c; cx.beginPath(); cx.arc(x, y, r, 0, 6.283); cx.fill();
    }
  }
  function tick(now) { if (!on) return; if (now - last > 32) { last = now; draw(now / 1000); } requestAnimationFrame(tick); }
  size(); draw(0);
  addEventListener('resize', function () { if (box.clientWidth !== W || box.clientHeight !== H) { size(); draw(last / 1000); } });
  if (still) return;
  box.addEventListener('pointermove', function (e) { var b = box.getBoundingClientRect(); mouse = { x: e.clientX - b.left, y: e.clientY - b.top }; });
  box.addEventListener('pointerleave', function () { mouse = null; });
  // draws only while it is on screen
  if ('IntersectionObserver' in window) new IntersectionObserver(function (e) { var was = on; on = e[0].isIntersecting; if (on && !was) requestAnimationFrame(tick); }).observe(box);
})();
