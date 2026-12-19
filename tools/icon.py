"""Draws the Trippy icon: uv run --with playwright --with pillow python tools/icon.py
A white # on one soft blend, with a faint ripple behind it. Writes the SVGs, then the PNGs through Chrome."""
import math

BARS = "M440 252L364 772M660 252L584 772M256 416H768M256 608H768"
BLOBS = [(960, 80, 720, "#ff6b8b"), (60, 980, 760, "#25dba0")]   # pink at the top right, green at the bottom left, melted into blue


def ring(r, k, amp=26, lobes=6):
    pts = []
    for i in range(121):
        t = i / 120 * 2 * math.pi
        rr = r + amp * math.sin(lobes * t + k * .9) + amp * .4 * math.sin(3 * t - k * .5)
        pts.append(f"{512 + rr * math.cos(t + k * .12):.0f} {512 + rr * math.sin(t + k * .12):.0f}")
    return "M" + "L".join(pts) + "Z"


def svg(size, rounded=True, small=False):
    defs = '<linearGradient id="b" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#27b7f5"/><stop offset="1" stop-color="#0b6fe0"/></linearGradient>'
    defs += f'<clipPath id="c"><rect width="1024" height="1024" rx="{230 if rounded else 0}"/></clipPath>'
    for n, (x, y, r, c) in enumerate(BLOBS):
        defs += (f'<radialGradient id="g{n}" gradientUnits="userSpaceOnUse" cx="{x}" cy="{y}" r="{r}"><stop offset="0" stop-color="{c}" stop-opacity=".95"/>'
                 f'<stop offset="1" stop-color="{c}" stop-opacity="0"/></radialGradient>')
    if not small:
        defs += '<filter id="s" x="-20%" y="-20%" width="140%" height="150%"><feDropShadow dx="0" dy="14" stdDeviation="18" flood-color="#06264d" flood-opacity=".32"/></filter>'
    fill = '<rect width="1024" height="1024" fill="url(#%s)"/>'
    body = fill % "b" + "".join(fill % f"g{n}" for n in range(len(BLOBS)))
    if not small:
        body += "".join(f'<path d="{ring(r, k)}" fill="#fff" fill-opacity=".06"/>' for k, r in enumerate(range(700, 200, -115)))
    mark = f'<path d="{BARS}" fill="none" stroke="#fff" stroke-width="{104 if small else 80}" stroke-linecap="round"/>'
    body += f'<g transform="translate(512 512) scale(1.2) translate(-512 -512)">{mark}</g>' if small else f'<g filter="url(#s)">{mark}</g>'
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 1024 1024"><defs>{defs}</defs><g clip-path="url(#c)">{body}</g></svg>\n'


for path, text in {"brand/icon-tile.svg": svg(1024, False), "brand/icon.svg": svg(200), "web/icon.svg": svg(200), "web/favicon.svg": svg(64, True, True)}.items():
    open(path, "w").write(text)

from PIL import Image
from playwright.sync_api import sync_playwright
with sync_playwright() as p:
    b = p.chromium.launch(channel="chrome")
    for size, small, paths in [(1024, False, ["brand/icon-1024.png", "app/Phone/Assets.xcassets/AppIcon.appiconset/icon.png"]), (180, False, ["web/apple-touch-icon.png"]), (32, True, ["web/favicon-32.png"])]:
        g = b.new_page(viewport={"width": size, "height": size})
        g.set_content(f"<style>body{{margin:0}}svg{{display:block}}</style>{svg(size, False, small)}")
        for path in paths:
            g.screenshot(path=path)
            Image.open(path).convert("RGB").save(path)   # Apple refuses an app icon with alpha
    b.close()
