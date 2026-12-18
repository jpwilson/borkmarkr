#!/usr/bin/env python3
"""Build App Store marketing screenshots from simulator captures.

App Store screenshots are just images at the required pixel size — they don't
have to be raw captures, and almost nothing in the top charts is. What ships is
a real screenshot composited onto a designed background with a headline. Apple's
rule is that the image must show the app as it actually is; framing, captions
and backgrounds around a genuine capture are fine, inventing UI is not.

Everything here wraps an unretouched 1320x2868 simulator capture. Nothing is
drawn over the app's own pixels.

    Scripts/capture_screenshots.sh        # take the captures
    venv/bin/python Scripts/make_screenshots.py   # frame them

Output: Marketing/screenshots/*.png at 1320x2868 (6.9"), ready to upload, and
beside it the 6.3" set (1206x2622, *-6.3in.png) in Marketing/screenshots-6.3/
and the 6.5" set (1284x2778, *-6.5in.png) in Marketing/screenshots-6.5/.

A neutral set, every cover drawn as clay instead of a creator's thumbnail:

    NEUTRAL=1 OUT=<folder> python3 Scripts/make_screenshots.py

composes each panel from its capture's `-neutral` twin where there is one
(Scripts/capture_screenshots.sh takes them) and writes the 6.3" and 6.5" sets
to `<folder>-6.3` and `<folder>-6.5`.
"""

import math
import os
import pathlib

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = pathlib.Path(__file__).resolve().parent.parent
# Overridable so a dry run can build somewhere else without overwriting the
# committed set. Defaults are the repo's own folders, so the documented
# two-command recipe is unchanged.
SHOTS = pathlib.Path(os.environ.get("SHOTS", ROOT / "Marketing" / "captures"))
OUT = pathlib.Path(os.environ.get("OUT", ROOT / "Marketing" / "screenshots"))
# NEUTRAL=1 prefers `<shot>-neutral.png`, the same screen with clay covers.
NEUTRAL = os.environ.get("NEUTRAL") == "1"

W, H = 1320, 2868

# ── Panels ───────────────────────────────────────────────────────────────────
# One per uploaded screenshot, in order. Colours are the app's own accent ramp
# and taxonomy hues, so the store page and the app read as the same product.

PANELS = [
    # 1.4 ("Quiet clay"), the dial panel recaptioned for 1.5's filing screen:
    # light clay grounds with ink type, the app's own palette (SYSTEM.md
    # tints, coral as the one loud colour), in the order the ASO proposal in
    # APPSTORE.md suggests. Its fifth frame, the web library, is not a
    # simulator capture, so the topic page stands in for it.
    {
        "shot": "library.png",
        "top": "#FFEDE5", "bottom": "#F8D5C6", "rule": "#FF5A2D",
        "head": ["Every save.", "One library."],
        "sub": "Instagram, X, TikTok, YouTube and the web, in one place you can actually search.",
    },
    {
        "shot": "dial.png",
        "top": "#EBEFE5", "bottom": "#D7DECC", "rule": "#42563B",
        "head": ["Filed on", "one screen."],
        "sub": "Save from any app and a wheel suggests the topic. Pick a subtopic and tags, then press Bookmark.",
        # The filing screen's last row is the Bookmark button; at the
        # default height the panel's bottom edge cuts it in half.
        "phone_top": 690,
    },
    {
        "shot": "scoped.png",
        "top": "#EFE9DA", "bottom": "#E0D6BE", "rule": "#5A4E38",
        "head": ["Find anything", "you saved."],
        "sub": "Search everything at once, or narrow it to topics, subtopics or tags.",
    },
    {
        "shot": "import.png",
        "top": "#E8EDF3", "bottom": "#D3DDE9", "rule": "#3D5A7A",
        "head": ["Bring the", "thousands you", "already have."],
        "sub": "Download your saves from Instagram, X, TikTok, YouTube or your browser, and drop the file in.",
    },
    {
        "shot": "topic.png",
        "top": "#F5EBD3", "bottom": "#EAD9B2", "rule": "#7A5A1E",
        "head": ["Every topic,", "already sorted."],
        "sub": "Open a topic and it opens on its own art, with every save under it.",
    },
]

INK = (25, 21, 16)        # Brand.ink
META = (110, 101, 90)     # Brand.inkSecondary

# ── Layout ───────────────────────────────────────────────────────────────────

MARGIN = 96
HEAD_TOP = 250
HEAD_SIZE = 116
HEAD_LEAD = 132
SUB_SIZE = 44

PHONE_W = 940          # width of the framed device, before rotation
PHONE_TOP = 820        # y of the device's top edge
BEZEL = 20             # dark border thickness
CORNER = 108           # screen corner radius at full size
TILT = -5.0            # degrees; negative leans left like the reference


FONTS = ROOT / "App" / "Fonts"


def font(size: int, weight: str = "Bold", face: str = "head") -> ImageFont.FreeTypeFont:
    """The app's own faces (Bricolage for heads, Instrument Sans for text),
    falling back through what macOS ships."""
    path = FONTS / ("BricolageGrotesque.ttf" if face == "head" else "InstrumentSans.ttf")
    try:
        f = ImageFont.truetype(str(path), size)
        f.set_variation_by_name(weight)
        return f
    except (OSError, ValueError):
        pass
    try:
        f = ImageFont.truetype("/System/Library/Fonts/SFNS.ttf", size)
        try:
            f.set_variation_by_name(weight)
        except Exception:
            pass
        return f
    except OSError:
        index = {"Bold": 1, "Regular": 0, "Heavy": 1}.get(weight, 0)
        return ImageFont.truetype("/System/Library/Fonts/HelveticaNeue.ttc", size, index=index)


def gradient(top: str, bottom: str) -> Image.Image:
    """Vertical gradient, drawn a row at a time — the canvas is only 2868 tall."""
    r1, g1, b1 = Image.new("RGB", (1, 1), top).getpixel((0, 0))
    r2, g2, b2 = Image.new("RGB", (1, 1), bottom).getpixel((0, 0))
    base = Image.new("RGB", (W, H))
    draw = ImageDraw.Draw(base)
    for y in range(H):
        t = y / (H - 1)
        draw.line(
            [(0, y), (W, y)],
            fill=(round(r1 + (r2 - r1) * t),
                  round(g1 + (g2 - g1) * t),
                  round(b1 + (b2 - b1) * t)),
        )
    return base


def glow(base: Image.Image) -> None:
    """A soft light bloom behind the device, so it lifts off the flat panel."""
    layer = Image.new("L", (W, H), 0)
    ImageDraw.Draw(layer).ellipse(
        [W // 2 - 620, PHONE_TOP - 200, W // 2 + 620, PHONE_TOP + 1500], fill=64
    )
    layer = layer.filter(ImageFilter.GaussianBlur(220))
    base.paste(Image.new("RGB", (W, H), "white"), (0, 0), layer)


def framed(shot: Image.Image) -> Image.Image:
    """The capture inside a device body, rotated, with a shadow. RGBA."""
    scale = PHONE_W / shot.width
    sw, sh = PHONE_W, round(shot.height * scale)
    screen = shot.resize((sw, sh), Image.LANCZOS).convert("RGBA")

    # Round the screen corners.
    mask = Image.new("L", (sw, sh), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, sw - 1, sh - 1],
                                           radius=round(CORNER * scale), fill=255)
    screen.putalpha(mask)

    # Body: a slightly larger rounded rect behind the screen.
    bw, bh = sw + BEZEL * 2, sh + BEZEL * 2
    body = Image.new("RGBA", (bw, bh), (0, 0, 0, 0))
    ImageDraw.Draw(body).rounded_rectangle(
        [0, 0, bw - 1, bh - 1], radius=round(CORNER * scale) + BEZEL,
        fill=(22, 19, 16, 255),
    )
    body.alpha_composite(screen, (BEZEL, BEZEL))

    # Shadow, cast before rotation so it turns with the device.
    pad = 140
    canvas = Image.new("RGBA", (bw + pad * 2, bh + pad * 2), (0, 0, 0, 0))
    shadow = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle(
        [pad, pad + 26, pad + bw, pad + bh + 26],
        radius=round(CORNER * scale) + BEZEL, fill=(0, 0, 0, 110),
    )
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(46)))
    canvas.alpha_composite(body, (pad, pad))

    return canvas.rotate(TILT, resample=Image.BICUBIC, expand=True)


def capture(panel: dict, shots: pathlib.Path) -> pathlib.Path:
    twin = shots / panel["shot"].replace(".png", "-neutral.png")
    return twin if NEUTRAL and twin.exists() else shots / panel["shot"]


def build(panel: dict, shots: pathlib.Path, index: int) -> pathlib.Path:
    shot = Image.open(capture(panel, shots))
    if shot.size != (W, H):
        raise SystemExit(f"{panel['shot']} is {shot.size}, expected {(W, H)} — "
                         "capture on an iPhone 17 Pro Max simulator.")

    base = gradient(panel["top"], panel["bottom"])
    glow(base)
    draw = ImageDraw.Draw(base)

    head = font(HEAD_SIZE, "Bold", "head")
    sub = font(SUB_SIZE, "Medium", "text")

    y = HEAD_TOP
    for line in panel["head"]:
        # Headlines are hand-broken, not wrapped — the break is a design
        # decision. That makes an over-long line silently run off the right
        # edge, which is invisible here and glaring on the store page. Fail
        # instead: shorten the line or add another one.
        width = draw.textlength(line, font=head)
        if width > W - MARGIN * 2:
            raise SystemExit(
                f"{panel['shot']}: headline line {line!r} is {width:.0f}px wide, "
                f"which is past the {W - MARGIN * 2}px the panel has. Break it differently."
            )
        draw.text((MARGIN, y), line, font=head, fill=INK)
        y += HEAD_LEAD

    # Short rule under the headline — echoes the app's accent underline.
    y += 18
    draw.rounded_rectangle([MARGIN, y, MARGIN + 120, y + 9], radius=5,
                           fill=panel.get("rule", "#FF5A2D"))
    y += 52

    for line in wrap(panel["sub"], sub, W - MARGIN * 2, draw):
        draw.text((MARGIN, y), line, font=sub, fill=META)
        y += SUB_SIZE + 14

    device = framed(shot)
    # Centre horizontally, allowing for the width the rotation added.
    x = (W - device.width) // 2
    top = panel.get("phone_top", PHONE_TOP) - round(device.width * math.sin(math.radians(abs(TILT))) / 2)
    base.paste(device, (x, top), device)

    OUT.mkdir(parents=True, exist_ok=True)
    path = OUT / f"{index:02d}-{panel['shot']}"
    base.save(path)
    return path


def wrap(text: str, f: ImageFont.FreeTypeFont, width: int, draw) -> list[str]:
    words, lines, line = text.split(), [], ""
    for word in words:
        trial = f"{line} {word}".strip()
        if draw.textlength(trial, font=f) <= width:
            line = trial
        else:
            lines.append(line)
            line = word
    if line:
        lines.append(line)
    return lines


# ── The smaller iPhone slots ─────────────────────────────────────────────────
# App Store Connect asks for one set per display class. The 6.9" set above goes
# in "iPhone with Dynamic Island (large display)". The other two are the same
# panels scaled to cover the smaller canvas and trimmed evenly, a few pixels at
# most, since the aspect ratios agree to within 0.4%. Their file names carry the
# size so a set can't be dragged into the wrong slot.
#   6.3"  1206x2622  "iPhone with Dynamic Island (medium display)", required
#   6.5"  1284x2778  "iPhone with Face ID (large display)", optional

SECONDARY = [
    ("6.3", (1206, 2622)),
    ("6.5", (1284, 2778)),
]


def resized(path: pathlib.Path, label: str, size: tuple[int, int]) -> pathlib.Path:
    """`path` scaled to cover `size`, centre-trimmed to it, written to
    `<OUT>-<label>/<name>-<label>in.png`."""
    tw, th = size
    im = Image.open(path).convert("RGB")
    scale = max(tw / im.width, th / im.height)
    sw, sh = round(im.width * scale), round(im.height * scale)
    left, top = (sw - tw) // 2, (sh - th) // 2
    im = im.resize((sw, sh), Image.LANCZOS).crop((left, top, left + tw, top + th))
    out = OUT.with_name(f"{OUT.name}-{label}") / f"{path.stem}-{label}in.png"
    out.parent.mkdir(parents=True, exist_ok=True)
    im.save(out, optimize=True)
    return out


def main() -> None:
    if not SHOTS.exists():
        raise SystemExit(f"No captures in {SHOTS} — run Scripts/capture_screenshots.sh first")
    built = []
    for i, panel in enumerate(PANELS, start=1):
        path = build(panel, SHOTS, i)
        built.append(path)
        print("wrote", path, "from", capture(panel, SHOTS).name)
    for label, size in SECONDARY:
        for path in built:
            print("wrote", resized(path, label, size))


if __name__ == "__main__":
    main()
