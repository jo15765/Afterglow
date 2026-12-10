"""Builds Afterglow TV's icon set from the owner-supplied logo
(assets/icon/logo_afterglow.webp, 2048x2048: gold "A" + play mark over
"AFTERGLOW IPTV" on a dark navy sunburst).

Run from the repo root:  python3 assets/icon/gen_afterglow.py
then:                    dart run flutter_launcher_icons
then (alpha variant):    python3 assets/icon/gen_alpha.py

Writes icon_flat / icon_background / icon_foreground (1024 px) and
tv_banner (1280x720) into assets/icon, plus the Android TV banner
drawables. The flat icon is the whole logo (it doubles as the in-app
splash/welcome logo); the adaptive foreground is just the "A" mark,
lifted by brightness the same way gen_from_logo.py lifted the old mark,
so round launcher masks never crop the wordmark.
"""
import numpy as np
from PIL import Image, ImageFilter

SRC = "assets/icon/logo_afterglow.webp"
N = 1024
# The "A" + play mark in the 2048px source (measured, incl. horizon arc).
MARK = (360, 260, 1720, 1440)


def backdrop(w, h):
    """Dark navy matching the source's corners, warm glow low-centre."""
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    r = np.hypot((x - w * 0.5) / w, (y - h * 1.05) / h * 1.1) / 0.95
    t = np.clip(1 - r, 0, 1) ** 2.0
    base = np.stack([10 + 6 * y / h, 12 + 5 * y / h, 34 + 10 * y / h], -1)
    glow = np.stack([t * 46, t * 26, t * 6], -1)
    return np.clip(base + glow, 0, 255)


def lifted_mark():
    src = Image.open(SRC).convert("RGB")
    scale = src.width / 2048
    box = tuple(round(v * scale) for v in MARK)
    crop = src.crop(box)
    rgb = np.asarray(crop, dtype=np.float32)
    lum = rgb.max(axis=2)
    t = np.clip((lum - 105) / (185 - 105), 0, 1)
    alpha = t * t * (3 - 2 * t)
    halo = Image.fromarray((alpha * 255).astype(np.uint8)).filter(
        ImageFilter.GaussianBlur(round(12 * scale)))
    halo = np.asarray(halo, dtype=np.float32) / 255 * 0.30
    return rgb, alpha, halo


def place(mark, size, fill):
    rgb, alpha, halo = mark
    h, w = alpha.shape
    s = size * fill / w
    nw, nh = round(w * s), round(h * s)
    ox, oy = (size - nw) // 2, (size - nh) // 2

    def fit(a, mode):
        img = Image.fromarray(np.clip(a, 0, 255).astype(np.uint8), mode)
        return np.asarray(img.resize((nw, nh), Image.LANCZOS), dtype=np.float32)

    out_rgb = np.zeros((size, size, 3), np.float32)
    out_a = np.zeros((size, size), np.float32)
    out_h = np.zeros((size, size), np.float32)
    out_rgb[oy:oy + nh, ox:ox + nw] = fit(rgb, "RGB")
    out_a[oy:oy + nh, ox:ox + nw] = fit(alpha * 255, "L") / 255
    out_h[oy:oy + nh, ox:ox + nw] = fit(halo * 255, "L") / 255
    return out_rgb, out_a, out_h


GLOW = np.array([255, 170, 50], np.float32)


def main():
    mark = lifted_mark()
    bg = backdrop(N, N)
    Image.fromarray(bg.astype(np.uint8)).save("assets/icon/icon_background.png")

    # Flat / iOS / desktop / in-app splash: the whole supplied logo.
    Image.open(SRC).convert("RGB").resize((N, N), Image.LANCZOS).save(
        "assets/icon/icon_flat.png")

    # Adaptive foreground: the "A" alone at ~62% (launchers mask the
    # centre, and vespertv_launcher.xml adds a further 16% inset).
    rgb, a, h = place(mark, N, 0.85)
    fa = np.clip(a + h * (1 - a), 0, 1)
    frgb = (rgb * a[..., None] + GLOW * (h * (1 - a))[..., None]) / np.maximum(fa, 1e-3)[..., None]
    Image.fromarray(np.dstack([np.clip(frgb, 0, 255), fa * 255]).astype(np.uint8),
                    "RGBA").save("assets/icon/icon_foreground.png")

    # TV banner 1280x720: whole logo fitted on its own blurred backdrop.
    src = Image.open(SRC).convert("RGB")
    ban_bg = src.resize((1280, 1280), Image.LANCZOS).crop(
        (0, 280, 1280, 1000)).filter(ImageFilter.GaussianBlur(18))
    ban_bg = Image.fromarray((np.asarray(ban_bg, np.float32) * 0.55).astype(np.uint8))
    ban_bg.paste(src.resize((720, 720), Image.LANCZOS), (280, 0))
    ban_bg.save("assets/icon/tv_banner.png")
    for dens, (w, h) in {"mdpi": (160, 90), "hdpi": (240, 135), "xhdpi": (320, 180),
                         "xxhdpi": (480, 270), "xxxhdpi": (640, 360)}.items():
        path = f"android/app/src/main/res/drawable-{dens}/vespertv_banner.png"
        try:
            cur = Image.open(path).size
        except OSError:
            cur = (w, h)
        ban_bg.resize(cur, Image.LANCZOS).save(path)
    print("afterglow icons written")


if __name__ == "__main__":
    main()
