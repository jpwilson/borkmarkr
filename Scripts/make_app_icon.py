#!/usr/bin/env python3
"""Render the app icon: a glossy, waxy white bookmark, centred on coral.

    python3 Scripts/make_app_icon.py            # the asset catalog, Branding masters and the website's copies
    python3 Scripts/make_app_icon.py --out DIR  # writes icon-light.png / icon-dark.png into DIR

The icon is drawn from a description, not edited by hand: the bookmark's
outline is a filleted polygon, its exact distance field gives a rounded bevel,
and the bevel is lit like soft wax (a warm shadow side, a sharp glint, a little
of the coral bounced back up). It is full-bleed with no rounded corners and no
transparency, which is what iOS wants: the system cuts the corners itself.
"""
import argparse, math, pathlib
import numpy as np
from PIL import Image

ROOT = pathlib.Path(__file__).resolve().parent.parent
SIZE, SS = 1024, 2            # final size, supersampling
N = SIZE * SS

# The bookmark, in final-size pixels, before centring.
W, H = 536.0, 544.0           # outline box
NOTCH = 150.0                 # how far the notch rises from the bottom
R_TOP, R_TIP, R_APEX = 76.0, 40.0, 22.0
BEVEL, DEPTH, DOME = 64.0, 50.0, 24.0


def fillet(points, radii, steps=18):
    """A closed polygon with each corner replaced by an arc of its radius."""
    out, n = [], len(points)
    for i, (v, r) in enumerate(zip(points, radii)):
        p, q = np.array(points[i - 1], float), np.array(points[(i + 1) % n], float)
        v = np.array(v, float)
        d1, d2 = (p - v) / np.linalg.norm(p - v), (q - v) / np.linalg.norm(q - v)
        half = math.acos(float(np.clip(np.dot(d1, d2), -1, 1))) / 2
        t = r / math.tan(half)
        c = v + (d1 + d2) / np.linalg.norm(d1 + d2) * (r / math.sin(half))
        a1 = math.atan2(*(v + d1 * t - c)[::-1])
        a2 = math.atan2(*(v + d2 * t - c)[::-1])
        da = (a2 - a1 + math.pi) % (2 * math.pi) - math.pi
        out += [c + r * np.array([math.cos(a1 + da * k / steps), math.sin(a1 + da * k / steps)])
                for k in range(steps + 1)]
    return np.array(out)


def outline():
    w, h = W / 2, H / 2
    pts = [(-w, -h), (w, -h), (w, h), (0, h - NOTCH), (-w, h)]
    poly = fillet(pts, [R_TOP, R_TOP, R_TIP, R_APEX, R_TIP])
    # Centre it: halfway between the box's centre and the shape's centre of
    # mass, so the notch does not make it read as sitting high or low.
    x, y = poly[:, 0], poly[:, 1]
    cross = x * np.roll(y, -1) - np.roll(x, -1) * y
    cy = ((y + np.roll(y, -1)) * cross).sum() / (3 * cross.sum())
    return poly + np.array([SIZE / 2, SIZE / 2 - cy / 2])


def signed_distance(poly):
    """Exact signed distance to a polygon (negative inside), at N x N."""
    ys, xs = np.mgrid[0:N, 0:N].astype(np.float32)
    px, py = (xs + 0.5) / SS, (ys + 0.5) / SS
    best = np.full((N, N), 1e12, np.float32)
    inside = np.zeros((N, N), bool)
    for a, b in zip(poly, np.roll(poly, -1, axis=0)):
        ax, ay, bx, by = map(np.float32, (a[0], a[1], b[0], b[1]))
        ex, ey = bx - ax, by - ay
        wx, wy = px - ax, py - ay
        t = np.clip((wx * ex + wy * ey) / (ex * ex + ey * ey), 0, 1)
        dx, dy = wx - ex * t, wy - ey * t
        np.minimum(best, dx * dx + dy * dy, out=best)
        c1, c2 = py >= ay, py < by
        side = ex * wy - ey * wx
        inside ^= (c1 & c2 & (side > 0)) | (~c1 & ~c2 & (side < 0))
    d = np.sqrt(best)
    return np.where(inside, -d, d)


def blur(a, radius):
    """Gaussian blur of a float array, radius (sigma) in final-size pixels."""
    sigma = radius * SS
    fy = np.fft.fftfreq(N)[:, None].astype(np.float32)
    fx = np.fft.rfftfreq(N)[None, :].astype(np.float32)
    kernel = np.exp(-2 * (math.pi * sigma) ** 2 * (fx * fx + fy * fy))
    return np.fft.irfft2(np.fft.rfft2(a.astype(np.float32)) * kernel, s=(N, N)).astype(np.float32)


def shift(a, dx, dy):
    return np.roll(np.roll(a, int(round(dy * SS)), axis=0), int(round(dx * SS)), axis=1)


def mix(a, b, t):
    return a + (b - a) * t[..., None]


def smooth(lo, hi, x):
    t = np.clip((x - lo) / (hi - lo), 0, 1)
    return t * t * (3 - 2 * t)


def render(dark=False):
    sd = signed_distance(outline())
    cover = np.clip(0.5 - sd * SS / 1.5, 0, 1)          # antialiased coverage
    ys, xs = np.mgrid[0:N, 0:N].astype(np.float32) / N   # 0..1 across the icon

    # ── The coral ground: lit from the upper left, deeper lower right.
    top, bottom = (np.array([1.00, 0.47, 0.22]), np.array([0.94, 0.27, 0.06])) if not dark else \
                  (np.array([0.93, 0.36, 0.13]), np.array([0.70, 0.17, 0.02]))
    ground = mix(np.broadcast_to(top, (N, N, 3)).copy(), bottom, smooth(0.0, 1.0, ys * 0.85 + xs * 0.15))
    glow = np.exp(-(((xs - 0.26) / 0.62) ** 2 + ((ys - 0.16) / 0.50) ** 2))
    ground = ground + np.array([0.20, 0.17, 0.12]) * (glow * (0.55 if not dark else 0.38))[..., None]
    far = smooth(0.55, 1.25, np.hypot(xs - 0.2, ys - 0.15))
    ground = ground * (1 - 0.16 * far)[..., None]

    # ── What the bookmark does to the ground: a contact shadow, a long soft
    # shadow down and to the right, and a faint dark halo all round.
    shade = np.array([0.50, 0.11, 0.00]) if not dark else np.array([0.30, 0.05, 0.00])
    for dx, dy, rad, alpha in ((6, 12, 10, 0.50), (20, 46, 44, 0.50), (0, 6, 30, 0.20)):
        s = blur(shift(cover, dx, dy), rad) * alpha
        ground = mix(ground, np.broadcast_to(shade, (N, N, 3)), s)

    # ── The bookmark's height: a rounded edge rising to a gently domed top.
    inner = np.maximum(-sd, 0)
    edge = np.clip(inner / BEVEL, 0, 1)
    # The dome is taken from a blurred distance, so the creases a distance
    # field has along its ridges do not show up as lines in the wax.
    soft = np.maximum(blur(inner, 22), 0)
    height = DEPTH * np.sqrt(1 - (1 - edge) ** 2) + DOME * (1 - np.exp(-soft / 120))
    height = blur(height, 2.4)
    gy, gx = np.gradient(height * SS)
    nz = 1 / np.sqrt(gx * gx + gy * gy + 1)
    nx, ny = -gx * nz, -gy * nz

    lx, ly, lz = np.array([-0.44, -0.62, 0.65]) / np.linalg.norm([-0.44, -0.62, 0.65])
    ndl = nx * lx + ny * ly + nz * lz
    wrap = np.clip((ndl + 0.35) / 1.35, 0, 1)            # light wraps round, as in wax

    cream = np.array([0.985, 0.962, 0.930])   # a touch off white, so the gloss can be whiter
    blush = np.array([1.00, 0.80, 0.66]) if not dark else np.array([0.98, 0.74, 0.58])
    body = mix(np.broadcast_to(blush, (N, N, 3)), np.broadcast_to(cream, (N, N, 3)), smooth(0.10, 0.62, wrap))
    body = body * (0.86 + 0.16 * smooth(0.2, 1.0, wrap))[..., None]

    # Coral bounced back up onto the edges that face down and away.
    bounce = np.clip(ny * 0.8 + nx * 0.35, 0, 1) ** 1.3 * (1 - nz ** 2) ** 0.5
    body = body + (np.array([1.0, 0.42, 0.16]) - body) * (bounce * 0.70)[..., None]

    # The top face: almost flat, a touch brighter toward the light.
    face = smooth(0.75, 1.0, edge)
    tilt = 0.035 * (0.5 - (xs * 0.45 + ys * 0.55) * 1.0)
    body = body + (tilt * face)[..., None]

    # Gloss: a sharp glint along the lit edge, and a broad soft sheen.
    hx, hy, hz = lx, ly, lz + 1
    hn = math.sqrt(hx * hx + hy * hy + hz * hz)
    ndh = np.clip((nx * hx + ny * hy + nz * hz) / hn, 0, 1)
    rim = (1 - nz ** 2)                                   # only where it curves
    body = body + (ndh ** 34 * 1.60 * smooth(0.02, 0.20, rim))[..., None]
    body = body + (ndh ** 8 * 0.20 * smooth(0.0, 0.5, rim))[..., None]

    # A soft window of light lying on the top face, upper left.
    win = np.exp(-(((xs - 0.40) / 0.20) ** 2 + ((ys - 0.35) / 0.12) ** 2) ** 1.4)
    body = body + (win * 0.11 * face)[..., None]

    out = mix(ground, np.clip(body, 0, 1), cover)
    img = Image.fromarray((np.clip(out, 0, 1) * 255 + 0.5).astype(np.uint8), "RGB")
    return img.resize((SIZE, SIZE), Image.LANCZOS)


def rounded(img, size):
    """The icon at `size`, corners cut the way iOS cuts them, on transparency."""
    n = size * 4
    ys, xs = np.mgrid[0:n, 0:n].astype(np.float32)
    u, v = (xs + 0.5) / n * 2 - 1, (ys + 0.5) / n * 2 - 1
    mask = Image.fromarray((((np.abs(u) ** 5 + np.abs(v) ** 5) <= 1) * 255).astype(np.uint8))
    out = img.convert("RGBA").resize((n, n), Image.LANCZOS)
    out.putalpha(mask)
    return out.resize((size, size), Image.LANCZOS)


def write_web(light):
    """The website's copies: the favicon and the brand mark (rounded, on
    transparency) and the touch icon (square; the phone rounds it)."""
    docs = ROOT / "docs"
    rounded(light, 64).save(docs / "favicon.png")
    rounded(light, 192).save(docs / "img/mark-192.png")
    rounded(light, 512).save(docs / "img/mark-512.png")
    light.resize((180, 180), Image.LANCZOS).save(docs / "img/apple-touch-icon.png")


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--out", type=pathlib.Path, help="write here instead of the asset catalog and Branding/")
    args = ap.parse_args()
    light, dark = render(False), render(True)
    if args.out:
        args.out.mkdir(parents=True, exist_ok=True)
        light.save(args.out / "icon-light.png"); dark.save(args.out / "icon-dark.png")
    else:
        cat = ROOT / "App/Assets.xcassets/AppIcon.appiconset"
        light.save(cat / "icon-light.png"); dark.save(cat / "icon-dark.png")
        light.save(ROOT / "Branding/icon-light-1024.png"); dark.save(ROOT / "Branding/icon-dark-1024.png")
        write_web(light)
    print("wrote", "icon-light.png", light.size, "icon-dark.png", dark.size)
