#!/usr/bin/env python3
"""Cuts the clay bookmark out of brandMark.jpg, so the Pro screen can move it.

    python3 Scripts/make_clay_bookmark.py

Writes App/Assets.xcassets/clayBookmark.imageset/clayBookmark.png (2x the
source, transparent outside the clay and its ribbon).
"""
import os
from PIL import Image, ImageChops, ImageDraw, ImageFilter

ASSETS = os.path.join(os.path.dirname(__file__), "..", "App", "Assets.xcassets")
art = Image.open(os.path.join(ASSETS, "brandMark.imageset", "brandMark.jpg")).convert("RGB")
art = art.resize((1280, 1280), Image.LANCZOS).crop((400, 100, 880, 1100))

# The body by its colour (coral, where the ground is cream), solid inside so
# the eyes stay, then the ribbon, which is as cream as the ground, by hand.
S = 4
inside = Image.new("L", (art.width * S, art.height * S), 0)
draw = ImageDraw.Draw(inside)
draw.rounded_rectangle([104 * S, 215 * S, 376 * S, 935 * S], radius=70 * S, fill=255)
ribbon = [(208, 85), (274, 85), (271, 186), (276, 191), (262, 240), (240, 250), (222, 240), (205, 191), (216, 184)]
draw.polygon([(x * S, y * S) for x, y in ribbon], fill=255)
inside = inside.resize(art.size, Image.LANCZOS)
red, _, blue = art.split()
coral = ImageChops.subtract(red, blue).point(lambda d: max(0, min(255, int((d - 76) * 7))))
mask = ImageChops.lighter(inside, coral).filter(ImageFilter.GaussianBlur(0.8))

art.putalpha(mask)
art.crop((70, 76, 410, 966)).save(
    os.path.join(ASSETS, "clayBookmark.imageset", "clayBookmark.png"), optimize=True)
