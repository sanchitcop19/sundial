#!/usr/bin/env python3
"""Pack Sundial.icns from the committed icon-1024.png artwork.

The artwork itself (a minimalist amber sundial arc on deep navy) is
committed as icon-1024.png next to this script — it doubles as the
App Store listing art. This script downsamples it (via sips) into a
.iconset and packs Sundial.icns with iconutil; it does not redraw
the artwork.

    python3 Resources/make-icon.py
"""
import os, shutil, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
SOURCE = os.path.join(HERE, "icon-1024.png")


def resize(px, dest):
    subprocess.run(
        ["sips", "-z", str(px), str(px), SOURCE, "--out", dest],
        check=True, capture_output=True)


def main():
    out = subprocess.run(
        ["sips", "-g", "pixelWidth", "-g", "pixelHeight", SOURCE],
        check=True, capture_output=True, text=True).stdout
    if "pixelWidth: 1024" not in out:
        sys.exit(f"{SOURCE} is not 1024x1024:\n{out}")

    iconset = os.path.join(HERE, "Sundial.iconset")
    shutil.rmtree(iconset, ignore_errors=True)
    os.makedirs(iconset)

    for px in (16, 32, 128, 256, 512):
        resize(px, os.path.join(iconset, f"icon_{px}x{px}.png"))
        resize(px * 2, os.path.join(iconset, f"icon_{px}x{px}@2x.png"))

    icns = os.path.join(HERE, "Sundial.icns")
    subprocess.run(["iconutil", "-c", "icns", iconset, "-o", icns], check=True)
    shutil.rmtree(iconset, ignore_errors=True)
    print(f"wrote {icns} from {SOURCE}")


if __name__ == "__main__":
    sys.exit(main())
