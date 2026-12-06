#!/usr/bin/env python3
"""Pinch the Explore gallery in the Simulator and check every frame.

Each scenario relaunches a DEBUG build with the zoom probe
(`-cominavi-debug-zoom-probe`), drives real touches, copies the probe log to
the output folder and checks it with zoom-probe-analyze.py:

    export COMINAVI_SIM_UDID=<udid>
    python3 -I Scripts/sim/zoom-probe-run.py --out build/zoom-probe            # every scenario
    python3 -I Scripts/sim/zoom-probe-run.py --out build/zoom-probe top bottom # some
    python3 -I Scripts/sim/zoom-probe-run.py --record ...                      # + MP4, scanned for blank frames
    python3 -I Scripts/sim/zoom-probe-run.py --reduce-motion --tag rm ...      # no overshoot allowed
    python3 -I Scripts/sim/zoom-probe-run.py --text-size accessibility-large --tag ax ...

Touches come from AXe (`gesture pinch`, `gesture two-finger-swipe`). The
`stagger`, `touch`, `xcuitest`, `landscape`, `outback`, `inout`, `asym` and
`sideways` scenarios need the XCUITest driver
(`Scripts/sim/cominavi-sim driver start`), and so do `pull` and `pull-end`:
AXe holds one retained contact at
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
        # Launch arguments of the current scenario.
        self.extra: list[str] = []
        # When the app was last launched.
        self.launched = 0.0

    @property
    def arguments(self) -> list[str]:
        return ARGUMENTS + (["-cominavi-debug-zoom-overlay"] if self.overlay else []) + self.extra

    def launch(self, wait: bool = True) -> None:
        """Relaunches the app; waits for the probe, which starts with the
        gallery, unless the scenario opens the gallery itself."""
        run("xcrun", "simctl", "terminate", self.udid, BUNDLE, check=False, quiet=True)
        self.launched = time.time()
        run("xcrun", "simctl", "launch", self.udid, BUNDLE, *self.arguments)
        if wait:
            self.wait_for_probe(self.launched)
            # The first touch after launch costs the main thread about 6 ms
            # outside the gallery (the first event through UIKit's touch
            # delivery, the accessibility client AXe connects and the debug
            # tools' event hook), and it would land in the first pinch
            # frame. A tap in the gap between the two columns the gallery
            # opens with, which touches no card, takes it first.
            self.axe("tap", "-x", "201", "-y", "600")
            time.sleep(1.5)

    def latest(self) -> Path:
        container = Path(run("xcrun", "simctl", "get_app_container", self.udid, BUNDLE, "data").strip())
        return container / "Library/Caches/zoom-probe/latest.txt"

    def wait_for_probe(self, started: float) -> None:
        deadline = time.time() + 30
        while time.time() < deadline:
            latest = self.latest()
            if latest.exists() and latest.stat().st_mtime >= started - 1:
                break
            time.sleep(0.2)
        else:
            raise SystemExit("the app did not start the zoom probe; is this a DEBUG build?")
        # Let the first covers load before touching.
        time.sleep(4)

    def log(self) -> Path:
        """The probe log of the running app (a relaunch starts a new one)."""
        return Path(self.latest().read_text().strip())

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
        """Moves through the list: "down" toward its end, "up" toward its top.

        AXe names its presets after the finger's direction, the opposite
        of the content's.
        """
        finger = {"down": "up", "up": "down"}[direction]
        self.axe("gesture", f"scroll-{finger}", "--distance", f"{distance}")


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


class StepFailed(Exception):
    """A scenario's step did not reach the state its next steps need; the
    scenario fails with the message, and its log is still checked."""


def rest_columns(sim, expected: int, step: str) -> None:
    """Fails the scenario unless the gallery rests at `expected` columns:
    the last frame the probe logged is at rest with that many."""
    last = None
    for line in sim.log().read_text().splitlines():
        if line.strip():
            last = json.loads(line)
    if not last or last.get("phase") != "rest" or last.get("restColumns") != expected:
        found = (last or {}).get("phase"), (last or {}).get("restColumns")
        raise StepFailed(f"{step}: expected the gallery at rest at {expected} columns, found {found}")


def finger(points: list[tuple[float, float, float]]) -> list[list[float]]:
    """A finger through (seconds, x, y) waypoints. The Simulator moves the
    touch in a straight line between waypoints in real time; dense samples
    instead play faster than their offsets, so give only the corners."""
    return [[t, x, y] for t, x, y in points]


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
    # Launched halfway through the catalog (see LAUNCH_ARGUMENTS); a fling
    # first, so the pinches follow a deceleration.
    sim.scroll("down", 0.6)
    time.sleep(2.0)
    sim.pinch(0.45, 110, 380, 90, 0.8)
    time.sleep(SETTLE)
    sim.pinch(2.4, 250, 640, 50, 0.8)
    time.sleep(SETTLE)
    sim.pinch(0.5, 201, 300, 120, 0.3)
    time.sleep(SETTLE)
    sim.pinch(2.2, 201, 700, 55, 0.3)
    time.sleep(SETTLE)


def bottom(sim, driver, out):
    # Launched at the end of the catalog (see LAUNCH_ARGUMENTS).
    sim.pinch(0.4, 201, 400, 130, 0.9)    # out at the end
    time.sleep(SETTLE)
    for _ in range(3):                    # against the end again
        sim.scroll("down", 0.6)
        time.sleep(0.4)
    time.sleep(2.0)
    sim.pinch(2.5, 201, 650, 50, 0.9)     # in at the end
    time.sleep(SETTLE)
    sim.pinch(0.5, 201, 760, 110, 0.3)    # fast out near the bottom edge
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
    # One finger lifts while the other keeps panning. The finger that stays
    # is listed first: listed after the one that lifts, the Simulator
    # reports it at the lifting finger's place and moves it along that
    # finger's path (the analyzer fails such input as a touch jump).
    driver.touches([
        finger([(0, 250, 550), (0.5, 290, 600), (1.1, 230, 700)]),
        finger([(0, 150, 450), (0.5, 110, 400)]),
    ], out, "stagger-lift-first")
    time.sleep(SETTLE)
    # The other finger lifts first, then the remaining one pans and a new
    # finger lands and pinches with it. The fingers are listed in the order
    # they land: the one that stays, the one that lifts, the one that lands
    # later. Listed before the one that lifts, the landing finger took its
    # place and the staying finger jumped 40 pt. In this order the
    # Simulator only adds the landing finger at its first point for an
    # instant when the other lifts, and no finger jumps.
    driver.touches([
        finger([(0, 160, 420), (0.4, 200, 470), (0.8, 260, 520), (1.4, 300, 560)]),
        finger([(0, 260, 560), (0.4, 220, 510), (0.45, 221, 511)]),
        finger([(0.8, 160, 380), (1.4, 120, 330)]),
    ], out, "stagger-lift-and-land")
    time.sleep(SETTLE)
    # Fingers lift 80 ms apart at the end of a fast pinch.
    driver.touches([
        finger([(0, 170, 460), (0.25, 120, 400), (0.33, 118, 398)]),
        finger([(0, 230, 540), (0.25, 280, 600)]),
    ], out, "stagger-release")
    time.sleep(SETTLE)


def touch(sim, driver, out):
    # A finger lands while the settle still moves: it holds the grid and
    # drags it, a quick tap only stops it, and neither opens a card.
    pinch = [
        finger([(0, 150, 450), (0.3, 110, 410)]),
        finger([(0, 250, 550), (0.3, 290, 590)]),
    ]
    # The driver lands a finger of the same command as the others lift:
    # the touch grabs the settle in its first frame. Drag up and flick: the
    # grid glides on and slows down like a scroll.
    driver.touches(pinch + [
        finger([(0.45, 200, 700), (0.75, 200, 450), (0.9, 200, 350)]),
    ], out, "touch-drag")
    time.sleep(SETTLE + 2.5)
    # A separate command lands later, while the settle runs. A tap on a
    # card only stops the settle.
    driver.touches(pinch, out, "touch-pinch")
    driver.touches([finger([(0, 200, 500), (0.06, 200, 500)])], out, "touch-tap")
    time.sleep(SETTLE)
    # A drag that starts during the settle, holds still, then lifts: no
    # fling from the earlier motion.
    driver.touches([
        finger([(0, 250, 550), (0.3, 300, 600)]),
        finger([(0, 150, 450), (0.3, 100, 400)]),
    ], out, "touch-pinch-out")
    driver.touches([finger([(0, 200, 400), (0.2, 200, 560), (0.7, 200, 561)])], out, "touch-hold")
    time.sleep(SETTLE)


def sideways(sim, driver, out):
    # Explore never scrolls sideways (the owner could drag the whole
    # gallery across for seconds after a zoom). A pinch out and back, and
    # as its fingers lift a finger lands and drags across, then flicks up
    # and across: it takes the settle and may move the grid only up and
    # down, and its glide too.
    pinch = [
        finger([(0, 150, 450), (0.3, 110, 410), (0.6, 140, 440)]),
        finger([(0, 250, 550), (0.3, 290, 590), (0.6, 260, 560)]),
    ]
    driver.touches(pinch + [
        finger([(0.75, 80, 600), (1.25, 300, 580), (1.35, 360, 480)]),
    ], out, "sideways-grab-drag")
    time.sleep(SETTLE + 2.5)
    # A pinch out, and a fast flick straight across that takes its settle.
    driver.touches([
        finger([(0, 160, 460), (0.3, 190, 490)]),
        finger([(0, 240, 540), (0.3, 210, 510)]),
        finger([(0.45, 60, 520), (0.57, 340, 522)]),
    ], out, "sideways-grab-flick")
    time.sleep(SETTLE + 2.5)
    # At rest: a slow drag across, then a flick across. The scroll view
    # moves nothing sideways and bounces nothing.
    driver.touches([finger([(0, 60, 500), (0.6, 340, 506), (0.8, 341, 506)])], out, "sideways-rest-drag")
    time.sleep(0.6)
    driver.touches([finger([(0, 340, 520), (0.1, 60, 524)])], out, "sideways-rest-flick")
    time.sleep(SETTLE)
    # Zoomed in to one column a card spans the grid. At rest a drag or a
    # flick across it, or two fingers moving across together, open no card
    # (the analyzer counts cards opened over the whole log): a drag across
    # is no tap, though the scroll view, which scrolls up and down only,
    # does not take it.
    # The flick above leaves the grid at 5 columns. The driver's two
    # fingers did not take it to 1 (the drags below then landed on a settle
    # at 5): an AXe pinch from 5 to past 1, and the column count checked at
    # rest before the drags.
    sim.pinch(6.0, 201, 500, 25, 0.9)
    time.sleep(SETTLE + 1.0)
    rest_columns(sim, 1, "sideways-one-column")
    driver.touches([finger([(0, 60, 500), (0.6, 340, 502), (0.8, 341, 502)])], out, "sideways-card-drag")
    time.sleep(0.8)
    driver.touches([finger([(0, 340, 520), (0.08, 60, 520)])], out, "sideways-card-flick")
    time.sleep(1.0)
    driver.touches([
        finger([(0, 100, 450), (0.4, 300, 450), (0.45, 300, 450)]),
        finger([(0, 100, 560), (0.4, 300, 560), (0.45, 300, 560)]),
    ], out, "sideways-two-fingers")
    time.sleep(SETTLE)


def pull(sim, driver, out):
    # At the top of the catalog a pinch out and back, and as its fingers
    # lift a finger lands and pulls the grid down 350 pt past its top: it
    # pulls against UIScrollView's rubber band, and the grid springs back
    # when it lifts. The zoom settles to rest under it meanwhile.
    pinch = [
        finger([(0, 150, 450), (0.3, 110, 410), (0.6, 140, 440)]),
        finger([(0, 250, 550), (0.3, 290, 590), (0.6, 260, 560)]),
    ]
    driver.touches(pinch + [
        finger([(0.65, 200, 300), (1.45, 200, 650), (1.85, 200, 651)]),
    ], out, "pull-top")
    time.sleep(SETTLE + 1.0)


def pull_end(sim, driver, out):
    # The same at the end of the catalog, pulling up past its end; then a
    # finger that takes a settle flicks toward the end: the glide slows
    # down, runs past the end and bounces back, as a scroll does.
    pinch = [
        finger([(0, 150, 500), (0.3, 110, 460), (0.6, 140, 490)]),
        finger([(0, 250, 600), (0.3, 290, 640), (0.6, 260, 610)]),
    ]
    driver.touches(pinch + [
        finger([(0.65, 200, 700), (1.45, 200, 350), (1.85, 200, 349)]),
    ], out, "pull-end")
    time.sleep(SETTLE + 1.0)
    driver.touches(pinch + [
        finger([(0.65, 200, 650), (0.75, 200, 450)]),
    ], out, "pull-end-flick")
    time.sleep(SETTLE + 1.0)


def accessibility(sim, driver, out):
    # At an accessibility text size Explore opens as a list; the gallery is
    # in the view options menu.
    sim.axe("tap", "--id", "explore-view-options-button", "--wait-timeout", "10", "--tap-style", "physical")
    time.sleep(1.0)
    sim.axe("tap", "--label", "Gallery", "--wait-timeout", "10", "--tap-style", "physical")
    sim.wait_for_probe(sim.launched)
    sim.pinch(0.5, 201, 480, 130, 0.8)    # 1 -> 2
    time.sleep(SETTLE)
    sim.pinch(0.45, 201, 480, 130, 0.3)   # fast -> 3 and on
    time.sleep(SETTLE)
    sim.pinch(3.0, 201, 520, 40, 0.8)     # back in, past 1
    time.sleep(SETTLE)


def xcuitest(sim, driver, out):
    # XCUIElement.pinch spans the element, and the gallery runs under the
    # tab bar, so pinch a card in the middle of the screen instead (the
    # demo data's third circle).
    card = "explore-gallery-circle-9721"
    driver.command("pinch", card, "0.4", "-1.5")
    time.sleep(SETTLE)
    driver.command("pinch", card, "2.5", "1.5")
    time.sleep(SETTLE)


def landscape(sim, driver, out):
    # Points follow the current orientation: the screen is 874 x 402 here.
    driver.command("orientation", "left")
    time.sleep(2.0)
    try:
        # The first pinch in landscape, near the top edge just under the
        # search field (which ends 132 pt down here; a pinch on it never
        # reaches the gallery). It builds the first cells since the
        # rotation, and the bars hold through it.
        sim.pinch(0.5, 437, 150, 90, 0.8)
        time.sleep(SETTLE)
        sim.pinch(2.2, 437, 240, 45, 0.8)
        time.sleep(SETTLE)
        sim.pinch(0.5, 437, 240, 90, 0.8)
        time.sleep(SETTLE)
        sim.pinch(2.2, 437, 240, 45, 0.8)
        time.sleep(SETTLE)
        # Turning the device while the settle runs ends the settle at rest.
        sim.pinch(0.45, 437, 240, 100, 0.25)
    finally:
        driver.command("orientation", "portrait")
    time.sleep(SETTLE + 1)


def outback(sim, driver, out):
    # At the top of the catalog: one gesture out past 5 columns and back to
    # 2 with the centroid still, over the first card's text block and then
    # over its cover. The 2-column grid must crossfade back in sharing the
    # card under the fingers.
    driver.touches([
        finger([(0, 40, 430), (1.0, 125, 430), (2.2, 40, 430), (2.5, 40, 430)]),
        finger([(0, 260, 430), (1.0, 175, 430), (2.2, 260, 430), (2.5, 260, 430)]),
    ], out, "outback-text")
    time.sleep(SETTLE)
    driver.touches([
        finger([(0, 40, 300), (1.0, 125, 300), (2.2, 40, 300), (2.5, 40, 300)]),
        finger([(0, 260, 300), (1.0, 175, 300), (2.2, 260, 300), (2.5, 260, 300)]),
    ], out, "outback-art")
    time.sleep(SETTLE)


def inout(sim, driver, out):
    # Out and back in one gesture: from 2 columns to about 4 and back to
    # 2 with the centroid still; the same with a drag in between; and in to
    # 1 column, a drag, and out to about 3.
    driver.touches([
        finger([(0, 150, 420), (0.6, 175, 455), (1.4, 142, 422), (1.7, 142, 422)]),
        finger([(0, 250, 540), (0.6, 225, 505), (1.4, 258, 538), (1.7, 258, 538)]),
    ], out, "inout-still")
    time.sleep(SETTLE)
    driver.touches([
        finger([(0, 150, 420), (0.6, 175, 455), (1.2, 175, 605), (2.0, 142, 572), (2.3, 142, 572)]),
        finger([(0, 250, 540), (0.6, 225, 505), (1.2, 225, 655), (2.0, 258, 688), (2.3, 258, 688)]),
    ], out, "inout-pan")
    time.sleep(SETTLE)
    driver.touches([
        finger([(0, 170, 470), (0.6, 110, 400), (1.2, 140, 300), (2.0, 185, 345), (2.3, 185, 345)]),
        finger([(0, 230, 530), (0.6, 290, 600), (1.2, 320, 500), (2.0, 255, 415), (2.3, 255, 415)]),
    ], out, "outin-pan")
    time.sleep(SETTLE)


def asym(sim, driver, out):
    # One finger still and the other closing on it and opening again; a
    # pinch held still in a crossfade before the fingers lift; a pinch
    # into the 3|4 crossfade, a finger lifting there and the other dragging
    # and flicking; and a two-finger drag that turns into a pinch.
    driver.touches([
        finger([(0, 120, 400), (2.2, 120, 400)]),
        finger([(0, 300, 640), (1.0, 170, 470), (2.0, 320, 660), (2.2, 320, 660)]),
    ], out, "asym")
    time.sleep(SETTLE)
    driver.touches([
        finger([(0, 140, 430), (0.5, 156, 452), (1.1, 156, 452)]),
        finger([(0, 260, 590), (0.5, 244, 568), (1.1, 244, 568)]),
    ], out, "hold-release")
    time.sleep(SETTLE)
    driver.touches([
        finger([(0, 160, 420), (0.8, 186, 470), (1.6, 186, 600), (1.8, 186, 380)]),
        finger([(0, 250, 600), (0.8, 220, 540), (1.0, 220, 540)]),
    ], out, "lift-in-band")
    time.sleep(SETTLE + 2.0)
    driver.touches([
        finger([(0, 150, 600), (0.25, 150, 450), (0.9, 100, 380), (1.1, 100, 380)]),
        finger([(0, 250, 640), (0.25, 250, 490), (0.9, 300, 560), (1.1, 300, 560)]),
    ], out, "pan-then-pinch")
    time.sleep(SETTLE)


def flick(sim, driver, out):
    # Very fast pinches both ways, then a fast pinch out whose settle is
    # grabbed by a pinch the other way while it crosses a crossfade.
    sim.pinch(0.7, 201, 480, 140, 0.08)
    time.sleep(SETTLE)
    sim.pinch(1.5, 201, 480, 90, 0.08)
    time.sleep(SETTLE)
    sim.pinch(0.45, 201, 480, 150, 0.2)
    time.sleep(0.12)
    sim.pinch(2.0, 201, 500, 60, 0.6)
    time.sleep(SETTLE)


# How many pinches each scenario's log must hold. A shortfall means a step
# missed the gallery (a swipe that starts on the tab bar switches tabs).
# The first swipe of "pan" moves both fingers together, which scrolls and
# never starts the pinch.
EXPECTED_GESTURES = {
    "top": 6, "middle": 4, "bottom": 4, "pan": 2, "regrab": 4,
    "stagger": 3, "touch": 6, "accessibility": 3, "xcuitest": 2, "landscape": 5,
    "outback": 2, "inout": 3, "asym": 4, "flick": 4, "sideways": 5,
    "pull": 2, "pull-end": 4,
}

# Simulator settings per scenario, set before its launch and reset after.
SCENARIO_SETTINGS = {
    "accessibility": (["--text-size", "accessibility-large"], ["--text-size", "large"]),
}

# Scenarios whose pinches reach the app whole before their first frame
# (XCUIElement.pinch): the analyzer exempts such a first frame from the
# frame budget there, and nowhere else.
WHOLE_PINCH_INPUT = {"xcuitest"}

# Scenarios that open the gallery themselves: the probe starts with it.
OPENS_GALLERY = {"accessibility"}

# Extra launch arguments per scenario: where in the catalog it starts.
LAUNCH_ARGUMENTS = {
    "middle": ["-cominavi-debug-zoom-probe-scroll-to", "0.5"],
    "bottom": ["-cominavi-debug-zoom-probe-scroll-to", "1"],
    "inout": ["-cominavi-debug-zoom-probe-scroll-to", "0.3"],
    "asym": ["-cominavi-debug-zoom-probe-scroll-to", "0.3"],
    "flick": ["-cominavi-debug-zoom-probe-scroll-to", "0.3"],
    "sideways": ["-cominavi-debug-zoom-probe-scroll-to", "0.3"],
    "pull-end": ["-cominavi-debug-zoom-probe-scroll-to", "1"],
}

SCENARIOS = {
    "top": (False, top),
    "middle": (False, middle),
    "bottom": (False, bottom),
    "pan": (False, pan),
    "regrab": (False, regrab),
    "stagger": (True, stagger),
    "touch": (True, touch),
    "accessibility": (False, accessibility),
    "xcuitest": (True, xcuitest),
    "landscape": (True, landscape),
    "outback": (True, outback),
    "inout": (True, inout),
    "asym": (True, asym),
    "flick": (False, flick),
    "sideways": (True, sideways),
    "pull": (True, pull),
    "pull-end": (True, pull_end),
}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("scenarios", nargs="*", help=f"some of: {', '.join(SCENARIOS)}")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--record", action="store_true", help="record an MP4 per scenario")
    parser.add_argument("--overlay", action="store_true", help="draw the probe's crosses")
    parser.add_argument(
        "--reduce-motion", action="store_true",
        help="turn Reduce Motion on for the run (off after) and fail on any overshoot",
    )
    parser.add_argument(
        "--text-size", help="Dynamic Type size for the run, e.g. accessibility-large (large after)",
    )
    parser.add_argument("--tag", default="", help="suffix for the output files")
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
    settings = []
    if arguments.reduce_motion:
        settings += ["--reduce-motion", "on"]
    if arguments.text_size:
        settings += ["--text-size", arguments.text_size]
    if settings:
        run("axe", "settings", "set", "--udid", udid, *settings)
    try:
        failed = run_scenarios(names, sim, driver, arguments, udid)
    finally:
        restore = []
        if arguments.reduce_motion:
            restore += ["--reduce-motion", "off"]
        if arguments.text_size:
            restore += ["--text-size", "large"]
        if restore:
            run("axe", "settings", "set", "--udid", udid, *restore)
    print("FAIL" if failed else "PASS")
    return 1 if failed else 0


def run_scenarios(names, sim, driver, arguments, udid) -> bool:
    failed = False
    for scenario in names:
        name = scenario + (f"-{arguments.tag}" if arguments.tag else "")
        needs_driver, steps = SCENARIOS[scenario]
        if needs_driver and not driver.available():
            print(f"{name}: SKIPPED (start the driver: Scripts/sim/cominavi-sim driver start)")
            failed = True
            continue
        settings = SCENARIO_SETTINGS.get(scenario)
        if settings:
            run("axe", "settings", "set", "--udid", udid, *settings[0])
        try:
            failed = run_scenario(scenario, name, needs_driver, steps, sim, driver, arguments, udid) or failed
        except SystemExit as error:
            # One scenario that cannot run does not stop the others.
            print(f"{name}: FAIL ({error})")
            failed = True
        finally:
            if settings:
                run("axe", "settings", "set", "--udid", udid, *settings[1])
    return failed


def run_scenario(scenario, name, needs_driver, steps, sim, driver, arguments, udid) -> bool:
    started = time.time()
    load_start = os.getloadavg()
    sim.extra = LAUNCH_ARGUMENTS.get(scenario, [])
    sim.launch(wait=scenario not in OPENS_GALLERY)
    if needs_driver:
        # XCUITest relaunches the app with these arguments when it cannot
        # see the running one.
        driver.command("attach", *sim.arguments)
        sim.wait_for_probe(started)
    recorder = None
    if arguments.record:
        recorder = subprocess.Popen(
            ["xcrun", "simctl", "io", udid, "recordVideo", "--codec", "h264", "--force",
             str(arguments.out / f"{name}.mp4")],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        time.sleep(1.5)
    step_failure = None
    try:
        steps(sim, driver, arguments.out)
    except StepFailed as failure:
        step_failure = str(failure)
    finally:
        if recorder:
            recorder.send_signal(signal.SIGINT)
            recorder.wait(timeout=30)
    time.sleep(0.6)
    copy = arguments.out / f"{name}.jsonl"
    copy.write_bytes(sim.log().read_bytes())
    report = subprocess.run(
        [sys.executable, "-I", str(SCRIPT_DIR / "zoom-probe-analyze.py"), str(copy),
         "--json", str(arguments.out / f"{name}.json")]
        + (["--reduce-motion"] if arguments.reduce_motion else [])
        + (["--whole-pinch-input"] if scenario in WHOLE_PINCH_INPUT else []),
        capture_output=True, text=True,
    )
    # Frame times depend on what else the Mac runs: other builds slow the
    # Simulator down, and so does a Mac that pages.
    load_end = os.getloadavg()
    output = (
        f"load average {load_start[0]:.2f} {load_start[1]:.2f} {load_start[2]:.2f} at the start, "
        f"{load_end[0]:.2f} {load_end[1]:.2f} {load_end[2]:.2f} at the end; {swap_usage()}\n"
    ) + report.stdout
    failed = report.returncode != 0
    results = json.loads((arguments.out / f"{name}.json").read_text())
    logged = sum(len(entries) for entries in results.values())
    # Frames over a 120 Hz frame's CPU that only open or close the search
    # field (the zoom's own work within its budget): what UIKit spends on
    # the bars, as in a scroll. Not failed, but counted here.
    bars_frames = [
        result.get("budget", {}) for entries in results.values() for result in entries
    ]
    bars_count = sum(budget.get("scrollBars", 0) for budget in bars_frames)
    bars_worst = max((budget.get("scrollBarsWorst", 0.0) for budget in bars_frames), default=0.0)
    output = output.replace(
        "\n", f"; bars frames over {1000 / 120:.2f} ms: {bars_count}, worst {bars_worst:.2f} ms\n", 1
    )
    if step_failure:
        output += f"FAIL: {step_failure}\n"
        failed = True
    elif logged != EXPECTED_GESTURES[scenario]:
        output += f"FAIL: {logged} pinches logged, {EXPECTED_GESTURES[scenario]} performed\n"
        failed = True
    if recorder:
        # The pixels, independently of the probe: no recorded frame shows
        # the content area empty.
        scan = subprocess.run(
            [sys.executable, "-I", str(SCRIPT_DIR / "blank-frame-scan.py"), str(arguments.out / f"{name}.mp4")],
            capture_output=True, text=True,
        )
        output += scan.stdout
        if scan.returncode != 0:
            output += "FAIL: the recording has blank frames\n"
            failed = True
    (arguments.out / f"{name}.txt").write_text(output)
    print(output.strip())
    return failed


def swap_usage() -> str:
    """The Mac's swap in use, as `sysctl vm.swapusage` reports it."""
    result = subprocess.run(["sysctl", "-n", "vm.swapusage"], capture_output=True, text=True)
    return "swap " + " ".join(result.stdout.split()) if result.returncode == 0 else "swap unknown"


if __name__ == "__main__":
    sys.exit(main())
