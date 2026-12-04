#!/usr/bin/env python3
"""Pinch the Explore gallery in the Simulator and check every frame.

Each scenario relaunches a DEBUG build with the zoom probe
(`-cominavi-debug-zoom-probe`), drives real touches, copies the probe log to
the output folder and checks it with zoom-probe-analyze.py:

    export COMINAVI_SIM_UDID=<udid>
    python3 -I Scripts/sim/zoom-probe-run.py --out build/zoom-probe            # every scenario
    python3 -I Scripts/sim/zoom-probe-run.py --out build/zoom-probe top bottom # some
    python3 -I Scripts/sim/zoom-probe-run.py --record ...                      # + MP4 per scenario

Touches come from AXe (`gesture pinch`, `gesture two-finger-swipe`). The
`stagger` and `xcuitest` scenarios need the XCUITest driver
(`Scripts/sim/cominavi-sim driver start`): AXe holds one retained contact at
a time, so lifting one finger of a pinch goes through the driver's `touches`
command, and `xcuitest` uses XCUIElement.pinch.

Build and install the app first (`Scripts/sim/cominavi-sim build install`).
Exit status: 0 when every scenario passes, 1 otherwise.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

BUNDLE = "llc.mikunet.cominavi.debug"
SCRIPT_DIR = Path(__file__).resolve().parent
ARGUMENTS = [
    "-cominavi-demo-data",
    "-cominavi-ui-testing-hide-debugger",
    "-AppleLanguages", "(en)",
    "-AppleLocale", "en_US",
    "-cominavi-ui-testing-initial-tab", "explore",
    "-cominavi-debug-zoom-probe",
]
# Seconds to wait after a gesture for its settle and the probe's quiet tail.
SETTLE = 1.4


def run(*command: str, check: bool = True, quiet: bool = False) -> str:
    result = subprocess.run(command, capture_output=True, text=True)
    if check and result.returncode != 0:
        raise SystemExit(f"{' '.join(command)} failed:\n{result.stdout}{result.stderr}")
    if not quiet and result.stderr.strip() and result.returncode != 0:
        print(result.stderr.strip(), file=sys.stderr)
    return result.stdout


class Simulator:
    def __init__(self, udid: str, overlay: bool) -> None:
        self.udid = udid
        self.overlay = overlay

    def launch(self) -> Path:
        arguments = ARGUMENTS + (["-cominavi-debug-zoom-overlay"] if self.overlay else [])
        run("xcrun", "simctl", "terminate", self.udid, BUNDLE, check=False, quiet=True)
        run("xcrun", "simctl", "launch", self.udid, BUNDLE, *arguments)
        container = Path(run("xcrun", "simctl", "get_app_container", self.udid, BUNDLE, "data").strip())
        latest = container / "Library/Caches/zoom-probe/latest.txt"
        deadline = time.time() + 30
        started = time.time()
        while time.time() < deadline:
            if latest.exists() and latest.stat().st_mtime >= started - 1:
                break
            time.sleep(0.2)
        else:
            raise SystemExit("the app did not start the zoom probe; is this a DEBUG build?")
        # Let the first covers load before touching.
        time.sleep(4)
        return Path(latest.read_text().strip())

    def axe(self, *arguments: str) -> None:
        # The Simulator now and then refuses a gesture that starts right
        # after another one ends; nothing was sent, so it is safe to repeat.
        command = ["axe", *arguments, "--udid", self.udid]
        for attempt in range(4):
            result = subprocess.run(command, capture_output=True, text=True)
            if result.returncode == 0:
                return
            if "refused" not in result.stdout + result.stderr or attempt == 3:
                raise SystemExit(f"{' '.join(command)} failed:\n{result.stdout}{result.stderr}")
            time.sleep(0.5)

    def pinch(self, scale: float, x: float, y: float, radius: float, duration: float) -> None:
        self.axe(
            "gesture", "pinch", "--scale", f"{scale}", "-x", f"{x}", "-y", f"{y}",
            "--radius", f"{radius}", "--duration", f"{duration}", "--delta", "1",
        )

    def two_finger_swipe(self, start, start2, end, end2, duration: float) -> None:
        self.axe(
            "gesture", "two-finger-swipe",
            "-x", f"{start[0]}", "-y", f"{start[1]}", "--x2", f"{start2[0]}", "--y2", f"{start2[1]}",
            "--end-x", f"{end[0]}", "--end-y", f"{end[1]}",
            "--end-x2", f"{end2[0]}", "--end-y2", f"{end2[1]}",
            "--duration", f"{duration}", "--delta", "1",
        )

    def scroll(self, direction: str, distance: float = 0.6) -> None:
        self.axe("gesture", f"scroll-{direction}", "--distance", f"{distance}")


class Driver:
    """The XCUITest driver from Scripts/sim/cominavi-sim."""

    def __init__(self) -> None:
        self.tool = SCRIPT_DIR / "cominavi-sim"

    def available(self) -> bool:
        return subprocess.run(
            [str(self.tool), "driver", "cmd", "ping"], capture_output=True, text=True
        ).returncode == 0

    def command(self, *words: str) -> str:
        result = subprocess.run(
            [str(self.tool), "driver", "cmd", *words], capture_output=True, text=True
        )
        if result.returncode != 0:
            raise SystemExit(f"driver {' '.join(words)} failed: {result.stdout}{result.stderr}")
        return result.stdout.strip()

    def touches(self, fingers: list[list[list[float]]], folder: Path, name: str) -> None:
        path = folder / f"{name}.touches.json"
        path.write_text(json.dumps({"fingers": fingers}))
        self.command("touches", str(path.resolve()))


def finger(points: list[tuple[float, float, float]], rate: float = 120) -> list[list[float]]:
    """Samples a finger along straight segments between (seconds, x, y)
    points at `rate` per second."""
    samples: list[list[float]] = []
    for (t0, x0, y0), (t1, x1, y1) in zip(points, points[1:]):
        steps = max(1, round((t1 - t0) * rate))
        for step in range(steps):
            f = step / steps
            samples.append([round(t0 + (t1 - t0) * f, 4), x0 + (x1 - x0) * f, y0 + (y1 - y0) * f])
    t, x, y = points[-1]
    samples.append([t, x, y])
    return samples


# Each scenario: (needs the driver, steps). A step gets the simulator, the
# driver and the output folder.
def top(sim, driver, out):
    sim.pinch(0.6, 201, 480, 120, 1.2)    # slow, 2 -> 3
    time.sleep(SETTLE)
    sim.pinch(0.35, 201, 480, 150, 0.25)  # fast, -> 5 and past it
    time.sleep(SETTLE)
    sim.pinch(1.8, 150, 420, 60, 1.2)     # slow back in
    time.sleep(SETTLE)
    sim.pinch(3.2, 250, 560, 40, 0.25)    # fast, -> 1 and past it
    time.sleep(SETTLE)
    sim.pinch(6.0, 201, 500, 25, 0.9)     # rubber band past 1 column
    time.sleep(SETTLE)
    sim.pinch(0.12, 201, 500, 170, 0.9)   # all the way out and past 5
    time.sleep(SETTLE)


def middle(sim, driver, out):
    for _ in range(4):
        sim.scroll("down", 0.6)
        time.sleep(0.8)
    time.sleep(1.5)
    sim.pinch(0.45, 110, 380, 90, 0.8)
    time.sleep(SETTLE)
    sim.pinch(2.4, 250, 640, 50, 0.8)
    time.sleep(SETTLE)
    sim.pinch(0.5, 201, 300, 120, 0.3)
    time.sleep(SETTLE)
    sim.pinch(2.2, 201, 700, 55, 0.3)
    time.sleep(SETTLE)


def bottom(sim, driver, out):
    # Five columns make the grid short enough to reach its end quickly.
    sim.pinch(0.3, 201, 480, 160, 0.6)
    time.sleep(SETTLE)
    for _ in range(14):
        sim.scroll("down", 0.9)
        time.sleep(0.25)
    time.sleep(2.5)
    sim.pinch(2.5, 201, 650, 50, 0.9)     # in near the end
    time.sleep(SETTLE)
    sim.pinch(0.4, 201, 400, 130, 0.9)    # out at the end
    time.sleep(SETTLE)
    sim.pinch(1.6, 120, 720, 60, 0.4)
    time.sleep(SETTLE)


def pan(sim, driver, out):
    # Two fingers moving together, then a pinch that also pans.
    sim.two_finger_swipe((150, 640), (250, 640), (150, 340), (250, 340), 0.8)
    time.sleep(SETTLE)
    sim.two_finger_swipe((170, 420), (230, 420), (110, 640), (310, 660), 0.8)
    time.sleep(SETTLE)
    sim.two_finger_swipe((110, 300), (300, 380), (170, 560), (240, 600), 0.6)
    time.sleep(SETTLE)


def regrab(sim, driver, out):
    # A second pinch lands while the first one is still settling.
    sim.pinch(0.4, 201, 480, 140, 0.2)
    sim.pinch(2.2, 201, 520, 50, 0.4)
    time.sleep(SETTLE)
    sim.pinch(2.0, 160, 450, 60, 0.2)
    sim.pinch(0.6, 230, 560, 110, 0.3)
    time.sleep(SETTLE)


def stagger(sim, driver, out):
    # One finger lifts while the other keeps panning.
    driver.touches([
        finger([(0, 150, 450), (0.5, 110, 400), (0.5, 110, 400)]),
        finger([(0, 250, 550), (0.5, 290, 600), (1.1, 230, 700)]),
    ], out, "stagger-lift-first")
    time.sleep(SETTLE)
    # The other finger lifts first, then the remaining one pans and a new
    # finger lands and pinches with it.
    driver.touches([
        finger([(0, 160, 420), (0.4, 200, 470), (0.8, 260, 520), (1.4, 300, 560)]),
        finger([(0, 260, 560), (0.4, 220, 510), (0.45, 220, 510)]),
        finger([(0.8, 160, 380), (1.4, 120, 330)]),
    ], out, "stagger-lift-and-land")
    time.sleep(SETTLE)
    # Fingers lift 80 ms apart at the end of a fast pinch.
    driver.touches([
        finger([(0, 170, 460), (0.25, 120, 400), (0.33, 118, 398)]),
        finger([(0, 230, 540), (0.25, 280, 600)]),
    ], out, "stagger-release")
    time.sleep(SETTLE)


def xcuitest(sim, driver, out):
    driver.command("pinch", "0.4", "-1.5", "id", "explore-gallery")
    time.sleep(SETTLE)
    driver.command("pinch", "2.5", "1.5", "id", "explore-gallery")
    time.sleep(SETTLE)


SCENARIOS = {
    "top": (False, top),
    "middle": (False, middle),
    "bottom": (False, bottom),
    "pan": (False, pan),
    "regrab": (False, regrab),
    "stagger": (True, stagger),
    "xcuitest": (True, xcuitest),
}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("scenarios", nargs="*", help=f"some of: {', '.join(SCENARIOS)}")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--record", action="store_true", help="record an MP4 per scenario")
    parser.add_argument("--overlay", action="store_true", help="draw the probe's crosses")
    arguments = parser.parse_args()
    udid = os.environ.get("COMINAVI_SIM_UDID")
    if not udid:
        raise SystemExit("set COMINAVI_SIM_UDID")
    names = arguments.scenarios or list(SCENARIOS)
    unknown = [name for name in names if name not in SCENARIOS]
    if unknown:
        raise SystemExit(f"unknown scenarios: {', '.join(unknown)}; choose from {', '.join(SCENARIOS)}")
    arguments.out.mkdir(parents=True, exist_ok=True)
    sim = Simulator(udid, arguments.overlay)
    driver = Driver()
    failed = False
    for name in names:
        needs_driver, steps = SCENARIOS[name]
        if needs_driver and not driver.available():
            print(f"{name}: SKIPPED (start the driver: Scripts/sim/cominavi-sim driver start)")
            failed = True
            continue
        log = sim.launch()
        if needs_driver:
            driver.command("attach")
        recorder = None
        if arguments.record:
            recorder = subprocess.Popen(
                ["xcrun", "simctl", "io", udid, "recordVideo", "--codec", "h264", "--force",
                 str(arguments.out / f"{name}.mp4")],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )
            time.sleep(1.5)
        try:
            steps(sim, driver, arguments.out)
        finally:
            if recorder:
                recorder.send_signal(signal.SIGINT)
                recorder.wait(timeout=30)
        time.sleep(0.6)
        copy = arguments.out / f"{name}.jsonl"
        copy.write_bytes(log.read_bytes())
        report = subprocess.run(
            [sys.executable, "-I", str(SCRIPT_DIR / "zoom-probe-analyze.py"), str(copy),
             "--json", str(arguments.out / f"{name}.json")],
            capture_output=True, text=True,
        )
        (arguments.out / f"{name}.txt").write_text(report.stdout)
        print(report.stdout.strip())
        failed = failed or report.returncode != 0
    print("FAIL" if failed else "PASS")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
