#!/usr/bin/env python3
"""Draws the Pitch Party icons: the layered Apple TV icon and Top Shelf
images, and the iPhone icon.

    python3 PitchParty/Tools/make_icons.py

Writes TV/Assets.xcassets and Phone/Assets.xcassets.
"""
import json
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
TV = ROOT / "TV" / "Assets.xcassets"
BRAND = TV / "App Icon & Top Shelf Image.brandassets"
PHONE = ROOT / "Phone" / "Assets.xcassets"
INFO = {"author": "xcode", "version": 1}

GOLD = (255, 209, 64)
BLUE = (51, 168, 255)
PINK = (255, 84, 120)
WHITE = (255, 255, 255)

FONTS = [
    "/usr/share/fonts/opentype/inter/Inter-ExtraBold.otf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "/usr/share/fonts/truetype/freefont/FreeSansBold.ttf",
    "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
]


def font(size):
    for f in FONTS:
        if Path(f).exists():
            return ImageFont.truetype(f, size)
    return ImageFont.load_default()


def back(w, h):
    """Deep purple to magenta, lit from the top left."""
    small = Image.new("RGB", (64, 64))
    px = small.load()
    for y in range(64):
        for x in range(64):
            t = (x + y) / 126
            px[x, y] = (int(38 + 95 * t), int(16 + 8 * t), int(92 + 30 * t))
    img = small.resize((w, h), Image.BICUBIC)
    glow = Image.new("RGB", (w, h), (0, 0, 0))
    ImageDraw.Draw(glow).ellipse([-w * 0.2, -h * 0.5, w * 0.6, h * 0.6], fill=(60, 30, 110))
    return Image.blend(img, Image.composite(glow, img, glow.convert("L")).filter(ImageFilter.GaussianBlur(h // 6)), 0.5)


# (start, length, height) of each note bar, as fractions of the drawing box.
BARS = [(0.00, 0.16, 0.25, WHITE), (0.18, 0.12, 0.42, WHITE), (0.32, 0.20, 0.60, BLUE),
        (0.54, 0.12, 0.42, WHITE), (0.68, 0.32, 0.80, GOLD)]


def bars(w, h, box):
    """A rising run of note bars, like the ones you sing along to."""
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    x0, y0, bw, bh = box
    thick = bh * 0.13
    for start, length, height, colour in BARS:
        x = x0 + start * bw
        y = y0 + bh * (1 - height)
        alpha = 255 if colour != WHITE else 110
        d.rounded_rectangle([x, y - thick / 2, x + length * bw, y + thick / 2], radius=thick / 2, fill=colour + (alpha,))
    return img


def mic(w, h, cx, cy, final):
    """A handheld microphone, tilted, drawn from simple shapes."""
    size = final * 3  # drawn large, then shrunk, for smooth edges
    layer = Image.new("RGBA", (int(size * 2), int(size * 2)), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    c = size
    head = size * 0.30
    # Handle
    d.polygon([(c - head * 0.55, c - size * 0.05), (c + head * 0.55, c - size * 0.05),
               (c + head * 0.34, c + size * 0.78), (c - head * 0.34, c + size * 0.78)], fill=(235, 235, 245, 255))
    d.rounded_rectangle([c - head * 0.36, c + size * 0.70, c + head * 0.36, c + size * 0.82], radius=head * 0.12, fill=(200, 200, 215, 255))
    # Collar
    d.rounded_rectangle([c - head * 0.75, c - size * 0.16, c + head * 0.75, c - size * 0.02], radius=head * 0.15, fill=PINK + (255,))
    # Head
    d.ellipse([c - head, c - size * 0.16 - head * 1.75, c + head, c - size * 0.16 + head * 0.25], fill=WHITE + (255,))
    for i in range(-2, 3):
        y = c - size * 0.16 - head * 0.75 + i * head * 0.33
        half = (head ** 2 - (i * head * 0.33) ** 2) ** 0.5 * 0.82
        d.line([(c - half, y), (c + half, y)], fill=(190, 190, 210, 255), width=max(1, int(head * 0.06)))
    layer = layer.rotate(-24, resample=Image.BICUBIC).resize((int(final * 2), int(final * 2)), Image.LANCZOS)
    size = final
    shadow = Image.new("RGBA", layer.size, (0, 0, 0, 0))
    shadow.paste((0, 0, 0, 110), mask=layer.split()[3])
    shadow = shadow.filter(ImageFilter.GaussianBlur(size * 0.03))
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    off = int(size * 0.03)
    img.alpha_composite(shadow, (int(cx - size) + off, int(cy - size) + off))
    img.alpha_composite(layer, (int(cx - size), int(cy - size)))
    return img


def tv_middle(w, h):
    return bars(w, h, (w * 0.40, h * 0.16, w * 0.54, h * 0.42))


def tv_front(w, h):
    img = mic(w, h, w * 0.20, h * 0.50, h * 0.46)
    d = ImageDraw.Draw(img)
    f = font(int(h * 0.17))
    for i, word in enumerate(["PITCH", "PARTY"]):
        x, y = w * 0.40, h * (0.60 + 0.17 * i)
        d.text((x + h * 0.008, y + h * 0.008), word, font=f, fill=(0, 0, 0, 130))
        d.text((x, y), word, font=f, fill=WHITE + (255,) if i == 0 else GOLD + (255,))
    return img


def tv_flat(w, h):
    img = back(w, h).convert("RGBA")
    img.alpha_composite(tv_middle(w, h))
    img.alpha_composite(tv_front(w, h))
    return img.convert("RGB")


def write_json(path, obj):
    path.mkdir(parents=True, exist_ok=True)
    (path / "Contents.json").write_text(json.dumps(obj, indent=2) + "\n")


def imagestack(name, sizes):
    stack = BRAND / f"{name}.imagestack"
    layers = [("Front", tv_front), ("Middle", tv_middle), ("Back", back)]
    write_json(stack, {"info": INFO, "layers": [{"filename": f"{n}.imagestacklayer"} for n, _ in layers]})
    for n, draw in layers:
        layer = stack / f"{n}.imagestacklayer"
        write_json(layer, {"info": INFO})
        imgs = []
        for scale, w, h in sizes:
            fn = f"{n.lower()}{'' if scale == 1 else '@%dx' % scale}.png"
            (layer / "Content.imageset").mkdir(parents=True, exist_ok=True)
            draw(w, h).save(layer / "Content.imageset" / fn)
            imgs.append({"filename": fn, "idiom": "tv", "scale": f"{scale}x"})
        write_json(layer / "Content.imageset", {"images": imgs, "info": INFO})


def imageset(name, sizes):
    path = BRAND / f"{name}.imageset"
    path.mkdir(parents=True, exist_ok=True)
    imgs = []
    for scale, w, h in sizes:
        fn = f"{name.lower().replace(' ', '-')}{'' if scale == 1 else '@%dx' % scale}.png"
        tv_flat(w, h).save(path / fn)
        imgs.append({"filename": fn, "idiom": "tv", "scale": f"{scale}x"})
    write_json(path, {"images": imgs, "info": INFO})


def phone_icon(s=1024):
    img = back(s, s).convert("RGBA")
    img.alpha_composite(bars(s, s, (s * 0.44, s * 0.16, s * 0.46, s * 0.50)))
    img.alpha_composite(mic(s, s, s * 0.36, s * 0.56, s * 0.40))
    return img.convert("RGB")


def main():
    write_json(TV, {"info": INFO})
    write_json(BRAND, {
        "assets": [
            {"filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"},
            {"filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"},
            {"filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"},
            {"filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"},
        ],
        "info": INFO,
    })
    imagestack("App Icon", [(1, 400, 240), (2, 800, 480)])
    imagestack("App Icon - App Store", [(1, 1280, 768)])
    imageset("Top Shelf Image", [(1, 1920, 720), (2, 3840, 1440)])
    imageset("Top Shelf Image Wide", [(1, 2320, 720), (2, 4640, 1440)])

    write_json(PHONE, {"info": INFO})
    icon = PHONE / "AppIcon.appiconset"
    write_json(icon, {"images": [{"filename": "icon-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}], "info": INFO})
    phone_icon().save(icon / "icon-1024.png")
    print("wrote", TV.relative_to(ROOT.parent), "and", PHONE.relative_to(ROOT.parent))


if __name__ == "__main__":
    main()
