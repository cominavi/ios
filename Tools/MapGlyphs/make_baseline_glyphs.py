#!/usr/bin/env python3
"""Write the bundled `Americana-Bold-LocalCJK` and `Americana-Regular-LocalCJK`
glyph ranges.

MapLibre Native 6 draws kana and kanji with the device's font and every
other character from the PBF glyphs. It places a local glyph lower than a
PBF glyph: the local baseline is about 12 of the 24 glyph units below the
PBF one, half an em. In a label that mixes both, such as "東4ホール", the
digit then stands above the kana like an exponent.

Each of these font stacks is the bundled Americana stack of the same weight
with every glyph moved down by that amount, so its Latin, digits and
punctuation share the baseline of the local CJK glyphs. `VectorVenueStyle`
gives them to the hall name layers and moves those labels up by the same
half em. A label in Latin script then draws where it did before, and a
label in kana and kanji draws where MapLibre GL JS draws it.

Run it again after the bundled Americana ranges change:

    python3 Tools/MapGlyphs/make_baseline_glyphs.py

Standard library only. The files are a few kilobytes each.
"""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
GLYPH_DIR = ROOT / "ComiNavi" / "Resources" / "MapGlyphs"
SOURCE_STACKS = ("Americana-Bold", "Americana-Regular")
# Keep in step with `VectorVenueStyle.localCJKFontStackSuffix`.
TARGET_SUFFIX = "-LocalCJK"
# Glyph units are 1/24 em. Keep in step with
# `VectorVenueStyle.localCJKBaselineShiftEm` (12 / 24 = 0.5).
BASELINE_SHIFT = 12


def read_varint(data: bytes, index: int) -> tuple[int, int]:
    result = shift = 0
    while True:
        byte = data[index]
        index += 1
        result |= (byte & 0x7F) << shift
        shift += 7
        if byte < 0x80:
            return result, index


def write_varint(value: int) -> bytes:
    out = bytearray()
    while True:
        byte = value & 0x7F
        value >>= 7
        if value:
            out.append(byte | 0x80)
        else:
            out.append(byte)
            return bytes(out)


def zigzag_decode(value: int) -> int:
    return (value >> 1) ^ -(value & 1)


def zigzag_encode(value: int) -> int:
    return (value << 1) ^ (value >> 63)


def fields(data: bytes):
    """Yields (field number, wire type, value) of one protobuf message."""
    index = 0
    while index < len(data):
        key, index = read_varint(data, index)
        number, wire = key >> 3, key & 7
        if wire == 0:
            value, index = read_varint(data, index)
        elif wire == 2:
            length, index = read_varint(data, index)
            value = data[index:index + length]
            index += length
        else:
            raise ValueError(f"unexpected wire type {wire}")
        yield number, wire, value


def encode(number: int, wire: int, value) -> bytes:
    key = write_varint((number << 3) | wire)
    if wire == 0:
        return key + write_varint(value)
    return key + write_varint(len(value)) + value


def shifted_glyph(glyph: bytes) -> bytes:
    # glyph: 1 id, 2 bitmap, 3 width, 4 height, 5 left, 6 top, 7 advance.
    out = bytearray()
    has_top = False
    for number, wire, value in fields(glyph):
        if number == 6:
            has_top = True
            value = zigzag_encode(zigzag_decode(value) - BASELINE_SHIFT)
        out += encode(number, wire, value)
    if not has_top:
        out += encode(6, 0, zigzag_encode(-BASELINE_SHIFT))
    return bytes(out)


def converted(data: bytes, target_stack: str) -> bytes:
    # glyphs: 1 fontstack. fontstack: 1 name, 2 range, 3 glyph.
    out = bytearray()
    for number, wire, stack in fields(data):
        if number != 1:
            out += encode(number, wire, stack)
            continue
        body = bytearray()
        for field, field_wire, value in fields(stack):
            if field == 1:
                value = target_stack.encode()
            elif field == 3:
                value = shifted_glyph(value)
            body += encode(field, field_wire, value)
        out += encode(1, 2, bytes(body))
    return bytes(out)


def main() -> int:
    for source_stack in SOURCE_STACKS:
        target_stack = source_stack + TARGET_SUFFIX
        sources = sorted(GLYPH_DIR.glob(f"{source_stack}.*.pbf"))
        if not sources:
            print(f"No {source_stack} ranges in {GLYPH_DIR}", file=sys.stderr)
            return 1
        for source in sources:
            glyph_range = source.name[len(source_stack) + 1:]
            target = GLYPH_DIR / f"{target_stack}.{glyph_range}"
            target.write_bytes(converted(source.read_bytes(), target_stack))
            print(target.relative_to(ROOT))
    return 0


if __name__ == "__main__":
    sys.exit(main())
