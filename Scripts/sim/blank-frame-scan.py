#!/usr/bin/env python3
"""Find recorded frames in which the gallery draws nothing.

Reads a Simulator screen recording of the Explore gallery and measures, in
every recorded frame, how much the luma varies over the content area (below
the search field, above the tab bar): the spread between its darkest and
its lightest pixel (ffmpeg `signalstats` YMIN and YMAX). A frame that shows
cards has borders and text there, even when the last row of the list or a
small grid covers only a corner of it; a frame that shows only the
background (the grid masked away, or no cell drawn) is flat but for the
video's noise. The frames before the content area first keeps content for
a second (the app's launch and the catalog loading) are not counted.

    python3 -I Scripts/sim/blank-frame-scan.py run.mp4
    python3 -I Scripts/sim/blank-frame-scan.py run.mp4 --top 0.14 --bottom 0.88

Prints the blank frames with their times. Exit status: 0 when there are
none, 1 otherwise.
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
import tempfile
from pathlib import Path

# Below this spread (of 255) a frame's content area is background only.
FLAT_SPREAD = 40.0


def frame_times(video: Path) -> list[float]:
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "frame=pts_time",
         "-of", "csv=p=0", str(video)],
        capture_output=True, text=True, check=True,
    ).stdout.split()
    return [float(value.strip(",")) for value in out if value.strip(",")]


def spreads(video: Path, top: float, bottom: float) -> list[float]:
    """The YMAX - YMIN spread of each recorded frame's content area."""
    with tempfile.TemporaryDirectory() as folder:
        stats = Path(folder) / "stats.txt"
        chain = (
            f"crop=iw:ih*{bottom - top:.4f}:0:ih*{top:.4f},scale=320:-2,format=gray,signalstats,"
            f"metadata=print:file={stats}"
        )
        subprocess.run(
            ["ffmpeg", "-v", "fatal", "-y", "-i", str(video), "-fps_mode", "passthrough",
             "-vf", chain, "-f", "null", "-"],
            check=True,
        )
        text = stats.read_text()
    lows = [float(v) for v in re.findall(r"lavfi\.signalstats\.YMIN=([0-9.]+)", text)]
    highs = [float(v) for v in re.findall(r"lavfi\.signalstats\.YMAX=([0-9.]+)", text)]
    return [high - low for low, high in zip(lows, highs)]


def settled(times: list[float], values: list[float], hold: float = 1.0) -> int:
    """The first frame from which the content area keeps content for `hold`
    seconds."""
    start = None
    for index, spread in enumerate(values):
        if spread < FLAT_SPREAD:
            start = None
            continue
        if start is None:
            start = index
        if index < len(times) and times[index] - times[start] >= hold:
            return start
    return len(values)


def scan(video: Path, top: float = 0.14, bottom: float = 0.88) -> list[tuple[int, float, float]]:
    """(frame index, time, spread) of every blank frame."""
    times = frame_times(video)
    values = spreads(video, top, bottom)
    first = settled(times, values)
    return [
        (index, times[index] if index < len(times) else -1.0, spread)
        for index, spread in enumerate(values)
        if index >= first and spread < FLAT_SPREAD
    ]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("video", type=Path)
    parser.add_argument("--top", type=float, default=0.14, help="top of the content area, as a share of the height")
    parser.add_argument("--bottom", type=float, default=0.88, help="bottom of the content area")
    arguments = parser.parse_args()
    blank = scan(arguments.video, arguments.top, arguments.bottom)
    print(f"{arguments.video.name}: {len(blank)} blank frames")
    for index, time, spread in blank[:40]:
        print(f"  frame {index} at {time:.3f} s (spread {spread:.1f})")
    return 1 if blank else 0


if __name__ == "__main__":
    sys.exit(main())
