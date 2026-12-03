#!/usr/bin/env python3
"""Render captured terminal transcripts as PNGs using Pillow."""

import os
import textwrap
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont


DIRECTORY = Path(__file__).resolve().parents[1] / "screenshots"


def load_font(size):
    fonts = (
        "DejaVuSansMono.ttf",
        str(Path(os.environ.get("WINDIR", "C:/Windows")) / "Fonts" / "consola.ttf"),
        "/System/Library/Fonts/Menlo.ttc",
    )
    for name in fonts:
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    raise SystemExit("Install DejaVu Sans Mono or use a system with Consolas or Menlo.")


def line_color(line):
    if line.startswith(("$ ", "> ", "PS hw6> ")):
        return "#c5e2ff"
    if line.startswith(("< HTTP 4", "HTTP 4")):
        return "#ffb4ad"
    if line.startswith(("< HTTP 2", "HTTP 2", "Verified:")):
        return "#a9e7b8"
    return "#e1e8ee"


def render(transcript, font):
    lines = []
    wrapper = textwrap.TextWrapper(width=112, subsequent_indent="    ", replace_whitespace=False)
    for line in transcript.read_text(encoding="utf-8").splitlines():
        lines.extend((part, line_color(line)) for part in (wrapper.wrap(line) or [""]))

    line_height = 25
    width = max(640, int(max(font.getlength(line) for line, _ in lines)) + 56)
    height = 82 + len(lines) * line_height
    terminal = Image.new("RGB", (width, height), "#101820")
    draw = ImageDraw.Draw(terminal)
    draw.rectangle((0, 0, width, 42), fill="#213044")
    draw.text((28, 12), transcript.name, font=font, fill="#d5e0ec")
    for row, (line, color) in enumerate(lines):
        draw.text((28, 59 + row * line_height), line, font=font, fill=color)
    terminal.save(transcript.with_suffix(".png"), optimize=True)


if __name__ == "__main__":
    transcripts = sorted(DIRECTORY.rglob("*.log"))
    if not transcripts:
        raise SystemExit("Run capture_evidence.py first.")
    font = load_font(18)
    for transcript in transcripts:
        render(transcript, font)
