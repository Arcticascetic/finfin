#!/usr/bin/env python3
"""Generates all Android, iOS, Windows, and MSIX icon assets from a 1024x1024 PNG."""

import argparse
import os
import shutil
from PIL import Image

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def ensure_parent(path: str) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)


def save_resized_rgb(src: Image.Image, size: tuple[int, int], out_path: str) -> None:
    ensure_parent(out_path)
    resized = src.convert("RGB").resize(size, Image.Resampling.LANCZOS)
    resized.save(out_path, format="PNG", optimize=True)


def save_resized_rgba(src: Image.Image, size: tuple[int, int], out_path: str) -> None:
    ensure_parent(out_path)
    resized = src.convert("RGBA").resize(size, Image.Resampling.LANCZOS)
    resized.save(out_path, format="PNG", optimize=True)


def sample_brand_bg(src: Image.Image) -> tuple[int, int, int]:
    rgb = src.convert("RGB")
    px = rgb.getpixel((rgb.width // 2, rgb.height // 20))
    return (px[0], px[1], px[2])


def generate_all(src_path: str) -> None:
    src = Image.open(src_path).convert("RGBA")
    if src.width != src.height:
        side = min(src.width, src.height)
        left = (src.width - side) // 2
        top = (src.height - side) // 2
        src = src.crop((left, top, left + side, top + side))

    master_out = os.path.join(REPO_ROOT, "assets", "icon", "app_icon.png")
    ensure_parent(master_out)
    src.convert("RGB").resize((1024, 1024), Image.Resampling.LANCZOS).save(
        master_out, format="PNG", optimize=True
    )
    print(f"Saved master icon: {master_out}")

    # 1. Android legacy mipmaps
    android_res = os.path.join(REPO_ROOT, "android", "app", "src", "main", "res")
    android_sizes = {
        "mipmap-mdpi": 48,
        "mipmap-hdpi": 72,
        "mipmap-xhdpi": 96,
        "mipmap-xxhdpi": 144,
        "mipmap-xxxhdpi": 192,
    }
    for folder, px in android_sizes.items():
        save_resized_rgba(src, (px, px), os.path.join(android_res, folder, "ic_launcher.png"))

    # 2. Android adaptive icon (API 26+)
    bg_rgb = sample_brand_bg(src)
    bg_hex = f"#{bg_rgb[0]:02X}{bg_rgb[1]:02X}{bg_rgb[2]:02X}"

    # Center full icon cleanly inside 432x432 canvas (72% scale so safe zone preserves emblem)
    fg_canvas = Image.new("RGBA", (432, 432), (0, 0, 0, 0))
    inner = src.resize((340, 340), Image.Resampling.LANCZOS)
    fg_canvas.paste(inner, ((432 - 340) // 2, (432 - 340) // 2), inner)
    fg_out = os.path.join(android_res, "drawable-xxxhdpi", "ic_launcher_foreground.png")
    ensure_parent(fg_out)
    fg_canvas.save(fg_out, format="PNG", optimize=True)

    bg_xml = os.path.join(android_res, "values", "ic_launcher_background.xml")
    ensure_parent(bg_xml)
    with open(bg_xml, "w", encoding="utf-8") as f:
        f.write(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            "<resources>\n"
            f'    <color name="ic_launcher_background">{bg_hex}</color>\n'
            "</resources>\n"
        )

    anydpi_xml = os.path.join(android_res, "mipmap-anydpi-v26", "ic_launcher.xml")
    ensure_parent(anydpi_xml)
    with open(anydpi_xml, "w", encoding="utf-8") as f:
        f.write(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
            '    <background android:drawable="@color/ic_launcher_background" />\n'
            '    <foreground android:drawable="@drawable/ic_launcher_foreground" />\n'
            "</adaptive-icon>\n"
        )
    print(f"Saved Android legacy + adaptive icons (bg {bg_hex})")

    # 3. iOS AppIcon.appiconset (strictly opaque RGB PNGs, no alpha channel)
    ios_dir = os.path.join(
        REPO_ROOT, "ios", "Runner", "Assets.xcassets", "AppIcon.appiconset"
    )
    ios_specs = [
        ("Icon-App-20x20@1x.png", 20),
        ("Icon-App-20x20@2x.png", 40),
        ("Icon-App-20x20@3x.png", 60),
        ("Icon-App-29x29@1x.png", 29),
        ("Icon-App-29x29@2x.png", 58),
        ("Icon-App-29x29@3x.png", 87),
        ("Icon-App-40x40@1x.png", 40),
        ("Icon-App-40x40@2x.png", 80),
        ("Icon-App-40x40@3x.png", 120),
        ("Icon-App-60x60@2x.png", 120),
        ("Icon-App-60x60@3x.png", 180),
        ("Icon-App-76x76@1x.png", 76),
        ("Icon-App-76x76@2x.png", 152),
        ("Icon-App-83.5x83.5@2x.png", 167),
        ("Icon-App-1024x1024@1x.png", 1024),
    ]
    for name, px in ios_specs:
        save_resized_rgb(src, (px, px), os.path.join(ios_dir, name))
    print(f"Saved {len(ios_specs)} opaque iOS AppIcon PNGs")

    # 4. Windows multi-resolution ICO
    win_ico = os.path.join(REPO_ROOT, "windows", "runner", "resources", "app_icon.ico")
    ensure_parent(win_ico)
    ico_sizes = [(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]
    src_256 = src.convert("RGBA").resize((256, 256), Image.Resampling.LANCZOS)
    src_256.save(win_ico, format="ICO", sizes=ico_sizes)
    print(f"Saved Windows multi-size icon: {win_ico}")

    # 5. Windows MSIX logos
    msix_dir = os.path.join(REPO_ROOT, "windows", "packaging", "msix", "assets")
    save_resized_rgba(src, (50, 50), os.path.join(msix_dir, "StoreLogo.png"))
    save_resized_rgba(src, (44, 44), os.path.join(msix_dir, "Square44x44Logo.png"))
    save_resized_rgba(src, (150, 150), os.path.join(msix_dir, "Square150x150Logo.png"))
    wide = Image.new("RGB", (310, 150), bg_rgb)
    wide_icon = src.convert("RGB").resize((126, 126), Image.Resampling.LANCZOS)
    wide.paste(wide_icon, ((310 - 126) // 2, (150 - 126) // 2))
    ensure_parent(os.path.join(msix_dir, "Wide310x150Logo.png"))
    wide.save(os.path.join(msix_dir, "Wide310x150Logo.png"), format="PNG", optimize=True)
    print(f"Saved MSIX assets under: {msix_dir}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("source", help="Path to source 1024x1024 icon PNG")
    args = parser.parse_args()
    generate_all(args.source)
