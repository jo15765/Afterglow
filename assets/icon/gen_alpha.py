"""Alpha build look (owner, 2026-12-04: the alpha installs beside VesperTV):
the same gold V on red, and an ALPHA tag on the TV banner, so testers can't
mix the two apps up on a launcher.

Run from the repo root:  python assets/icon/gen_alpha.py
Writes (next to the regular ones, never over them):
  android/app/src/main/res/drawable-*/ic_launcher_alpha_background.png
  android/app/src/main/res/drawable-*/vespertv_alpha_banner.png
  android/app/src/main/res/mipmap-*/vespertv_alpha_launcher.png
  (mipmap-anydpi-v26/vespertv_alpha_launcher.xml is written by hand.)
"""
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFont

RES = Path('android/app/src/main/res')
RED = (150, 18, 30)
FONT = 'C:/Windows/Fonts/arialbd.ttf'


def reddened(img: Image.Image, strength: float = 0.9) -> Image.Image:
    """Dark parts go red; the gold V (bright) stays gold."""
    rgb = img.convert('RGB')
    lum = rgb.convert('L')
    # Mask: 255 where dark, 0 where bright.
    mask = lum.point(lambda v: int(max(0.0, 1.0 - v / 140.0) * 255 * strength))
    red = Image.new('RGB', rgb.size, RED)
    shaded = ImageChops.multiply(red, Image.new('RGB', rgb.size, (255, 255, 255)))
    # Keep a little of the original gradient in the red.
    shaded = Image.blend(shaded, ImageChops.add(rgb, red), 0.35)
    return Image.composite(shaded, rgb, mask)


def font(size: int) -> ImageFont.FreeTypeFont:
    try:
        return ImageFont.truetype(FONT, size)
    except OSError:
        return ImageFont.load_default()


def alpha_banner(img: Image.Image) -> Image.Image:
    out = img.convert('RGB').copy()
    w, h = out.size
    draw = ImageDraw.Draw(out)
    f = font(int(h * 0.105))
    text = 'ALPHA'
    tw = draw.textlength(text, font=f)
    pad_x, pad_y = h * 0.045, h * 0.022
    box_h = h * 0.105 + pad_y * 2
    right = w * 0.94
    top = h * 0.70
    box = (right - tw - pad_x * 2, top, right, top + box_h)
    draw.rounded_rectangle(box, radius=box_h / 2, fill=RED + (255,))
    draw.text((box[0] + pad_x, top + pad_y * 0.6), text, font=f,
              fill=(255, 255, 255))
    return out


def main():
    for d in sorted(RES.glob('drawable-*dpi')):
        bg = d / 'ic_launcher_background.png'
        if bg.exists():
            reddened(Image.open(bg)).save(d / 'ic_launcher_alpha_background.png')
        banner = d / 'vespertv_banner.png'
        if banner.exists():
            alpha_banner(Image.open(banner)).save(d / 'vespertv_alpha_banner.png')
    for d in sorted(RES.glob('mipmap-*dpi')):
        icon = d / 'vespertv_launcher.png'
        if icon.exists():
            reddened(Image.open(icon)).save(d / 'vespertv_alpha_launcher.png')
    print('alpha icons written')


if __name__ == '__main__':
    main()
