# Tripwire brand kit

The live kit, with every value read from `tokens.css`, is at [tripwire.jaybulb.com/brand](https://tripwire.jaybulb.com/brand).

## The mark

A #, the way GitHub writes an issue's number. It is also two posts with two live wires strung between them.

- `icon-tile.svg` is the source of truth, full bleed. `../icon.svg` is the same picture with round corners.
- `icon-1024.png` is the app icon, drawn from it, with no alpha.
- `mark.svg` is the same shape in one ink (`currentColor`), for any single-colour use.
- At 32 px and below use `web/favicon.svg`, the small cut: thicker strokes and no glow.
- The posts are white, the wires are green, the tile is night blue. Keep clear space as wide as a post.

## Colour

Cool greys like GitHub's, because that is where your issues live. Colour only says something.

| Role | Light | Dark |
|---|---|---|
| Button, the one thing to do | `#1f883d` | `#238636` |
| Links and selection | `#0969da` | `#4493f8` |
| Open, passed, added | `#1a7f37` | `#3fb950` |
| Merged | `#8250df` | `#ab7df8` |
| Working, needs you | `#9a6700` | `#d29922` |
| Removed or failed, nothing else | `#d1242f` | `#f85149` |
| Background | `#ffffff` | `#0d1117` |
| Surface | `#f6f8fa` | `#151b23` |
| Line | `#d1d9e0` | `#2f3742` |
| Text | `#1f2328` | `#f0f6fc` |
| Secondary text | `#59636e` | `#9198a1` |

We borrow GitHub's manners, not its brand: never its logo, its mascot or its name in ours. Never brown or beige.

## Type

The system font everywhere, and the system monospace for code and diffs. Headlines are bold and tight.

## Space and shape

- 8 point grid: 4, 8, 12, 16, 24, 32, 48, 64, 96.
- Radii: rows and fields 6, diff cards 8, icon 22.5 percent. Buttons on the web 6, capsules in the apps.
- Motion is 0.2 s ease and honours reduced motion.
