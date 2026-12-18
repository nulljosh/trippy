"""Draws the Trippy icon: python3 tools/icon.py. Tie-dye rings behind a # with colour trails."""
import colorsys, math
hues = [262, 292, 322, 200, 176, 140, 62]
def colour(k):
    r, g, b = colorsys.hls_to_rgb(hues[k % len(hues)] / 360, (46 + 6 * (k % 3)) / 100, .88)
    return "#%02x%02x%02x" % (round(r * 255), round(g * 255), round(b * 255))
def ring(r, k, amp=20, lobes=6):
    pts = []
    for i in range(181):
        t = i / 180 * 2 * math.pi
        rr = r + amp * math.sin(lobes * t + k * 0.9) + amp * 0.4 * math.sin(3 * t - k * 0.5)
        pts.append(f"{512 + rr * math.cos(t + k * 0.12):.1f} {512 + rr * math.sin(t + k * 0.12):.1f}")
    return "M" + "L".join(pts) + "Z"
rings = "".join(f'<path d="{ring(r, k)}" fill="{colour(k)}"/>'
                for k, r in enumerate(range(790, 120, -58)))
BARS = ["M440 236L352 788", "M672 236L584 788", "M236 412H788", "M236 612H788"]
def bars(colour, dx=0, dy=0, w=92):
    return f'<g transform="translate({dx} {dy})" fill="none" stroke="{colour}" stroke-width="{w}" stroke-linecap="round">' + "".join(f'<path d="{d}"/>' for d in BARS) + "</g>"
def hashmark(scale=1.0, trails=True, w=92):
    g = bars("#12052e", 0, 0, w + 44)
    if trails: g += bars("#19e6ff", -22, -14, w) + bars("#ff3fd0", 22, 14, w)
    g += bars("#ffffff", 0, 0, w)
    return f'<g transform="translate(512 512) scale({scale}) translate(-512 -512)">{g}</g>'
def svg(size, round_, body):
    clip = '<clipPath id="c"><rect width="1024" height="1024" rx="230"/></clipPath>' if round_ else '<clipPath id="c"><rect width="1024" height="1024"/></clipPath>'
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 1024 1024"><defs>{clip}</defs>'
            f'<g clip-path="url(#c)"><rect width="1024" height="1024" fill="#1b0a45"/>{body}</g></svg>\n')
full = rings + hashmark()
small = "".join(f'<path d="{ring(r, k, 30, 5)}" fill="{colour(k)}"/>' for k, r in enumerate(range(790, 30, -130))) + hashmark(1.12, False, 104)
for path, text in {"brand/icon-tile.svg": svg(1024, False, full), "icon.svg": svg(200, True, full), "web/icon.svg": svg(200, True, full), "web/favicon.svg": svg(64, True, small)}.items():
    open(path, "w").write(text)
