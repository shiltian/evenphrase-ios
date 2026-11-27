#!/usr/bin/env python3
"""Generate EvenPhrase’s Icon Composer document and optional iOS PNG exports."""

import argparse
import json
from pathlib import Path
import subprocess


CANVAS = 1024
APP_ICON = Path(__file__).resolve().parents[1] / "EvenPhrase" / "AppIcon.icon"
RENDITIONS = ("Default", "Dark", "ClearLight", "ClearDark", "TintedLight", "TintedDark")

# A pair of equal strokes with tapered ends. The second is a half-turn of the first.
STROKE = (
    "M 207 485 C 224 386 306 325 425 325 H 638 "
    "C 708 325 765 302 810 262 Q 817 256 816 266 "
    "C 806 323 780 367 737 398 C 699 428 652 445 592 445 H 368 "
    "C 302 445 250 461 214 490 Q 204 498 207 485 Z"
)


def gradient(start, end):
    colors = []
    for color in (start, end):
        channels = [int(color[index:index + 2], 16) / 255 for index in (0, 2, 4)]
        colors.append("srgb:" + ",".join(f"{channel:.5f}" for channel in (*channels, 1)))
    return {"linear-gradient": colors}


def write_icon(icon):
    assets = icon / "Assets"
    assets.mkdir(parents=True, exist_ok=True)

    layers = []
    for name, color, angle in (("Upper Stroke", "#F8EED8", 0), ("Lower Stroke", "#AEBDFB", 180)):
        filename = name.lower().replace(" ", "-") + ".svg"
        center = CANVAS // 2
        svg = (
            f'<svg xmlns="http://www.w3.org/2000/svg" width="{CANVAS}" height="{CANVAS}" '
            f'viewBox="0 0 {CANVAS} {CANVAS}">\n'
            f'  <path d="{STROKE}" fill="{color}" transform="rotate({angle} {center} {center})"/>\n'
            "</svg>\n"
        )
        (assets / filename).write_text(svg, encoding="utf-8")
        layers.append({"name": name, "image-name": filename, "glass": True})

    document = {
        "fill-specializations": [
            {"value": gradient("354580", "1D254E")},
            {"appearance": "dark", "value": gradient("181F42", "0C1026")},
        ],
        "groups": [{
            "layers": layers,
            "lighting": "individual",
            "shadow": {"kind": "neutral", "opacity": 0.18},
        }],
        "supported-platforms": {"squares": ["iOS"]},
    }
    (icon / "icon.json").write_text(json.dumps(document, indent=2) + "\n", encoding="utf-8")


def export_variants(tool, icon, output_dir):
    output_dir.mkdir(parents=True, exist_ok=True)
    for rendition in RENDITIONS:
        subprocess.run([
            str(tool), str(icon), "--export-image",
            "--output-file", str(output_dir / f"EvenPhrase-{rendition}.png"),
            "--platform", "iOS", "--rendition", rendition,
            "--width", str(CANVAS), "--height", str(CANVAS), "--scale", "1",
            "--design-generation", "27",
        ], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=APP_ICON, help="Icon Composer document path")
    parser.add_argument("--export-dir", type=Path, help="Also render all six iOS appearances as PNGs")
    args = parser.parse_args()
    if args.output.suffix != ".icon":
        parser.error("--output must be an .icon document")

    if args.export_dir:
        developer = Path(subprocess.check_output(["xcode-select", "-p"], text=True).strip())
        tool = developer.parent / "Applications/Icon Composer.app/Contents/Executables/ictool"
        if not tool.is_file():
            parser.error("PNG exports require an active Xcode installation with Icon Composer")

    write_icon(args.output)
    if args.export_dir:
        export_variants(tool, args.output, args.export_dir)


if __name__ == "__main__":
    main()
