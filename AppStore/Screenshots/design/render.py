#!/usr/bin/env python3
"""ComiNavi App Store screenshot renderer.

Usage: render.py <device> [slide-number ...]
  device: promax | ipad | duo | duo-inner | duo-outer

Reads the slide layouts from slides.py (same folder), writes one HTML file per
slide to design/html/<device>/NN.html, and renders it with headless Chrome at
the exact canvas size into final2/<device>/NN.png (APPSTORE_SHOTS_OUT overrides final2).

Every layout length is in "u": 1u = canvas width / 1000 (or / the device's
"units", e.g. 1400 on the landscape Duo inner canvas). Raw crop regions are in
raw screenshot pixels.

Checks (the render stops on a failure):
- every slide size is an App Store size of its display type;
- every device screen and every zoom card is a uniform scale of its raw capture
  (aspect within 0.5 %), and every crop lies inside its raw capture;
- a zoom card that is anchored to the same capture highlights a box with the
  crop's own aspect; a card anchored to another capture is marked as a link;
- every file:// reference exists;
- every PNG is RGB without alpha.
"""
import html
import math
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import slides as S  # noqa: E402

OUT = os.environ.get("APPSTORE_SHOTS_OUT", "final2")
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

ACCENT = "#A3D21B"
ACCENT_INK = "#253200"
INK = "#161815"
MUTED = "#62685F"
SOFT = "#F3F6EF"
LINE = "#DFE4DA"

# Lucide icon bodies (24x24, stroke icons).
ICONS = {
    "map": '<path d="M14.106 5.553a2 2 0 0 0 1.788 0l3.659-1.83A1 1 0 0 1 21 4.619v12.764a1 1 0 0 1-.553.894l-4.553 2.277a2 2 0 0 1-1.788 0l-4.212-2.106a2 2 0 0 0-1.788 0l-3.659 1.83A1 1 0 0 1 3 19.381V6.618a1 1 0 0 1 .553-.894l4.553-2.277a2 2 0 0 1 1.788 0z"/><path d="M15 5.764v15"/><path d="M9 3.236v15"/>',
    "users": '<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M22 21v-2a4 4 0 0 0-3-3.87"/><path d="M16 3.13a4 4 0 0 1 0 7.75"/>',
    "search": '<circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/>',
    "zoom": '<circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/><path d="M11 8v6"/><path d="M8 11h6"/>',
    "compass": '<circle cx="12" cy="12" r="10"/><path d="m16.24 7.76-2.12 6.36-6.36 2.12 2.12-6.36z"/>',
    "pin": '<path d="M20 10c0 4.993-5.539 10.193-7.399 11.799a1 1 0 0 1-1.202 0C9.539 20.193 4 14.993 4 10a8 8 0 0 1 16 0"/><circle cx="12" cy="10" r="3"/>',
    "bag": '<path d="M6 2 3 6v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V6l-3-4Z"/><path d="M3 6h18"/><path d="M16 10a4 4 0 0 1-8 0"/>',
    "check": '<circle cx="12" cy="12" r="10"/><path d="m9 12 2 2 4-4"/>',
    "star": '<path d="M11.525 2.295a.53.53 0 0 1 .95 0l2.31 4.679a2.123 2.123 0 0 0 1.595 1.16l5.166.756a.53.53 0 0 1 .294.904l-3.736 3.638a2.123 2.123 0 0 0-.611 1.878l.882 5.14a.53.53 0 0 1-.771.56l-4.618-2.428a2.122 2.122 0 0 0-1.973 0L6.396 21.01a.53.53 0 0 1-.77-.56l.881-5.139a2.122 2.122 0 0 0-.611-1.879L2.16 9.795a.53.53 0 0 1 .294-.906l5.165-.755a2.122 2.122 0 0 0 1.597-1.16z"/>',
    "radio": '<path d="M4.9 19.1C1 15.2 1 8.8 4.9 4.9"/><path d="M7.8 16.2c-2.3-2.3-2.3-6.1 0-8.5"/><circle cx="12" cy="12" r="2"/><path d="M16.2 7.8c2.3 2.3 2.3 6.1 0 8.5"/><path d="M19.1 4.9C23 8.8 23 15.1 19.1 19"/>',
    "palette": '<circle cx="13.5" cy="6.5" r=".5" fill="currentColor"/><circle cx="17.5" cy="10.5" r=".5" fill="currentColor"/><circle cx="8.5" cy="7.5" r=".5" fill="currentColor"/><circle cx="6.5" cy="12.5" r=".5" fill="currentColor"/><path d="M12 2C6.5 2 2 6.5 2 12s4.5 10 10 10c.926 0 1.648-.746 1.648-1.688 0-.437-.18-.835-.437-1.125-.29-.289-.438-.652-.438-1.125a1.64 1.64 0 0 1 1.668-1.668h1.996c3.051 0 5.555-2.503 5.555-5.554C21.965 6.012 17.461 2 12 2z"/>',
    "lock": '<rect width="18" height="11" x="3" y="11" rx="2" ry="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/>',
    "refresh": '<path d="M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8"/><path d="M21 3v5h-5"/><path d="M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16"/><path d="M8 16H3v5"/>',
    "tablet": '<rect width="16" height="20" x="4" y="2" rx="2" ry="2"/><line x1="12" x2="12.01" y1="18" y2="18"/>',
    "list": '<path d="M13 5h8"/><path d="M13 12h8"/><path d="M13 19h8"/><path d="m3 17 2 2 4-4"/><path d="m3 7 2 2 4-4"/>',
}

BRAND_SYMBOL = (
    '<svg viewBox="222 256 604 564" xmlns="http://www.w3.org/2000/svg" style="width:100%;height:100%;display:block">'
    '<g fill="none" stroke="currentColor" stroke-width="16">'
    '<path d="M232 272H512V573.5H232"/>'
    '<path d="M564.6 456.6 816.2 553M564.6 583.6 816.2 680M564.7 715.7 816.3 812.1"/></g>'
    '<path fill="currentColor" fill-rule="evenodd" d="M231 638h15.2L289 711.7V638h13v94h-15.2L244 658.3V732h-13zM344 638h16l32.5 94h-13.7l-8.5-26H333l-8.4 26H311zm6.8 13.5-13.9 42h29zM386 638h14l25 75.8L450 638h14l-31 94h-16zM469 638h39v11h-13v72h13v11h-39v-11h13v-72h-13z"/>'
    "</svg>"
)


def icon(name, size, color, stroke=2.0):
    return (
        f'<svg viewBox="0 0 24 24" width="{size:.1f}" height="{size:.1f}" fill="none" stroke="{color}" '
        f'stroke-width="{stroke}" stroke-linecap="round" stroke-linejoin="round" style="display:block;flex:none">'
        f"{ICONS[name]}</svg>"
    )


# App Store Connect screenshot sizes this renderer may write (width, height).
APP_STORE_SIZES = {
    "promax": {(1320, 2868)},
    "ipad": {(2064, 2752)},
    "duo-inner": {(2853, 2007), (2007, 2853)},
    "duo-outer": {(1398, 2034), (2034, 1398)},
}
ASPECT_TOL = 0.005  # 0.5 %


def png_info(path):
    """(width, height, colour type) from a PNG header. Colour type 2 is RGB, 6 is RGBA."""
    with open(path, "rb") as f:
        head = f.read(26)
    if head[:8] != b"\x89PNG\r\n\x1a\n" or head[12:16] != b"IHDR":
        raise SystemExit(f"not a PNG: {path}")
    return int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big"), head[25]


_SIZES = {}


def raw_size(path):
    if path not in _SIZES:
        if not os.path.isfile(path):
            raise SystemExit(f"missing raw capture: {path}")
        _SIZES[path] = png_info(path)[:2]
    return _SIZES[path]


class LayoutError(SystemExit):
    pass


def check_aspect(what, want_w, want_h, got_w, got_h):
    """Fail when a drawn image is not a uniform scale of its source (more than 0.5 %)."""
    want = want_w / want_h
    got = got_w / got_h
    err = abs(got / want - 1)
    if err > ASPECT_TOL:
        raise LayoutError(f"{what}: aspect {got:.4f} != source {want:.4f} ({100*err:.2f} %)")
    return got, want, err


def check_crop(what, src, crop):
    W, H = raw_size(src)
    x, y, w, h = crop
    if x < 0 or y < 0 or w <= 0 or h <= 0 or x + w > W + 0.5 or y + h > H + 0.5:
        raise LayoutError(f"{what}: crop {crop} is outside the raw {W}x{H} ({os.path.basename(src)})")


class Canvas:
    def __init__(self, w, h, units=1000):
        # units: how many u the canvas width holds (1000 by default; more on a landscape canvas).
        self.W, self.H = w, h
        self.k = w / float(units)

    def u(self, v):
        return v * self.k


def esc(t):
    return html.escape(t, quote=True)


def rich(text):
    """Headline markup: [word] gets the accent underline; \\n breaks lines."""
    out = []
    for line in text.split("\n"):
        seg = esc(line)
        seg = seg.replace("[", '<span class="hl">').replace("]", "</span>")
        out.append(f'<span class="line">{seg}</span>')
    return "".join(out)


def text_width_em(line):
    w = 0.0
    for ch in line.replace("[", "").replace("]", ""):
        o = ord(ch)
        if o < 0x2E80:
            w += 0.62
        elif ch in "、。・，．！？（）「」":
            w += 1.0
        else:
            w += 1.0
    return w


def rot_point(px, py, cx, cy, deg):
    a = math.radians(deg)
    dx, dy = px - cx, py - cy
    return (cx + dx * math.cos(a) - dy * math.sin(a), cy + dx * math.sin(a) + dy * math.cos(a))


class Device:
    """A drawn device frame holding one raw screenshot."""

    def __init__(self, c, spec, frame):
        self.c = c
        self.spec = spec
        self.src = spec["src"]
        self.fullw, self.fullh = raw_size(self.src)
        # Optional crop of the raw screenshot shown in the frame: [x, y, w, h].
        self.cx0, self.cy0, self.rw, self.rh = spec.get("crop", [0, 0, self.fullw, self.fullh])
        self.kind = frame["kind"]
        self.w = c.u(spec["w"])  # outer width in px
        self.bezel = self.w * frame["bezel"]
        sw = self.w - 2 * self.bezel
        self.scale = sw / self.rw
        self.sh = self.rh * self.scale
        self.h = self.sh + 2 * self.bezel
        self.x = c.u(spec["x"])
        self.y = c.u(spec["y"])
        self.rot = spec.get("rot", 0)
        self.radius_screen = sw * frame["radius"]
        self.frame = frame
        check_crop(f"device {os.path.basename(self.src)}", self.src, [self.cx0, self.cy0, self.rw, self.rh])
        # The screen box and the background image must both be uniform scales of the raw.
        self.aspect = check_aspect(f"device screen {os.path.basename(self.src)}", self.rw, self.rh, sw, self.sh)
        check_aspect(f"device image {os.path.basename(self.src)}", self.fullw, self.fullh,
                     self.fullw * self.scale, self.fullh * self.scale)

    def raw_to_canvas(self, rx, ry):
        px = self.x + self.bezel + (rx - self.cx0) * self.scale
        py = self.y + self.bezel + (ry - self.cy0) * self.scale
        cx, cy = self.x + self.w / 2, self.y + self.h / 2
        return rot_point(px, py, cx, cy, self.rot)

    def html(self, highlights):
        f = self.frame
        r_out = self.radius_screen + self.bezel
        z = self.spec.get("z", 10)
        shadow = f"0 {self.c.u(28):.1f}px {self.c.u(70):.1f}px rgba(22,24,21,.22), 0 {self.c.u(4):.1f}px {self.c.u(10):.1f}px rgba(22,24,21,.12)"
        # Optional "fade": [start, end] as fractions of the device height; the device fades out
        # into the background between them (used where callout cards sit on a device's lower part).
        dmask = ""
        if self.spec.get("fade"):
            fa, fb = self.spec["fade"]
            dmask = f"-webkit-mask-image:linear-gradient(#000 {100*fa:.1f}%, transparent {100*fb:.1f}%);"
        parts = [
            f'<div class="device" style="left:{self.x:.1f}px;top:{self.y:.1f}px;width:{self.w:.1f}px;height:{self.h:.1f}px;{dmask}'
            f"border-radius:{r_out:.1f}px;padding:{self.bezel:.1f}px;transform:rotate({self.rot}deg);z-index:{z};box-shadow:{shadow};"
            f'box-shadow:inset 0 0 0 {max(1.5, self.bezel*0.14):.1f}px #50554d, {shadow}">'
        ]
        parts.append(
            f'<div class="screen" style="border-radius:{self.radius_screen:.1f}px;width:{self.w-2*self.bezel:.1f}px;height:{self.sh:.1f}px;">'
            f'<div style="width:100%;height:100%;background-image:url(\'file://{esc(self.src)}\');background-repeat:no-repeat;'
            f'background-size:{self.fullw*self.scale:.2f}px {self.fullh*self.scale:.2f}px;background-position:{-self.cx0*self.scale:.2f}px {-self.cy0*self.scale:.2f}px"></div>'
        )
        if f.get("island"):
            iw, ih, it = f["island"]
            sw = self.w - 2 * self.bezel
            parts.append(
                f'<div class="island" style="width:{sw*iw:.1f}px;height:{sw*ih:.1f}px;top:{sw*it:.1f}px;left:{(sw-sw*iw)/2:.1f}px;border-radius:{sw*ih/2:.1f}px"></div>'
            )
        if f.get("hinge"):
            # A faint fold line down the middle of the raw inner display (x = raw width / 2),
            # placed in crop coordinates so that it stays on the real fold when the shot is cropped.
            hx = (self.fullw / 2 - self.cx0) * self.scale
            if 0 < hx < self.rw * self.scale:
                parts.append(f'<div class="hinge" style="left:{hx:.1f}px;top:0;bottom:0;width:{max(2,self.scale*6):.1f}px"></div>')
        if self.spec.get("status") and f.get("status_patch"):
            # Paint a clean Wi-Fi + battery pair over the Duo status rail glyph. The raw rail draws
            # a battery ring with dots that reads as "searching / no connection" in store art.
            sp = f["status_patch"]
            px, py, pw, ph = sp["rect"]
            s = self.scale
            ih = sp["h"] * s
            cxp = (sp["c"][0] - self.cx0) * s
            cyp = (sp["c"][1] - self.cy0) * s
            ww, bw_, gap = ih * 1.38, ih * 2.15, ih * 0.45
            tot = ww + gap + bw_
            wifi = (
                f'<svg viewBox="0 0 138 100" width="{ww:.1f}" height="{ih:.1f}" style="display:block">'
                '<path fill="#000" d="M69 0C42 0 18 10 0 27l12 12C27 25 47 17 69 17s42 8 57 22l12-12C120 10 96 0 69 0z"/>'
                '<path fill="#000" d="M69 34c-18 0-34 7-46 18l12 12c9-8 21-13 34-13s25 5 34 13l12-12C103 41 87 34 69 34z"/>'
                '<path fill="#000" d="M69 68c-9 0-17 3-23 9l23 23 23-23c-6-6-14-9-23-9z"/></svg>'
            )
            batt = (
                f'<svg viewBox="0 0 215 100" width="{bw_:.1f}" height="{ih:.1f}" style="display:block">'
                '<rect x="4" y="4" width="186" height="92" rx="26" fill="none" stroke="#000" stroke-opacity=".38" stroke-width="8"/>'
                '<rect x="16" y="16" width="162" height="68" rx="16" fill="#000"/>'
                '<path d="M200 34c8 2 13 8 13 16s-5 14-13 16z" fill="#000" fill-opacity=".4"/></svg>'
            )
            parts.append(
                (f'<div style="position:absolute;z-index:3;left:{(px-self.cx0)*s:.1f}px;top:{(py-self.cy0)*s:.1f}px;'
                 f'width:{pw*s:.1f}px;height:{ph*s:.1f}px;background:{self.spec["status"]}"></div>')
                if self.spec["status"] != "glass" else
                # On a map the rail is a frosted capsule over the map: paint a frosted patch, so that
                # the map texture stays under it, over the lower part of the capsule.
                (f'<div style="position:absolute;z-index:3;left:{(sp["glass"][0]-self.cx0)*s:.1f}px;top:{(sp["glass"][1]-self.cy0)*s:.1f}px;'
                 f'width:{sp["glass"][2]*s:.1f}px;height:{sp["glass"][3]*s:.1f}px;border-radius:0 0 {sp["glass"][4]*s:.1f}px {sp["glass"][4]*s:.1f}px;'
                 f'backdrop-filter:blur({max(3, 30*s):.1f}px);-webkit-backdrop-filter:blur({max(3, 30*s):.1f}px);background:rgba(239,239,237,.9)"></div>')
            )
            parts.append(
                f'<div style="position:absolute;z-index:3;display:flex;align-items:center;gap:{gap:.1f}px;'
                f'left:{cxp-tot/2:.1f}px;top:{cyp-ih/2:.1f}px">{wifi}{batt}</div>'
            )
        # Optional patches from another raw, in raw coordinates of this screen:
        # {"src", "crop": [x, y, w, h], "at": [x, y], "fade": raw px faded at the bottom}.
        for ov in self.spec.get("overlays", []):
            ox, oy, ow, oh = ov["crop"]
            ax, ay = ov.get("at", (ox, oy))
            ovw, ovh = raw_size(ov["src"])
            check_crop("overlay", ov["src"], ov["crop"])
            fade = ov.get("fade", 0)
            mask = ""
            if fade:
                stop = max(0.0, 100 * (1 - fade / oh))
                mask = f"-webkit-mask-image:linear-gradient(#000 {stop:.1f}%, transparent 100%);"
            parts.append(
                f'<div style="position:absolute;z-index:2;left:{(ax-self.cx0)*self.scale:.1f}px;top:{(ay-self.cy0)*self.scale:.1f}px;'
                f"width:{ow*self.scale:.1f}px;height:{oh*self.scale:.1f}px;{mask}"
                f"background-image:url('file://{esc(ov['src'])}');background-repeat:no-repeat;"
                f'background-size:{ovw*self.scale:.2f}px {ovh*self.scale:.2f}px;background-position:{-ox*self.scale:.2f}px {-oy*self.scale:.2f}px"></div>'
            )
        # Optional blurred regions (raw coordinates): hide third-party text that must not be legible.
        for bx, by, bw_, bh in self.spec.get("blurs", []):
            parts.append(
                f'<div style="position:absolute;z-index:2;left:{(bx-self.cx0)*self.scale:.1f}px;top:{(by-self.cy0)*self.scale:.1f}px;'
                f"width:{bw_*self.scale:.1f}px;height:{bh*self.scale:.1f}px;"
                f'backdrop-filter:blur({max(4, 28*self.scale):.1f}px);-webkit-backdrop-filter:blur({max(4, 28*self.scale):.1f}px);background:rgba(255,255,255,.25)"></div>'
            )
        for hx, hy, hw, hh in highlights:
            pad = 10
            parts.append(
                f'<div class="hlbox" style="left:{(hx-self.cx0-pad)*self.scale:.1f}px;top:{(hy-self.cy0-pad)*self.scale:.1f}px;'
                f"width:{(hw+2*pad)*self.scale:.1f}px;height:{(hh+2*pad)*self.scale:.1f}px;"
                f'border-width:{self.c.u(5):.1f}px;border-radius:{self.c.u(16):.1f}px"></div>'
            )
        parts.append("</div></div>")
        return "".join(parts)


def dot_outside(box, target, off):
    """The link dot of a highlight box: on the box edge that faces the target rect
    (x, y, w, h), moved out by `off` so that the dot never covers the boxed text."""
    bx, by, bw, bh = box
    tx, ty, tw, th = target
    tcx, tcy = tx + tw / 2, ty + th / 2
    clamp = lambda v, lo, hi: max(lo + off, min(hi - off, v)) if hi - lo > 2 * off else (lo + hi) / 2
    if tx + tw < bx:
        return bx - off, clamp(tcy, by, by + bh)
    if tx > bx + bw:
        return bx + bw + off, clamp(tcy, by, by + bh)
    if ty + th < by:
        return clamp(tcx, bx, bx + bw), by - off
    return clamp(tcx, bx, bx + bw), by + bh + off


def check_dot(what, c, r, box):
    """Fail when a link dot (centre c, radius r) overlaps its highlight box."""
    bx, by, bw, bh = box
    nx = max(bx, min(c[0], bx + bw))
    ny = max(by, min(c[1], by + bh))
    if math.hypot(c[0] - nx, c[1] - ny) < r - 0.5:
        raise LayoutError(f"{what}: the link dot at {c[0]:.0f},{c[1]:.0f} covers its highlight box")


def check_end(what, e, card, tol):
    """Fail when a link line does not end on its card (unrotated bounds, tol px)."""
    x, y, w, h = card
    if not (x - tol <= e[0] <= x + w + tol and y - tol <= e[1] <= y + h + tol):
        raise LayoutError(f"{what}: the link line ends at {e[0]:.0f},{e[1]:.0f}, outside its card")


def edge_point(x, y, w, h, tx, ty):
    """Point on the border of rect (x,y,w,h) towards (tx,ty)."""
    cx, cy = x + w / 2, y + h / 2
    dx, dy = tx - cx, ty - cy
    if dx == 0 and dy == 0:
        return cx, cy
    sx = (w / 2) / abs(dx) if dx else 1e9
    sy = (h / 2) / abs(dy) if dy else 1e9
    s = min(sx, sy)
    return cx + dx * s, cy + dy * s


def render_slide(device_key, idx, slide, cfg):
    c = Canvas(cfg["W"], cfg["H"], cfg.get("units", 1000))
    u = c.u
    bg = slide.get("bg", "soft")
    bgcol = {"soft": SOFT, "white": "#FFFFFF", "green": ACCENT, "ink": INK}[bg]
    on_dark = bg == "ink"
    on_green = bg == "green"
    title_col = "#FFFFFF" if on_dark else (ACCENT_INK if on_green else INK)
    sub_col = "#C9CEC5" if on_dark else ("#3E5200" if on_green else MUTED)

    # Link lines: the accent green, or dark green on a green slide (green on green is invisible).
    link_col = ACCENT_INK if on_green else ACCENT
    body = []
    svg = []  # full-canvas overlay paths (connectors)
    under = []  # full-canvas paths under devices (route motif)

    # Background shapes.
    for sh in slide.get("shapes", []):
        t = sh["type"]
        if t == "circle":
            col = sh.get("color", "#FFFFFF")
            body.append(
                f'<div class="shape" style="left:{u(sh["x"]-sh["r"]):.1f}px;top:{u(sh["y"]-sh["r"]):.1f}px;'
                f'width:{u(2*sh["r"]):.1f}px;height:{u(2*sh["r"]):.1f}px;border-radius:50%;background:{col};opacity:{sh.get("opacity",1)}"></div>'
            )
        elif t == "rect":
            col = sh.get("color", "#FFFFFF")
            body.append(
                f'<div class="shape" style="left:{u(sh["x"]):.1f}px;top:{u(sh["y"]):.1f}px;width:{u(sh["w"]):.1f}px;height:{u(sh["h"]):.1f}px;'
                f'border-radius:{u(sh.get("r",60)):.1f}px;background:{col};opacity:{sh.get("opacity",1)};transform:rotate({sh.get("rot",0)}deg)"></div>'
            )
        elif t == "icon":
            col = sh.get("color", INK)
            body.append(
                f'<div class="shape" style="left:{u(sh["x"]):.1f}px;top:{u(sh["y"]):.1f}px;opacity:{sh.get("opacity",0.06)};transform:rotate({sh.get("rot",0)}deg)">'
                f'{icon(sh["name"], u(sh["size"]), col, sh.get("stroke",1.4))}</div>'
            )
        elif t == "route":
            pts = [(u(px), u(py)) for px, py in sh["points"]]
            d = route_path(pts, u(sh.get("radius", 80)))
            col = sh.get("color", ACCENT)
            sw = u(sh.get("width", 7))
            under.append(f'<path d="{d}" fill="none" stroke="{col}" stroke-width="{sw:.1f}" stroke-linecap="round" stroke-linejoin="round"/>')
            for si, (sx, sy) in enumerate(pts):
                if si in sh.get("stops", [0, len(pts) - 1]):
                    r = u(sh.get("stop_r", 16))
                    fill = col if si in sh.get("filled", []) else "#FFFFFF"
                    under.append(f'<circle cx="{sx:.1f}" cy="{sy:.1f}" r="{r:.1f}" fill="{fill}" stroke="{col}" stroke-width="{sw:.1f}"/>')

    # Brand lockup.
    if slide.get("brand"):
        b = slide["brand"]
        bcol = ACCENT_INK if on_green else INK
        body.append(
            f'<div class="brand" style="left:{u(b["x"]):.1f}px;top:{u(b["y"]):.1f}px;color:{bcol};gap:{u(14):.1f}px">'
            f'<div style="width:{u(b.get("size",64)):.1f}px;height:{u(b.get("size",64)*564/604):.1f}px">{BRAND_SYMBOL}</div>'
            f'<span style="font-size:{u(b.get("size",64)*0.62):.1f}px">コミナビ</span></div>'
        )

    # Text block.
    tb = slide["text"]
    tx, ty, tw = u(tb["x"]), u(tb["y"]), u(tb.get("w", 860))
    lines = tb["title"].split("\n")
    max_em = max(text_width_em(l) for l in lines)
    fs = min(u(tb.get("size", 100)), tw / max_em)
    align = tb.get("align", "left")
    eb = ""
    if tb.get("eyebrow"):
        num = tb.get("num", f"{idx:02d}")
        eb_bg = ACCENT_INK if on_green else (ACCENT if not on_dark else ACCENT)
        eb_fg = "#FFFFFF" if on_green else ACCENT_INK
        eb = (
            f'<div class="eyebrow" style="font-size:{u(30):.1f}px;padding:{u(10):.1f}px {u(26):.1f}px {u(10):.1f}px {u(12):.1f}px;'
            f'gap:{u(14):.1f}px;border-radius:{u(40):.1f}px;background:{eb_bg};color:{eb_fg};margin-bottom:{u(34):.1f}px">'
            f'<span class="ebnum" style="width:{u(46):.1f}px;height:{u(46):.1f}px;font-size:{u(22):.1f}px;'
            f'background:{"#FFFFFF" if on_green else ACCENT_INK};color:{ACCENT_INK if on_green else "#FFFFFF"}">{esc(num)}</span>'
            f'{esc(tb["eyebrow"])}</div>'
        )
    hl_col = ACCENT if not on_green else "#FFFFFF"
    body.append(
        f'<div class="textblock" style="left:{tx:.1f}px;top:{ty:.1f}px;width:{tw:.1f}px;text-align:{align};'
        f'align-items:{"center" if align=="center" else "flex-start"}">'
        f"{eb}"
        f'<h1 style="font-size:{fs:.1f}px;color:{title_col};--hl:{hl_col};--hlh:{fs*0.26:.1f}px">{rich(tb["title"])}</h1>'
        f'<p style="font-size:{u(tb.get("sub_size",38)):.1f}px;color:{sub_col};margin-top:{u(30):.1f}px">{esc(tb.get("sub","")).replace(chr(10),"<br>")}</p>'
        "</div>"
    )

    # Devices.
    devices = []
    dev_highlights = {}
    for cn in slide.get("connectors", []):
        if "rect" in cn:
            dev_highlights.setdefault(cn["device"], []).append(tuple(cn["rect"]))
    for ci, co in enumerate(slide.get("callouts", [])):
        if "anchor" in co:
            dev_highlights.setdefault(co["anchor"]["device"], []).append(tuple(co["anchor"]["rect"]))
    for di, ds in enumerate(slide.get("devices", [])):
        fr = cfg["frames"][ds.get("frame", cfg["default_frame"])]
        d = Device(c, ds, fr)
        devices.append(d)
        body.append(d.html(dev_highlights.get(di, [])))

    # Callout cards (zoomed crops).
    for co in slide.get("callouts", []):
        src = co["src"]
        rx, ry, rw, rh = co["crop"]
        cw = u(co["w"])
        scale = cw / rw
        ch = rh * scale
        rawW, rawH = raw_size(src)
        name = f"callout '{co.get('label', '')}' ({os.path.basename(src)})"
        check_crop(name, src, co["crop"])
        # The visible crop box and the scaled raw image are uniform scales of the source.
        check_aspect(name, rw, rh, cw, ch)
        check_aspect(name + " image", rawW, rawH, rawW * scale, rawH * scale)
        if "anchor" in co:
            a = co["anchor"]
            dsrc = slide["devices"][a["device"]]["src"]
            if dsrc == src and not a.get("link"):
                # A zoom of the same capture: the highlight box is the crop, at the same aspect.
                check_aspect(name + " highlight box", rw, rh, a["rect"][2], a["rect"][3])
            elif dsrc != src and not a.get("link"):
                raise LayoutError(f"{name}: anchored to another capture; mark it as a link")
        x, y = u(co["x"]), u(co["y"])
        bw = u(co.get("border", 9))
        rad = u(co.get("radius", 34))
        rot = co.get("rot", 0)
        z = co.get("z", 60)
        label = ""
        lab_pad = u(co.get("label_pad", 46)) if co.get("label") else 0
        if co.get("label"):
            label = (
                f'<div class="clabel" style="font-size:{u(30):.1f}px;padding:{u(12):.1f}px {u(24):.1f}px {u(12):.1f}px {u(16):.1f}px;'
                f'border-radius:{u(40):.1f}px;gap:{u(10):.1f}px;top:{-u(32)-lab_pad-bw:.1f}px;{co.get("label_side","left")}:{u(26):.1f}px;'
                f'border:{u(5):.1f}px solid #fff">{icon(co.get("icon","zoom"), u(32), ACCENT_INK, 2.4)}{esc(co["label"])}</div>'
            )
        body.append(
            f'<div class="callout" style="left:{x-bw:.1f}px;top:{y-bw-lab_pad:.1f}px;width:{cw+2*bw:.1f}px;height:{ch+2*bw+lab_pad:.1f}px;border:{bw:.1f}px solid #fff;border-top-width:{bw+lab_pad:.1f}px;'
            f'border-radius:{rad+bw:.1f}px;transform:rotate({rot}deg);z-index:{z};'
            f'box-shadow:0 {u(20):.1f}px {u(50):.1f}px rgba(22,24,21,.22), 0 {u(2):.1f}px {u(6):.1f}px rgba(22,24,21,.1)">'
            f'<div class="crop" style="border-radius:{rad:.1f}px;background-image:url(\'file://{esc(src)}\');'
            f'background-size:{rawW*scale:.1f}px {rawH*scale:.1f}px;background-position:{-rx*scale:.1f}px {-ry*scale:.1f}px"></div>'
            f"{label}</div>"
        )
        if "anchor" in co:
            a = co["anchor"]
            d = devices[a["device"]]
            hx, hy, hw, hh = a["rect"]
            # Anchor point: on the highlight box edge towards the card.
            ccx, ccy = x + cw / 2, y + ch / 2
            corners = [d.raw_to_canvas(hx, hy), d.raw_to_canvas(hx + hw, hy + hh)]
            # Use the unrotated bounding box of the mapped rect (small rotations only).
            ax0 = min(p[0] for p in corners)
            ay0 = min(p[1] for p in corners)
            ax1 = max(p[0] for p in corners)
            ay1 = max(p[1] for p in corners)
            pad = 10 * d.scale
            box = (ax0 - pad, ay0 - pad, ax1 - ax0 + 2 * pad, ay1 - ay0 + 2 * pad)
            card = (x - bw, y - bw - lab_pad, cw + 2 * bw, ch + 2 * bw + lab_pad)
            sx, sy = dot_outside(box, card, u(13) + u(6))
            ex, ey = edge_point(*card, sx, sy)
            if "end" in a:
                ex, ey = u(a["end"][0]), u(a["end"][1])
            if "start" in a:
                sx, sy = d.raw_to_canvas(*a["start"])
            check_dot(name, (sx, sy), u(13) + u(3), box)
            check_end(name, (ex, ey), card, u(12))
            sw = u(6)
            svg.append(f'<line x1="{sx:.1f}" y1="{sy:.1f}" x2="{ex:.1f}" y2="{ey:.1f}" stroke="{link_col}" stroke-width="{sw:.1f}" stroke-linecap="round"/>')
            svg.append(f'<circle cx="{sx:.1f}" cy="{sy:.1f}" r="{u(13):.1f}" fill="#fff" stroke="{link_col}" stroke-width="{sw:.1f}"/>')

    for cn in slide.get("connectors", []):
        if "from" in cn:
            # Free connector in canvas units (e.g. from a callout card to a sticker).
            sx, sy = u(cn["from"][0]), u(cn["from"][1])
        else:
            d = devices[cn["device"]]
            ex, ey = u(cn["to"][0]), u(cn["to"][1])
            if "rect" in cn and "raw" not in cn:
                hx, hy, hw, hh = cn["rect"]
                corners = [d.raw_to_canvas(hx, hy), d.raw_to_canvas(hx + hw, hy + hh)]
                pad = 10 * d.scale
                box = (min(p[0] for p in corners) - pad, min(p[1] for p in corners) - pad,
                       abs(corners[1][0] - corners[0][0]) + 2 * pad, abs(corners[1][1] - corners[0][1]) + 2 * pad)
                sx, sy = dot_outside(box, (ex, ey, 0, 0), u(13) + u(6))
                check_dot(f"connector to {cn['to']}", (sx, sy), u(13) + u(3), box)
            else:
                sx, sy = d.raw_to_canvas(*cn["raw"])
        ex, ey = u(cn["to"][0]), u(cn["to"][1])
        sw = u(6)
        svg.append(f'<line x1="{sx:.1f}" y1="{sy:.1f}" x2="{ex:.1f}" y2="{ey:.1f}" stroke="{cn.get("color", link_col)}" stroke-width="{sw:.1f}" stroke-linecap="round"/>')
        svg.append(f'<circle cx="{sx:.1f}" cy="{sy:.1f}" r="{u(13):.1f}" fill="#fff" stroke="{cn.get("color", link_col)}" stroke-width="{sw:.1f}"/>')

    # Stickers.
    for st in slide.get("stickers", []):
        body.append(sticker_html(c, st))

    ov = (
        f'<svg class="overlay" width="{c.W}" height="{c.H}" viewBox="0 0 {c.W} {c.H}" style="z-index:55">{"".join(svg)}</svg>'
        if svg
        else ""
    )
    und = (
        f'<svg class="overlay" width="{c.W}" height="{c.H}" viewBox="0 0 {c.W} {c.H}" style="z-index:2">{"".join(under)}</svg>'
        if under
        else ""
    )

    doc = f"""<!DOCTYPE html>
<html lang="ja"><head><meta charset="utf-8">
<link rel="stylesheet" href="file://{HERE}/style.css">
<style>html,body{{width:{c.W}px;height:{c.H}px;background:{bgcol}}}</style>
</head><body><div class="canvas" style="width:{c.W}px;height:{c.H}px;background:{bgcol}">
{und}{"".join(body)}{ov}
</div></body></html>"""
    return doc, devices


def route_path(pts, r):
    """Orthogonal-ish route with rounded corners through pts."""
    if len(pts) < 2:
        return ""
    d = f"M{pts[0][0]:.1f},{pts[0][1]:.1f}"
    for i in range(1, len(pts) - 1):
        (x0, y0), (x1, y1), (x2, y2) = pts[i - 1], pts[i], pts[i + 1]
        l1 = math.hypot(x1 - x0, y1 - y0)
        l2 = math.hypot(x2 - x1, y2 - y1)
        rr = min(r, l1 / 2, l2 / 2)
        ax, ay = x1 - (x1 - x0) / l1 * rr, y1 - (y1 - y0) / l1 * rr
        bx, by = x1 + (x2 - x1) / l2 * rr, y1 + (y2 - y1) / l2 * rr
        d += f" L{ax:.1f},{ay:.1f} Q{x1:.1f},{y1:.1f} {bx:.1f},{by:.1f}"
    d += f" L{pts[-1][0]:.1f},{pts[-1][1]:.1f}"
    return d


def sticker_html(c, st):
    u = c.u
    kind = st.get("kind", "pill")
    x, y, rot = u(st["x"]), u(st["y"]), st.get("rot", 0)
    z = st.get("z", 70)
    text = st["text"]
    shadow = f"0 {u(10):.1f}px {u(26):.1f}px rgba(22,24,21,.20)"
    if kind == "sign":
        d = u(st.get("d", 320))
        cap = f'<div class="signcap" style="font-size:{u(30):.1f}px;margin-top:{u(6):.1f}px">{esc(st["caption"])}</div>' if st.get("caption") else ""
        return (
            f'<div class="sticker sign" style="left:{x:.1f}px;top:{y:.1f}px;width:{d:.1f}px;transform:rotate({rot}deg);z-index:{z}">'
            f'<div class="signface" style="width:{d:.1f}px;height:{d:.1f}px;font-size:{d*0.62:.1f}px;border-radius:{d*0.12:.1f}px;'
            f'border:{u(10):.1f}px solid #fff;box-shadow:{shadow}">{esc(text)}</div>{cap}</div>'
        )
    if kind == "legend":
        # A map key: colour swatches with their meaning, on a white card.
        fs = u(st.get("size", 34))
        rows = "".join(
            f'<span style="display:inline-flex;align-items:center;gap:{fs*0.4:.1f}px">'
            f'<i style="display:block;width:{fs*0.95:.1f}px;height:{fs*0.95:.1f}px;border-radius:{fs*0.22:.1f}px;'
            f'background:{fill};border:{fs*0.14:.1f}px solid {edge}"></i>{esc(t)}</span>'
            for fill, edge, t in text)
        return (
            f'<div class="sticker pill" style="left:{x:.1f}px;top:{y:.1f}px;background:#fff;color:{INK};font-size:{fs:.1f}px;'
            f"padding:{fs*0.5:.1f}px {fs*0.75:.1f}px;gap:{fs*0.9:.1f}px;border-radius:{fs*2:.1f}px;"
            f'transform:rotate({rot}deg);z-index:{z};box-shadow:{shadow}">{rows}</div>'
        )
    if kind == "circle":
        d = u(st.get("d", 200))
        color = st.get("color", "ink")
        bg, fg = {"ink": (INK, "#FFFFFF"), "green": (ACCENT, ACCENT_INK), "white": ("#FFFFFF", INK)}[color]
        lines = "".join(f"<span>{esc(t)}</span>" for t in text.split("\n"))
        fs = u(st.get("size", 48))
        small = f'<small style="font-size:{fs*0.42:.1f}px">{esc(st["small"])}</small>' if st.get("small") else ""
        return (
            f'<div class="sticker circle" style="left:{x:.1f}px;top:{y:.1f}px;width:{d:.1f}px;height:{d:.1f}px;background:{bg};color:{fg};'
            f'font-size:{fs:.1f}px;transform:rotate({rot}deg);z-index:{z};border:{u(8):.1f}px solid #fff;box-shadow:{shadow}">{small}{lines}</div>'
        )
    color = st.get("color", "green")
    bg, fg = {"green": (ACCENT, ACCENT_INK), "ink": (INK, "#FFFFFF"), "white": ("#FFFFFF", INK)}[color]
    fs = u(st.get("size", 36))
    ic = ""
    if st.get("icon"):
        icol = {"green": ACCENT_INK, "ink": ACCENT, "white": "#6F9500"}[color]
        ic = icon(st["icon"], fs * 1.15, icol, 2.3)
    return (
        f'<div class="sticker pill" style="left:{x:.1f}px;top:{y:.1f}px;background:{bg};color:{fg};font-size:{fs:.1f}px;'
        f"padding:{fs*0.45:.1f}px {fs*0.8:.1f}px;gap:{fs*0.35:.1f}px;border-radius:{fs*2:.1f}px;"
        f'transform:rotate({rot}deg);z-index:{z};border:{u(7):.1f}px solid #fff;box-shadow:{shadow}">{ic}<span>{esc(text)}</span></div>'
    )


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    key = sys.argv[1]
    only = set(int(a) for a in sys.argv[2:])
    groups = S.DEVICES[key] if key in S.DEVICES else None
    if groups is None:
        sys.exit(f"unknown device {key}; known: {', '.join(S.DEVICES)}")
    for out_key, cfg in groups:
        # Optional output folder and file prefix (e.g. Duo: final/duo/NN.png and outer-NN.png).
        out_dir = os.path.join(ROOT, OUT, cfg.get("out_dir", out_key))
        if (cfg["W"], cfg["H"]) not in APP_STORE_SIZES[cfg["store"]]:
            sys.exit(f"{out_key}: {cfg['W']}x{cfg['H']} is not an App Store size for {cfg['store']}")
        prefix = cfg.get("prefix", "")
        html_dir = os.path.join(HERE, "html", out_key)
        os.makedirs(out_dir, exist_ok=True)
        os.makedirs(html_dir, exist_ok=True)
        for i, slide in enumerate(cfg["slides"], start=1):
            n = slide.get("n", i)
            if only and n not in only:
                continue
            try:
                doc, devices = render_slide(out_key, n, slide, cfg)
            except LayoutError as e:
                sys.exit(f"{out_key} slide {n}: {e}")
            # A missing raw capture would render as an empty frame: stop instead.
            missing = sorted({u for u in re.findall(r"file://([^'\")]+)", doc)
                              if not os.path.isfile(html.unescape(u))})
            if missing:
                sys.exit(f"{out_key} slide {n}: missing files: {', '.join(missing)}")
            hp = os.path.join(html_dir, f"{n:02d}.html")
            with open(hp, "w") as f:
                f.write(doc)
            png = os.path.join(out_dir, f"{prefix}{n:02d}.png")
            cmd = [
                CHROME,
                "--headless=new",
                "--disable-gpu",
                "--hide-scrollbars",
                "--force-device-scale-factor=1",
                "--allow-file-access-from-files",
                "--virtual-time-budget=3000",
                f"--window-size={cfg['W']},{cfg['H']}",
                f"--screenshot={png}",
                f"file://{hp}",
            ]
            subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            # Verify the exact canvas size and an RGB image without alpha.
            w, h, ctype = png_info(png)
            if ctype != 2:
                # Chrome may write RGBA: flatten it to RGB (the page background is opaque).
                subprocess.run(["sips", "-s", "format", "png", "-s", "hasAlpha", "no", png, "--out", png],
                               check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                w, h, ctype = png_info(png)
            ok = (w, h) == (cfg["W"], cfg["H"]) and ctype == 2
            screens = "  ".join(
                f"screen {os.path.basename(d.src)} {d.w-2*d.bezel:.1f}x{d.sh:.1f} px aspect {d.aspect[0]:.4f} = source {d.rw}x{d.rh} {d.aspect[1]:.4f}"
                for d in devices)
            print(f"{'ok ' if ok else 'BAD'} {os.path.relpath(png, ROOT)} {w}x{h} {'RGB' if ctype == 2 else f'colour type {ctype}'}  {screens}")
            if not ok:
                sys.exit(1)


if __name__ == "__main__":
    main()
