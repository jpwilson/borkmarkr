#!/usr/bin/env python3
"""The App Store product-page header: 3840 x 1646, PNG, no alpha.

    python3 Scripts/make_store_header.py                 # Marketing/header/header-3840x1646.png
    python3 Scripts/make_store_header.py --out FILE.png

Apple crops the header differently on each device, so everything that must be
seen (the icon, the name, the lines under it) sits on a raised coral block
inside the safe area: 1646 x 661 at x 1097, y 493. Around it is a wall of the
app's own clay topic art, which can lose its edges without harm. No prices, web addresses or other
companies' marks (App Review guideline 2.3.14).
"""
import argparse, math, pathlib, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "Scripts"))
W, H = 3840, 1646
SAFE = (1097, 493, 1097 + 1646, 493 + 661)
CORAL_TOP, CORAL_BOTTOM = (255, 112, 52), (228, 62, 12)
TOPICS = ["fitness", "ai", "fooddrink", "garden", "music", "books", "crafts", "outdoors", "home", "money",
          "nature", "art", "coding", "cars", "learning", "health", "filmtv", "gaming", "fashion", "history",
          "career", "diy", "beauty", "nutrition", "family", "business", "creator", "investing", "comedy", "anime",
          "cleaning", "grooming", "homestead", "marketing", "parenting", "beliefs", "babyprep", "crypto",
          "mentalhealth", "news"]


def font(face, size):
    """Bricolage Grotesque Bold for the name, Instrument Sans Medium for the line."""
    path = ROOT / "App/Fonts" / ("BricolageGrotesque.ttf" if face == "head" else "InstrumentSans.ttf")
    f = ImageFont.truetype(str(path), size)
    want = 760 if face == "head" else 540
    try:
        axes = f.get_variation_axes()
        values = []
        for axis in axes:
            name = axis.get("name", b"")
            name = name.decode() if isinstance(name, bytes) else str(name)
            is_weight = "eight" in name or axis.get("minimum", 0) >= 100 and axis.get("maximum", 0) >= 600 and "idth" not in name and "ptical" not in name
            values.append(min(max(want, axis["minimum"]), axis["maximum"]) if is_weight else axis["default"])
        f.set_variation_by_axes(values)
    except Exception:
        pass
    return f


def rounded_mask(size, radius, scale=3):
    m = Image.new("L", (size[0] * scale, size[1] * scale), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, size[0] * scale - 1, size[1] * scale - 1), radius * scale, fill=255)
    return m.resize(size, Image.LANCZOS)


def squircle_mask(size, scale=3):
    n = size * scale
    ys, xs = np.mgrid[0:n, 0:n].astype(np.float32)
    u, v = (xs + 0.5) / n * 2 - 1, (ys + 0.5) / n * 2 - 1
    return Image.fromarray((((np.abs(u) ** 5 + np.abs(v) ** 5) <= 1) * 255).astype(np.uint8)).resize((size, size), Image.LANCZOS)


def ground():
    ys = np.linspace(0, 1, H, dtype=np.float32)[:, None]
    xs = np.linspace(0, 1, W, dtype=np.float32)[None, :]
    t = np.clip(ys * 0.8 + xs * 0.2, 0, 1)[..., None]
    g = np.array(CORAL_TOP, np.float32) * (1 - t) + np.array(CORAL_BOTTOM, np.float32) * t
    return Image.fromarray(np.clip(g, 0, 255).astype(np.uint8))


def wall(canvas):
    """Rows of clay tiles, each row slid along a little, sinking into the coral toward the middle."""
    tile, gap = 372, 40
    pitch = tile + gap
    rows = math.ceil((H + gap) / pitch)
    top = (H - (rows * tile + (rows - 1) * gap)) // 2
    mask, layer = rounded_mask((tile, tile), 70), Image.new("RGBA", (W, H), (0, 0, 0, 0))
    shadow = Image.new("L", (W, H), 0)
    k = 0
    for r in range(rows):
        x = -pitch + (r % 2) * (pitch // 2) - 60
        while x < W + pitch:
            art = Image.open(ROOT / f"docs/img/topics/{TOPICS[k % len(TOPICS)]}.jpg").convert("RGB").resize((tile, tile), Image.LANCZOS)
            y = top + r * pitch
            layer.paste(art, (x, y), mask)
            shadow.paste(mask, (x + 10, y + 22), mask)
            x += pitch; k += 1
    shadow = shadow.filter(ImageFilter.GaussianBlur(26))
    dark = Image.new("RGB", (W, H), (120, 28, 0))
    canvas.paste(dark, (0, 0), shadow.point(lambda v: int(v * 0.42)))
    canvas.paste(layer, (0, 0), layer)
    return canvas


def slab(canvas, box, radius=86, depth=26):
    """A raised coral block with crisp edges, standing on the wall of tiles:
    a top face lit from the upper left, a darker side below it, a hard
    contact shadow and a long soft one."""
    x0, y0, x1, y1 = box
    w, h = x1 - x0, y1 - y0
    face = rounded_mask((w, h), radius)
    # Shadows on the wall: one tight, one long.
    for dx, dy, blur_r, alpha in ((0, depth + 10, 14, 0.55), (0, depth + 54, 60, 0.50)):
        sh = Image.new("L", (W, H), 0)
        sh.paste(face, (x0 + dx, y0 + dy), face)
        canvas.paste(Image.new("RGB", (W, H), (96, 22, 0)), (0, 0),
                     sh.filter(ImageFilter.GaussianBlur(blur_r)).point(lambda v: int(v * alpha)))
    # The side of the block: the face's shape, lower down, in a deeper coral.
    side = Image.new("RGB", (w, h), (176, 44, 6))
    for k in range(depth, 0, -1):
        canvas.paste(side, (x0, y0 + k), face)
    # The top face.
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float32)
    t = np.clip((xs / w) * 0.35 + (ys / h) * 0.65, 0, 1)[..., None]
    top = np.array([255, 122, 60], np.float32) * (1 - t) + np.array([236, 74, 20], np.float32) * t
    glow = np.exp(-(((xs / w) - 0.18) / 0.55) ** 2 - (((ys / h) - 0.05) / 0.60) ** 2)[..., None]
    top = top + np.array([26, 22, 16], np.float32) * glow
    canvas.paste(Image.fromarray(np.clip(top, 0, 255).astype(np.uint8)), (x0, y0), face)
    # A lit rim along the upper edge and a soft dark one along the lower: what makes it read as a block.
    inner = rounded_mask((w - 10, h - 10), radius - 5)
    rim = Image.new("L", (w, h), 0); rim.paste(face, (0, 0)); hole = Image.new("L", (w, h), 0); hole.paste(inner, (5, 7))
    hi = Image.fromarray(np.clip(np.asarray(rim, np.int16) - np.asarray(hole, np.int16), 0, 255).astype(np.uint8))
    canvas.paste(Image.new("RGB", (w, h), (255, 196, 150)), (x0, y0), hi.point(lambda v: int(v * 0.85)))
    hole2 = Image.new("L", (w, h), 0); hole2.paste(inner, (5, 2))
    lo = Image.fromarray(np.clip(np.asarray(rim, np.int16) - np.asarray(hole2, np.int16), 0, 255).astype(np.uint8))
    lo = Image.fromarray((np.asarray(lo, np.float32) * (ys / h > 0.55)).astype(np.uint8))
    canvas.paste(Image.new("RGB", (w, h), (206, 58, 12)), (x0, y0), lo.point(lambda v: int(v * 0.7)))
    return canvas


def badge(size):
    """The app icon, cut the way the phone cuts it, with a soft shadow."""
    import make_app_icon
    icon = make_app_icon.render(False).resize((size, size), Image.LANCZOS)
    return icon, squircle_mask(size)


def fitted(path):
    """Someone else's picture, scaled and centre-cropped to the header's shape."""
    img = Image.open(path).convert("RGB")
    k = max(W / img.width, H / img.height)
    img = img.resize((math.ceil(img.width * k), math.ceil(img.height * k)), Image.LANCZOS)
    x, y = (img.width - W) // 2, (img.height - H) // 2
    return img.crop((x, y, x + W, y + H))


LINES = ("Save any post from any social app.", "Organize your posts, streamline your life.")


def render(background=None, scale=1.0):
    canvas = fitted(background) if background else wall(ground())
    draw = ImageDraw.Draw(canvas)
    k = lambda v: int(round(v * scale))
    icon_size, gap, pad_x, pad_y, line_gap = k(300), k(66), k(96), k(92), k(20)
    name = "bookmarker"
    f_name, f_line = font("head", k(176)), font("body", k(58))
    nb = draw.textbbox((0, 0), name, font=f_name)
    lbs = [draw.textbbox((0, 0), t, font=f_line) for t in LINES]
    line_h = max(b[3] - b[1] for b in lbs)
    text_w = max([nb[2] - nb[0]] + [b[2] - b[0] for b in lbs])
    block_h = (nb[3] - nb[1]) + k(40) + len(LINES) * line_h + (len(LINES) - 1) * line_gap
    inner_w, inner_h = icon_size + gap + text_w, max(icon_size, block_h)
    w, h, depth = inner_w + 2 * pad_x, inner_h + 2 * pad_y, k(26)
    assert w <= SAFE[2] - SAFE[0] and h + depth <= SAFE[3] - SAFE[1], \
        f"the block is {w} x {h + depth}; the safe area is {SAFE[2] - SAFE[0]} x {SAFE[3] - SAFE[1]}"
    cx, cy = (SAFE[0] + SAFE[2]) // 2, (SAFE[1] + SAFE[3] - depth) // 2
    box = (cx - w // 2, cy - h // 2, cx - w // 2 + w, cy - h // 2 + h)
    slab(canvas, box, radius=k(86), depth=depth)
    x0 = box[0] + pad_x
    icon, mask = badge(icon_size)
    sh = Image.new("L", (W, H), 0)
    sh.paste(mask, (x0 + 6, cy - icon_size // 2 + 18), mask)
    canvas.paste(Image.new("RGB", (W, H), (120, 28, 0)), (0, 0), sh.filter(ImageFilter.GaussianBlur(20)).point(lambda v: int(v * 0.55)))
    canvas.paste(icon, (x0, cy - icon_size // 2), mask)
    tx, ty = x0 + icon_size + gap, cy - block_h // 2
    draw = ImageDraw.Draw(canvas)
    draw.text((tx - nb[0], ty - nb[1]), name, font=f_name, fill=(255, 255, 255))
    y = ty + (nb[3] - nb[1]) + k(40)
    for t, b in zip(LINES, lbs):
        draw.text((tx - b[0] + 4, y - b[1]), t, font=f_line, fill=(255, 242, 234))
        y += line_h + line_gap
    return canvas


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--out", type=pathlib.Path, default=ROOT / "Marketing/header/header-3840x1646.png")
    ap.add_argument("--guide", action="store_true", help="also write a copy with the safe area outlined")
    ap.add_argument("--background", type=pathlib.Path,
                    help="stand the block on this picture instead of the wall of clay tiles")
    ap.add_argument("--search", action="store_true",
                    help="make the search-results asset instead: 3840 x 2560 (3:2), same block, larger")
    args = ap.parse_args()
    scale = 1.0
    if args.search:
        W, H = 3840, 2560
        SAFE = (W // 2 - 1150, H // 2 - 480, W // 2 + 1150, H // 2 + 480)
        scale = 1.38
        if args.out == ROOT / "Marketing/header/header-3840x1646.png":
            args.out = ROOT / "Marketing/header/search-3840x2560.png"
    while True:                     # a longer line makes a wider block: step it down until it fits the safe area
        try:
            img = render(args.background, scale)
            break
        except AssertionError:
            scale -= 0.02
            if scale < 0.6: raise
    args.out.parent.mkdir(parents=True, exist_ok=True)
    img.save(args.out)
    if args.guide:
        g = img.copy(); ImageDraw.Draw(g).rectangle(SAFE, outline=(255, 255, 255), width=6)
        g.save(args.out.with_name(args.out.stem + "-guide.png"))
    print("wrote", args.out, img.size, img.mode)
