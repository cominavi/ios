#!/usr/bin/env -S uv run --quiet --with numpy==2.3.5 --with pillow==12.0.0 python3
"""Find flicker in a Simulator screen recording.

A flicker is a short-lived frame: the screen changes and then, within a few
frames, returns close to what it showed before. Navigation and scrolling
change the screen and stay changed, so they do not count.

    xcrun simctl io <udid> recordVideo --codec h264 run.mp4   # Ctrl-C to stop
    Scripts/sim/flicker-scan.py run.mp4                         # report
    Scripts/sim/flicker-scan.py run.mp4 --out build/flicker      # + frames
    Scripts/sim/flicker-scan.py run.mp4 --crop 0,0.15,1,0.25     # one band

A small control (a skeleton row, a chip) changes only a few percent of the
whole screen. --crop limits the analysis to a region, given as x,y,width,height
fractions of the frame, so --threshold applies to that region.

For every event the report prints the time and how strongly the screen
flashed. With --out it writes one PNG per event that shows the frame before,
the transient frame(s), and the frame after, side by side, so a reader can see
what flashed without scrubbing the video.

Exit status: 0 when no event reaches --threshold, 1 when one does.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path

import numpy as np
from PIL import Image

WIDTH = 160  # analysis width in pixels; small is enough to see a flash


def frame_times(video: Path) -> list[float]:
    probe = subprocess.run(
        [
            "ffprobe", "-v", "error", "-select_streams", "v:0",
            "-show_entries", "frame=pts_time", "-of", "json", str(video),
        ],
        check=True, capture_output=True, text=True,
    )
    return [float(f["pts_time"]) for f in json.loads(probe.stdout)["frames"] if "pts_time" in f]


def frames(video: Path, width: int) -> tuple[np.ndarray, int, int]:
    probe = subprocess.run(
        [
            "ffprobe", "-v", "error", "-select_streams", "v:0",
            "-show_entries", "stream=width,height", "-of", "json", str(video),
        ],
        check=True, capture_output=True, text=True,
    )
    stream = json.loads(probe.stdout)["streams"][0]
    height = round(stream["height"] * width / stream["width"] / 2) * 2
    raw = subprocess.run(
        [
            "ffmpeg", "-v", "error", "-i", str(video), "-fps_mode", "passthrough",
            "-vf", f"scale={width}:{height}:flags=area", "-pix_fmt", "rgb24",
            "-f", "rawvideo", "-",
        ],
        check=True, capture_output=True,
    ).stdout
    count = len(raw) // (width * height * 3)
    return np.frombuffer(raw, np.uint8)[: count * width * height * 3].reshape(count, height, width, 3), width, height


def select_frames(video: Path, indexes: list[int], width: int) -> list[np.ndarray]:
    """Decode only the frames at `indexes`, at a size a person can read."""
    probe = subprocess.run(
        [
            "ffprobe", "-v", "error", "-select_streams", "v:0",
            "-show_entries", "stream=width,height", "-of", "json", str(video),
        ],
        check=True, capture_output=True, text=True,
    )
    stream = json.loads(probe.stdout)["streams"][0]
    height = round(stream["height"] * width / stream["width"] / 2) * 2
    chooser = "+".join(f"eq(n\\,{k})" for k in indexes)
    raw = subprocess.run(
        [
            "ffmpeg", "-v", "error", "-i", str(video), "-fps_mode", "passthrough",
            "-vf", f"select='{chooser}',scale={width}:{height}", "-pix_fmt", "rgb24",
            "-f", "rawvideo", "-",
        ],
        check=True, capture_output=True,
    ).stdout
    size = width * height * 3
    return [
        np.frombuffer(raw[k * size:(k + 1) * size], np.uint8).reshape(height, width, 3)
        for k in range(len(raw) // size)
    ]


def distance(a: np.ndarray, b: np.ndarray) -> float:
    """Share of pixels that changed visibly (0…1)."""
    delta = np.abs(a.astype(np.int16) - b.astype(np.int16)).max(axis=-1)
    return float((delta > 24).mean())


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("video", type=Path)
    parser.add_argument("--window", type=float, default=0.25,
                        help="longest flash to look for, in seconds (default 0.25)")
    parser.add_argument("--threshold", type=float, default=0.04,
                        help="share of the screen that must flash to report (default 0.04)")
    parser.add_argument("--settle", type=float, default=0.5,
                        help="how close the screen must return, as a share of the flash (default 0.5)")
    parser.add_argument("--out", type=Path, help="directory for one PNG strip per event")
    parser.add_argument("--crop", help="analyze only x,y,width,height (fractions of the frame)")
    args = parser.parse_args()

    times = frame_times(args.video)
    pixels, width, height = frames(args.video, WIDTH)
    count = min(len(times), len(pixels))
    if args.crop:
        x, y, w, h = (float(part) for part in args.crop.split(","))
        rows, cols = pixels.shape[1], pixels.shape[2]
        pixels = pixels[:, int(y * rows):int((y + h) * rows), int(x * cols):int((x + w) * cols)]
        if pixels.shape[1] == 0 or pixels.shape[2] == 0:
            parser.error("--crop selects no pixels")
    times, pixels = times[:count], pixels[:count]

    events = []
    i = 1
    while i < count - 1:
        jump = distance(pixels[i - 1], pixels[i])
        if jump < args.threshold:
            i += 1
            continue
        # Look ahead for the frame that comes back closest to the frame
        # before the jump, inside the window.
        best = None
        j = i + 1
        while j < count and times[j] - times[i] <= args.window:
            back = distance(pixels[i - 1], pixels[j])
            away = distance(pixels[i], pixels[j])
            if back <= jump * args.settle and away >= args.threshold:
                best = (j, back)
                break
            j += 1
        if best is None:
            i += 1
            continue
        j, back = best
        events.append({
            "start": round(times[i], 3),
            "duration": round(times[j] - times[i], 3),
            "flash": round(jump, 3),
            "residual": round(back, 3),
            "frames": [i - 1, i, j],
        })
        i = j + 1

    print(f"{args.video}: {count} frames over {times[-1] - times[0] if count else 0:.1f}s")
    for event in events:
        print(
            f"FLICKER at {event['start']:.3f}s for {event['duration'] * 1000:.0f}ms: "
            f"{event['flash'] * 100:.1f}% of the screen changed, {event['residual'] * 100:.1f}% after"
        )
    if not events:
        print("No flicker found.")

    if args.out and events:
        args.out.mkdir(parents=True, exist_ok=True)
        for n, event in enumerate(events):
            before, first, after = event["frames"]
            picks = [before] + list(range(first, after))[:4] + [after]
            strip = np.concatenate(select_frames(args.video, picks, 390), axis=1)
            path = args.out / f"flicker-{n:02d}-{event['start']:.2f}s.png"
            Image.fromarray(strip).save(path)
            print(f"  wrote {path} (frames {picks})")

    return 1 if events else 0


if __name__ == "__main__":
    sys.exit(main())
