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
punctuation share the baseline of the local CJK glyphs. `LocalCJKBaseline`
gives them to every venue label with a kana or kanji. The label keeps its
offset, so its collision box and its local glyphs stay where they were and
the moved glyphs join them. A label without one keeps the plain stack.

Run it again after the bundled Americana ranges change:

    python3 Tools/MapGlyphs/make_baseline_glyphs.py

`--check` writes nothing and fails if a bundled file is not what the script
writes. `Scripts/check` runs it.

It leaves out the kana and kanji glyphs, which MapLibre never reads.
Standard library only.
"""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
GLYPH_DIR = ROOT / "ComiNavi" / "Resources" / "MapGlyphs"
SOURCE_STACKS = ("Americana-Bold", "Americana-Regular")
# Keep in step with `LocalCJKBaseline.fontStackSuffix`.
TARGET_SUFFIX = "-LocalCJK"
# Glyph units are 1/24 em. Keep in step with `LocalCJKBaseline.shiftEm`
# (12 / 24 = 0.5).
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


def drawn_locally(glyph: bytes) -> bool:
    """Whether MapLibre Native draws the glyph's character with the device's
    font and never reads it: `LocalCJKBaseline.hasLocalGlyph`."""
    for number, _, value in fields(glyph):
        if number == 1:
            return (0x3040 <= value <= 0x30FF or 0x4E00 <= value <= 0x9FFF
                    or 0xAC00 <= value <= 0xD7AF)
    return False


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
                if drawn_locally(value):
                    continue
                value = shifted_glyph(value)
            body += encode(field, field_wire, value)
        out += encode(1, 2, bytes(body))
    return bytes(out)


def expected_files() -> dict[Path, bytes] | None:
    """Each local-CJK file and its bytes, from the bundled Americana ranges."""
    files: dict[Path, bytes] = {}
    for source_stack in SOURCE_STACKS:
        target_stack = source_stack + TARGET_SUFFIX
        sources = sorted(GLYPH_DIR.glob(f"{source_stack}.*.pbf"))
        if not sources:
            print(f"No {source_stack} ranges in {GLYPH_DIR}", file=sys.stderr)
            return None
        for source in sources:
            glyph_range = source.name[len(source_stack) + 1:]
            target = GLYPH_DIR / f"{target_stack}.{glyph_range}"
            files[target] = converted(source.read_bytes(), target_stack)
    return files


def main(argv: list[str]) -> int:
    check = argv == ["--check"]
    if argv and not check:
        print("usage: make_baseline_glyphs.py [--check]", file=sys.stderr)
        return 2
    files = expected_files()
    if files is None:
        return 1
    if not check:
        for target, data in files.items():
            target.write_bytes(data)
            print(target.relative_to(ROOT))
        return 0
    problems = []
    for target, data in files.items():
        if not target.exists():
            problems.append(f"missing {target.relative_to(ROOT)}")
        elif target.read_bytes() != data:
            problems.append(f"stale {target.relative_to(ROOT)}")
    for stack in SOURCE_STACKS:
        for extra in sorted(GLYPH_DIR.glob(f"{stack}{TARGET_SUFFIX}.*.pbf")):
            if extra not in files:
                problems.append(f"no source range for {extra.relative_to(ROOT)}")
    for problem in problems:
        print(problem, file=sys.stderr)
    if problems:
        print("Run python3 Tools/MapGlyphs/make_baseline_glyphs.py", file=sys.stderr)
        return 1
    print(f"{len(files)} local-CJK glyph files match their Americana ranges")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
