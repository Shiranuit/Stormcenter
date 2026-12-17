"""Draws the Stormcenter logo (a tornado lifting sticky notes) and writes
every app icon from it:

  docs/logo/stormcenter.svg                          the logo, as SVG
  assets/icon.png                                    Linux menu and window icon (512)
  windows/runner/resources/app_icon.ico              Windows (16 to 256)
  macos/Runner/Assets.xcassets/AppIcon.appiconset/   macOS (16 to 1024, with Apple's margin)
  web/favicon.png, web/icons/                        web

Needs Pillow (pip install pillow) and Microsoft Edge, which renders the SVG
at each size: run it on Windows, from the repository root.

    python tool/make_icons.py
"""
import io
import math
import os
import struct
import subprocess
import sys
import tempfile

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EDGE = r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'

DEFS = '''<defs>
<linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
  <stop offset="0" stop-color="#5D69DE"/><stop offset="1" stop-color="#323B98"/>
</linearGradient>
<linearGradient id="funnel" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#C9CCFF"/>
</linearGradient>
<clipPath id="tile"><rect x="8" y="8" width="240" height="240" rx="56"/></clipPath>
</defs>'''


def f(v):
    return f'{v:.1f}'


def note(x, y, size, angle, fill):
    """A sticky note, tilted, with three lines of text on it."""
    s = size
    out = [f'<g transform="translate({f(x)} {f(y)}) rotate({angle})">',
           f'<rect x="{f(-s / 2)}" y="{f(-s / 2)}" width="{f(s)}" height="{f(s)}" rx="{f(s * 0.14)}" fill="{fill}"/>']
    for k, frac in enumerate((0.62, 0.5, 0.36)):
        yy = -s / 2 + s * (0.3 + 0.2 * k)
        out.append(f'<rect x="{f(-s * 0.32)}" y="{f(yy)}" width="{f(s * frac)}" height="{f(s * 0.09)}" '
                   f'rx="{f(s * 0.045)}" fill="#3B45A8" opacity="0.55"/>')
    out.append('</g>')
    return ''.join(out)


def art():
    """The tornado and what it carries, on a 256 x 256 canvas."""
    parts = []
    n = 7
    for i in range(n):
        t = i / (n - 1)
        cy = 62 + t * 140
        rx = 84 * (1 - t) ** 1.15 + 9
        ry = rx * 0.26
        cx = 128 + 18 * math.sin(t * math.pi * 0.9) - 6 * t
        w = 15 - 7 * t
        # The back of each band, thin and faint; then its front, bold.
        parts.append(f'<path d="M{f(cx - rx)} {f(cy)} A{f(rx)} {f(ry)} 0 0 1 {f(cx + rx)} {f(cy)}" '
                     f'stroke="#C5C8FF" stroke-width="{f(w * 0.45)}" fill="none" stroke-linecap="round" opacity="0.55"/>')
        parts.append(f'<path d="M{f(cx - rx)} {f(cy)} A{f(rx)} {f(ry)} 0 0 0 {f(cx + rx)} {f(cy)}" '
                     f'stroke="url(#funnel)" stroke-width="{f(w)}" fill="none" stroke-linecap="round"/>')
    parts.append(note(206, 98, 28, 22, '#FFD27A'))
    parts.append(note(48, 140, 22, -28, '#C5C8FF'))
    parts.append(note(196, 170, 18, 40, '#FFFFFF'))
    # Dust where it touches the ground.
    parts.append('<path d="M96 222 Q128 232 162 220" stroke="#C5C8FF" stroke-width="5" fill="none" '
                 'stroke-linecap="round" opacity="0.7"/>')
    return ''.join(parts)


def svg(body):
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256">{DEFS}{body}</svg>'


TILE = '<rect x="8" y="8" width="240" height="240" rx="56" fill="url(#bg)"/>'
# The rounded tile, as most systems show an app icon.
ICON = svg(f'{TILE}<g clip-path="url(#tile)">{art()}</g>')
# macOS draws no tile of its own: the icon keeps Apple's margin around it.
MAC = svg(f'<g transform="translate(128 128) scale(0.86) translate(-128 -128)">'
          f'{TILE}<g clip-path="url(#tile)">{art()}</g></g>')
# Web "maskable": full bleed, the drawing inside the safe zone.
MASKABLE = svg(f'<rect width="256" height="256" fill="url(#bg)"/>'
               f'<g transform="translate(128 128) scale(0.8) translate(-128 -128)">{art()}</g>')


def render(variants):
    """Renders each (svg, size) with Edge on one transparent sheet; returns PIL images."""
    tmp = tempfile.mkdtemp(prefix='stormcenter-icons-')
    placed, x, y, row_h, width = [], 0, 0, 0, 2400
    for i, (source, size) in enumerate(variants):
        path = os.path.join(tmp, f'v{i}.svg')
        open(path, 'w', encoding='utf-8').write(source)
        if x + size > width:
            x, y, row_h = 0, y + row_h + 4, 0
        placed.append((f'v{i}.svg', size, x, y))
        x += size + 4
        row_h = max(row_h, size)
    height = y + row_h
    imgs = ''.join(f'<img src="{name}" width="{s}" height="{s}" style="position:absolute;left:{px}px;top:{py}px">'
                   for name, s, px, py in placed)
    html = os.path.join(tmp, 'sheet.html')
    open(html, 'w', encoding='utf-8').write(
        f'<!DOCTYPE html><html><body style="margin:0;background:transparent">{imgs}</body></html>')
    shot = os.path.join(tmp, 'sheet.png')
    subprocess.run([EDGE, '--headless=new', '--disable-gpu', '--hide-scrollbars', '--force-device-scale-factor=1',
                    '--default-background-color=00000000', f'--window-size={width},{height}',
                    f'--screenshot={shot}', 'file:///' + html.replace(os.sep, '/')],
                   check=True, capture_output=True, timeout=120)
    sheet = Image.open(shot).convert('RGBA')
    return [sheet.crop((px, py, px + s, py + s)) for _, s, px, py in placed]


def png_bytes(img):
    out = io.BytesIO()
    img.save(out, 'PNG', optimize=True)
    return out.getvalue()


def write_ico(path, images):
    """An .ico holding each image as PNG (Windows Vista and later read these)."""
    entries = [png_bytes(im) for im in images]
    header = struct.pack('<HHH', 0, 1, len(images))
    offset = 6 + 16 * len(images)
    directory = b''
    for im, data in zip(images, entries):
        w, h = im.size
        directory += struct.pack('<BBBBHHII', w % 256, h % 256, 0, 0, 1, 32, len(data), offset)
        offset += len(data)
    open(path, 'wb').write(header + directory + b''.join(entries))


def main():
    os.chdir(ROOT)
    ico_sizes = [16, 24, 32, 48, 64, 128, 256]
    mac_sizes = [16, 32, 64, 128, 256, 512, 1024]
    variants = ([(ICON, s) for s in ico_sizes] + [(ICON, 512), (ICON, 192)]
                + [(MAC, s) for s in mac_sizes] + [(MASKABLE, 192), (MASKABLE, 512)])
    images = render(variants)
    ico = images[:len(ico_sizes)]
    icon512, icon192 = images[len(ico_sizes):len(ico_sizes) + 2]
    mac = images[len(ico_sizes) + 2:len(ico_sizes) + 2 + len(mac_sizes)]
    mask192, mask512 = images[-2:]

    os.makedirs('docs/logo', exist_ok=True)
    open('docs/logo/stormcenter.svg', 'w', encoding='utf-8', newline='\n').write(ICON + '\n')
    icon512.save('assets/icon.png', optimize=True)
    write_ico('windows/runner/resources/app_icon.ico', ico)
    for s, im in zip(mac_sizes, mac):
        im.save(f'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{s}.png', optimize=True)
    ico[0].save('web/favicon.png', optimize=True)
    icon192.save('web/icons/Icon-192.png', optimize=True)
    icon512.save('web/icons/Icon-512.png', optimize=True)
    mask192.save('web/icons/Icon-maskable-192.png', optimize=True)
    mask512.save('web/icons/Icon-maskable-512.png', optimize=True)
    print('Icons written.')


if __name__ == '__main__':
    sys.exit(main())
