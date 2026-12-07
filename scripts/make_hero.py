#!/usr/bin/env python3
"""Render the README hero from Glade/Glade.icon.

Usage: python3 scripts/make_hero.py

Writes docs/assets/icon.png (512 px) and docs/assets/hero.png (1280x640,
GitHub's social-preview size): the icon centered on a neutral off-white
background. The icon is rendered by Icon Composer's `ictool` (ships with
Xcode 27); if it is missing, the committed docs/assets/icon.png is reused.
Needs Pillow.
"""
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "docs" / "assets"
ICTOOL_CANDIDATES = [
    "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool",
    "/Applications/Xcode-beta.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool",
]
W, H = 1280, 640
BACKGROUND = (242, 242, 242)  # neutral off-white
ICON_SIZE = 260


def render_icon() -> Image.Image:
    out = ASSETS / "icon.png"
    tool = next((t for t in ICTOOL_CANDIDATES if Path(t).exists()), None)
    if tool is None:
        if not out.exists():
            raise SystemExit("ictool not found and no committed docs/assets/icon.png to fall back on")
        return Image.open(out).convert("RGBA")
    with tempfile.TemporaryDirectory() as tmp:
        raw = Path(tmp) / "icon.png"
        subprocess.run([tool, str(ROOT / "Glade" / "Glade.icon"), "--export-image", "--output-file", str(raw),
                        "--platform", "macOS", "--rendition", "Default", "--width", "1024", "--height", "1024",
                        "--scale", "1"], check=True, capture_output=True)
        # ictool writes 16-bit RGBA; sips converts it to 8-bit for Pillow.
        subprocess.run(["sips", "-s", "format", "png", str(raw), "--out", str(raw)], check=True, capture_output=True)
        img = Image.open(raw).convert("RGBA")
    img.resize((512, 512), Image.LANCZOS).save(out, optimize=True)
    return img


def main() -> None:
    ASSETS.mkdir(parents=True, exist_ok=True)
    icon = render_icon().resize((ICON_SIZE, ICON_SIZE), Image.LANCZOS)
    x0, y0 = (W - ICON_SIZE) // 2, (H - ICON_SIZE) // 2

    hero = Image.new("RGBA", (W, H), BACKGROUND + (255,))
    shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    mask = icon.getchannel("A").point(lambda v: 60 if v > 8 else 0)
    shadow.paste(Image.new("RGBA", icon.size, (0, 0, 0, 255)), (x0, y0 + 9), mask)
    hero = Image.alpha_composite(hero, shadow.filter(ImageFilter.GaussianBlur(16)))
    hero.alpha_composite(icon, (x0, y0))
    hero.convert("RGB").save(ASSETS / "hero.png", optimize=True)
    print("wrote docs/assets/hero.png and docs/assets/icon.png")


if __name__ == "__main__":
    main()
