#!/usr/bin/env python3
"""The App Store product-page header: 3840 x 1646, PNG, no alpha.

    python3 Scripts/make_store_header.py                 # Marketing/header/header-3840x1646.png
    python3 Scripts/make_store_header.py --out FILE.png

Apple crops the header differently on each device, so everything that must be
seen (the icon, the name, the line under it) sits inside the safe area: 1646 x
661 at x 1097, y 493. Around it is a wall of the app's own clay topic art,
which can lose its edges without harm. No prices, web addresses or other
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
    pitch, rows = tile + gap, 4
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


def spotlight(canvas):
    """Coral poured back over the middle, so the name sits on clean colour and the tiles show round it."""
    ys, xs = np.mgrid[0:H, 0:W].astype(np.float32)
    cx, cy = (SAFE[0] + SAFE[2]) / 2, (SAFE[1] + SAFE[3]) / 2
    # Solid across the safe area, then a long fade, so no tile sits behind a letter.
    d = np.maximum(np.abs(xs - cx) / 1180, np.abs(ys - cy) / 520) ** 2 + (((xs - cx) / 1500) ** 2 + ((ys - cy) / 760) ** 2) * 0.35
    a = np.clip(1.55 - d, 0, 1) ** 0.9
    a = np.maximum(a, 0.08)                                   # a light wash over the whole wall
    alpha = Image.fromarray((a * 255).astype(np.uint8))
    canvas.paste(ground(), (0, 0), alpha)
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


def render(background=None, wash=True):
    if background:
        canvas = fitted(background)
        if wash:                                  # coral under the name only, so it reads on any picture
            ys, xs = np.mgrid[0:H, 0:W].astype(np.float32)
            cx, cy = (SAFE[0] + SAFE[2]) / 2, (SAFE[1] + SAFE[3]) / 2
            d = ((xs - cx) / 1150) ** 2 + ((ys - cy) / 520) ** 2
            alpha = Image.fromarray((np.clip(1.15 - d, 0, 1) ** 1.2 * 235).astype(np.uint8))
            canvas.paste(ground(), (0, 0), alpha)
    else:
        canvas = spotlight(wall(ground()))
    draw = ImageDraw.Draw(canvas)
    icon_size = 330
    name, line = "bookmarker", "Save any link. Find it again."
    f_name, f_line = font("head", 190), font("body", 70)
    nb, lb = draw.textbbox((0, 0), name, font=f_name), draw.textbbox((0, 0), line, font=f_line)
    text_w = max(nb[2] - nb[0], lb[2] - lb[0])
    gap = 70
    total = icon_size + gap + text_w
    assert total <= SAFE[2] - SAFE[0] - 120, f"lock-up is {total} px wide; the safe area is {SAFE[2] - SAFE[0]}"
    x0 = (SAFE[0] + SAFE[2] - total) // 2
    cy = (SAFE[1] + SAFE[3]) // 2
    icon, mask = badge(icon_size)
    sh = Image.new("L", (W, H), 0)
    sh.paste(mask, (x0 + 10, cy - icon_size // 2 + 26), mask)
    canvas.paste(Image.new("RGB", (W, H), (110, 24, 0)), (0, 0), sh.filter(ImageFilter.GaussianBlur(30)).point(lambda v: int(v * 0.55)))
    canvas.paste(icon, (x0, cy - icon_size // 2), mask)
    tx = x0 + icon_size + gap
    block_h = (nb[3] - nb[1]) + 46 + (lb[3] - lb[1])
    ty = cy - block_h // 2
    draw = ImageDraw.Draw(canvas)
    draw.text((tx - nb[0], ty - nb[1]), name, font=f_name, fill=(255, 255, 255))
    draw.text((tx - lb[0] + 6, ty + (nb[3] - nb[1]) + 46 - lb[1]), line, font=f_line, fill=(255, 240, 232))
    return canvas


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--out", type=pathlib.Path, default=ROOT / "Marketing/header/header-3840x1646.png")
    ap.add_argument("--guide", action="store_true", help="also write a copy with the safe area outlined")
    ap.add_argument("--background", type=pathlib.Path,
                    help="put the icon, name and line over this picture instead of the wall of clay tiles")
    ap.add_argument("--no-wash", action="store_true",
                    help="with --background: the picture already has a clear coral middle; add no coral under the name")
    args = ap.parse_args()
    img = render(args.background, wash=not args.no_wash)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    img.save(args.out)
    if args.guide:
        g = img.copy(); ImageDraw.Draw(g).rectangle(SAFE, outline=(255, 255, 255), width=6)
        g.save(args.out.with_name(args.out.stem + "-guide.png"))
    print("wrote", args.out, img.size, img.mode)
