#!/usr/bin/env python3
"""Check an Explore gallery zoom probe log, frame by frame.

Launch a DEBUG build with `-cominavi-debug-zoom-probe`, pinch, then read the
log the app wrote to its caches folder:

    C=$(xcrun simctl get_app_container <udid> llc.mikunet.cominavi.debug data)
    python3 -I Scripts/sim/zoom-probe-analyze.py "$(cat $C/Library/Caches/zoom-probe/latest.txt)"

Each line of the log is one display frame, sampled after Core Animation
committed it (see `ExploreGalleryZoomProbe`). A gesture runs from the frame
with the `began` event to the frame after `settled`. For each gesture this
prints:

- anchor: the largest distance between the finger centroid (or the single
  touch) and where the content first under it is drawn, through the model
  and the presentation layer of every visible arrangement. Limit 0.5 pt.
- fingers: the largest distance between a touch and the content first under
  it, through the cells of every drawn arrangement. A similarity transform
  cannot follow a twist of the fingers, so a rotating pinch adds
  |angle| * distance / 2; that part is printed apart. In the rubber band
  the content lags the fingers by design; there the content is checked
  against the model's scale about the centroid. Limit 1 pt.
- lock: for every arrangement in the frame, from the frame it joins the
  zoom, the content it first drew under the centroid stays under the
  centroid (its pose against the centroid). Limit 0.5 pt. An arrangement
  never slides under the fingers.
- scale: the largest |m / (d / d0) - 1| outside the rubber band, and the
  largest distance from the rubber-banded scale inside it. Limit 0.5 %. A
  pair of touches that lands inside the band (a re-grab while the settle
  springs back) keeps the band's lag and counts as band frames.
- grab: a pinch that lands during a settle; the cells move by a similarity
  (residual limit 0.5 pt) no larger than twice the spring's last step.
- rebase: in a frame where a finger was lifted or added, the largest
  distance between where a cell is drawn and where the fingers' own motion
  in that frame puts it (each step with the same fingers down moves the
  grid with their centroid and, with two or more, scales it about it; the
  change itself moves nothing). Limit 0.5 pt.
- release: the largest distance between where a cell is drawn in the first
  settle frame and where the spring's own step from the release frame puts
  it. Limit 0.5 pt. `step` is that first step of the anchor, for scale.
  When the release itself draws the spring's first frame, the last pinch
  frame counts as the spring's start.
- clock: the spring's time in each settle frame against the display time
  since its start was on screen. The release frame either shows the last
  pinch update (drawn in that frame, spring time 0) or the spring one
  display frame on from the picture before it; later frames advance by the
  display time between them. Limit a quarter of a frame: a release frame
  that repeats the last pinch picture, or a frame that skips a step,
  fails. The display time is the one the app drew the frame for; a frame
  that reached the screen later than that (the main thread overran) is
  counted as late, with the missed frames. `steps` is the fastest cell's
  motion per frame around the release, for the report.
- travel: how far the spring moves the content under the fingers against
  how far a scroll view would: the arrangement it settles in, where the
  release found it, brought into its scroll range after a one-finger
  glide's projection. Off by more than 0.5 pt fails: the grid would slide
  after the fingers lift. `heaviestY` is what settling in the arrangement
  most on screen would need, for the report.
- crossfade: during a crossfade, how far the other arrangement draws the
  circle under the fingers from where the main one draws it, in points and
  in that arrangement's column pitch (reported).
- settle: the same for every later pair of settle frames; settle anchor:
  where the anchor is drawn against where the spring puts it. Limit 0.5 pt.
- hand-off: how far any cell moves between the last spring frame and the
  rest layout. Limit 1/3 pt (one pixel at 3x).
- after: changes after the settle (content offset, cell positions).
- counters between release and the end of the settle: reloads,
  reconfigures, full invalidations, placeholder flashes (a cell that drew a
  cover showing the loading fill again) must be 0; artwork requests may
  come only from cells built in that time (cells scrolling in); a cell that
  showed its cover at release must not show the loading fill after it.
- work: the main-thread time of the zoom's own frame work, cell builds
  included (max, p95); probe: the probe's own time per frame; missed:
  display frames without a sample during the pinch and the settle (the
  main thread was busy past a frame); late: frames that reached the screen
  after the display frame they were drawn for.
- opened: a card's detail page opened during the gesture. Fails: no
  scenario taps a card, and a touch that lands during a zoom never opens
  one.
- A settle that a new pinch interrupts is checked up to that pinch; one
  that a rotation ends (the viewport changes size) up to the rotation.
- overshoot: how far the spring carries the anchor (points) and the scale
  (percent) past the rest pose. With --reduce-motion any overshoot fails.

Exit status: 0 when every gesture passes, 1 otherwise.
"""

from __future__ import annotations

import argparse
import json
import math
import sys
from pathlib import Path

ANCHOR_LIMIT = 0.5
LOCK_LIMIT = 0.5
TRAVEL_LIMIT = 0.5
FINGER_LIMIT = 1.0
SCALE_LIMIT = 0.005
REBASE_LIMIT = 0.5
RELEASE_LIMIT = 0.5
SETTLE_LIMIT = 0.5
HANDOFF_LIMIT = 1 / 3 + 1e-6
VISIBLE_ALPHA = 0.01
REQUIRE_NO_OVERSHOOT = False


def dist(a, b) -> float:
    return math.hypot(a[0] - b[0], a[1] - b[1])


def load(path: Path) -> list[dict]:
    rows = []
    for number, line in enumerate(path.read_text().splitlines(), 1):
        line = line.strip()
        if not line:
            continue
        try:
            rows.append(json.loads(line))
        except json.JSONDecodeError as error:
            raise SystemExit(f"{path}:{number}: {error}")
    return rows


def split_gestures(rows: list[dict]) -> list[list[dict]]:
    gestures: list[list[dict]] = []
    current: list[dict] | None = None
    for row in rows:
        events = row.get("events") or []
        if "began" in events:
            if current:
                if "release" in events and events.index("release") < events.index("began"):
                    # A touch grabbed the zoom in the frame its release
                    # started the settle: the release ends the gesture before.
                    # (A pinch whose touches all came in one frame begins and
                    # releases in it, in that order.)
                    current.append(dict(
                        row, events=["release"], phase="handover", touches=[], centroid=None
                    ))
                    row = dict(row, events=[e for e in events if e != "release"])
                gestures.append(current)
            current = []
        if current is not None:
            current.append(row)
    if current:
        gestures.append(current)
    return gestures


def cells_by_path(row: dict) -> dict[tuple[int, int], list[float]]:
    return {(c[0], c[1]): c for c in row.get("cells", [])}


def percentile(values: list[float], q: float) -> float:
    if not values:
        return 0.0
    ordered = sorted(values)
    index = min(len(ordered) - 1, max(0, math.ceil(q * len(ordered)) - 1))
    return ordered[index]


def similarity_error(a: dict, b: dict) -> tuple[float, int]:
    """How far the cells of `b` are from `a`'s cells moved by the settle's
    own step from `a` to `b` (anchor translation plus scale about it)."""
    va, vb = a.get("settleValue"), b.get("settleValue")
    if va is None or vb is None:
        return 0.0, 0
    ratio = math.exp(vb[0] - va[0])
    worst = 0.0
    count = 0
    cells_a = cells_by_path(a)
    for path, cell in cells_by_path(b).items():
        before = cells_a.get(path)
        if before is None:
            continue
        for x, y in ((2, 3), (6, 7)):
            predicted = (
                vb[1] + ratio * (before[x] - va[1]),
                vb[2] + ratio * (before[y] - va[2]),
            )
            worst = max(worst, dist(predicted, (cell[x], cell[y])))
        count += 1
    return worst, count


def finger_motion(previous: list, changes: list, touches: list):
    """How the fingers move a point in a frame with changes of fingers:
    from the previous frame's touches through each change (touches before
    and after it, flattened) to this frame's. Each step with the same
    fingers down moves a point with their centroid and, with two or more,
    scales it about it; the frame's scale change `ratio` goes to the one
    pinching step, or is shared by their spreads (the rubber band scales
    less than the fingers). A change itself moves nothing."""
    def points(flat):
        if flat and not isinstance(flat[0], list):
            return [(flat[i], flat[i + 1]) for i in range(0, len(flat), 2)]
        return flat

    def centroid(group):
        return (sum(q[0] for q in group) / len(group), sum(q[1] for q in group) / len(group))

    def spread(group):
        c = centroid(group)
        return sum(dist(q, c) for q in group) / len(group)

    steps = []
    current = previous
    for before, after in changes:
        steps.append((current, points(before)))
        current = points(after)
    steps.append((current, touches))
    steps = [(a, b) for a, b in steps if a and b and len(a) == len(b)]

    def move(point, ratio):
        pinching = [i for i, (a, _) in enumerate(steps) if len(a) >= 2]
        scales = {}
        raw = {i: spread(steps[i][1]) / spread(steps[i][0]) for i in pinching
               if spread(steps[i][0]) > 0 and spread(steps[i][1]) > 0}
        if len(pinching) == 1:
            scales[pinching[0]] = ratio
        elif pinching and len(raw) == len(pinching):
            product = math.prod(raw.values())
            correction = (ratio / product) ** (1 / len(raw)) if product > 0 else 1.0
            scales = {i: k * correction for i, k in raw.items()}
        elif pinching:
            # Fingers reported on top of each other (the Simulator's
            # synthesized lifts): that step takes what the others leave.
            known = math.prod(raw.values())
            degenerate = [i for i in pinching if i not in raw]
            scales = dict(raw)
            for i in degenerate:
                scales[i] = (ratio / known) ** (1 / len(degenerate))
        x, y = point
        for i, (a, b) in enumerate(steps):
            ca, cb = centroid(a), centroid(b)
            k = scales.get(i, 1.0)
            x, y = cb[0] + k * (x - ca[0]), cb[1] + k * (y - ca[1])
        return (x, y)

    return move


def counter_delta(first: dict, last: dict, name: str) -> int:
    return int(last["counters"].get(name, 0) - first["counters"].get(name, 0))


def fit_similarity(a: dict, b: dict) -> tuple[float, float, int]:
    """Fits b = s * a + t over the cells both frames draw; returns the
    largest residual, the largest cell motion and the number of cells."""
    cells_a = cells_by_path(a)
    pairs = [
        (cells_a[path][2:4], cell[2:4])
        for path, cell in cells_by_path(b).items()
        if path in cells_a and cell[9] >= VISIBLE_ALPHA
    ]
    if len(pairs) < 2:
        return 0.0, 0.0, len(pairs)
    mean_a = [sum(p[0][k] for p in pairs) / len(pairs) for k in (0, 1)]
    mean_b = [sum(p[1][k] for p in pairs) / len(pairs) for k in (0, 1)]
    numerator = sum(
        (p[0][k] - mean_a[k]) * (p[1][k] - mean_b[k]) for p in pairs for k in (0, 1)
    )
    denominator = sum((p[0][k] - mean_a[k]) ** 2 for p in pairs for k in (0, 1)) or 1
    scale = numerator / denominator
    residual = max(
        dist(p[1], [mean_b[k] + scale * (p[0][k] - mean_a[k]) for k in (0, 1)]) for p in pairs
    )
    motion = max(dist(p[0], p[1]) for p in pairs)
    return residual, motion, len(pairs)


def release_stall(gesture: list[dict], release_index: int) -> dict:
    """The fastest visible cell's motion per display frame around the
    release, and whether one frame stopped while both neighbours moved."""
    window = gesture[max(0, release_index - 2):release_index + 3]

    def visible(row):
        return {(c[0], c[1]): c for c in row.get("cells", []) if c[9] >= VISIBLE_ALPHA}

    common = None
    for row in window:
        keys = set(visible(row))
        common = keys if common is None else common & keys
    if not common or len(window) < 3:
        return {"steps": [], "stall": False}
    times = sorted(b["t"] - a["t"] for a, b in zip(gesture, gesture[1:]) if b["t"] > a["t"])
    interval = times[len(times) // 2] if times else 1 / 60

    def motion(a, b, key):
        ca, cb = visible(a)[key], visible(b)[key]
        frames = max(round((b["t"] - a["t"]) / interval), 1)
        return math.hypot(cb[2] - ca[2], cb[3] - ca[3]) / frames

    best = max(common, key=lambda key: sum(motion(a, b, key) for a, b in zip(window, window[1:])))
    steps = [round(motion(a, b, best), 3) for a, b in zip(window, window[1:])]
    stall = any(
        steps[i - 1] > 1 and steps[i + 1] > 1 and steps[i] < 0.25 * min(steps[i - 1], steps[i + 1])
        for i in range(1, len(steps) - 1)
    )
    return {"steps": steps, "stall": stall}


def analyze(gesture: list[dict], previous: list[dict] | None = None, last: bool = True) -> dict:
    result: dict = {
        "frames": len(gesture),
        "firstFrame": gesture[0]["frame"],
        "failures": [],
    }
    fail = result["failures"]

    # Where in the content the gesture starts: 0 at the top, 1 at the end.
    first = gesture[0]
    if "contentHeight" in first:
        lowest = -first["insetTop"]
        highest = first["contentHeight"] + first["insetBottom"] - first["viewport"][1]
        if highest > lowest:
            result["startPosition"] = round((first["offsetY"] - lowest) / (highest - lowest), 3)

    # A pinch that lands during a settle takes the settle's state: the grab
    # frame moves the cells by a similarity no larger than the spring's
    # own steps.
    if previous and len(previous) >= 2 and previous[-1]["phase"] == "settle":
        residual, motion, cells = fit_similarity(previous[-1], gesture[0])
        _, last_step, _ = fit_similarity(previous[-2], previous[-1])
        result["grab"] = {
            "residual": round(residual, 4), "motion": round(motion, 3),
            "lastStep": round(last_step, 3), "cells": cells,
        }
        if residual > RELEASE_LIMIT:
            fail.append(f"grab frame not a similarity: {residual:.3f} pt")
        if motion > 2 * last_step + RELEASE_LIMIT:
            fail.append(f"grab jump {motion:.3f} pt after a spring step of {last_step:.3f} pt")

    pinch = [r for r in gesture if r["phase"] == "pinch"]
    anchor_error = 0.0
    finger_error = 0.0
    finger_twist = 0.0
    scale_error = 0.0
    band_error = 0.0
    band_frames = 0
    start_angle = None
    band_start = False
    for row in pinch:
        events = row.get("events") or []
        if "began" in events or "rebase" in events or row is pinch[0]:
            # A pair of touches that starts inside the rubber band (a re-grab
            # while the settle springs back from it) keeps the band's lag:
            # its scale follows the model, not d/d0.
            raw, drawn = row.get("rawLogWidth"), row.get("logWidth")
            band_start = raw is not None and drawn is not None and abs(raw - drawn) > 1e-6
            if band_start:
                result["bandStart"] = True
        centroid = row.get("centroid")
        if centroid:
            for layer in row.get("anchorLayers", []):
                anchor_error = max(
                    anchor_error,
                    dist(centroid, layer[1:3]),
                    dist(centroid, layer[3:5]),
                )
        touches = row.get("touches") or []
        layer_fingers = [
            [entry[1 + 2 * k:3 + 2 * k] for k in range((len(entry) - 1) // 2)]
            for entry in row.get("fingerLayers") or []
        ]
        if not layer_fingers and row.get("fingerLayer"):
            layer_fingers = [row["fingerLayer"]]
        if "began" in (row.get("events") or []) or "rebase" in (row.get("events") or []):
            start_angle = None
        for fingers in layer_fingers:
            if not touches or len(fingers) != len(touches):
                continue
            # In the rubber band the scale lags the fingers on purpose: the
            # content first under a finger is then where the model's scale
            # (m/m0 instead of d/d0) about the centroid puts it.
            ratio = 1 + row.get("scaleRatioError", 0.0) if len(touches) == 2 else 1.0
            reference = centroid or touches[0]
            twist = 0.0
            if len(touches) == 2:
                angle = math.atan2(touches[1][1] - touches[0][1], touches[1][0] - touches[0][0])
                if start_angle is None:
                    start_angle = angle
                delta = (angle - start_angle + math.pi) % (2 * math.pi) - math.pi
                twist = abs(delta) * dist(touches[0], touches[1]) / 2
            finger_twist = max(finger_twist, twist)
            for touch, drawn in zip(touches, fingers):
                expected = (
                    reference[0] + (touch[0] - reference[0]) * ratio,
                    reference[1] + (touch[1] - reference[1]) * ratio,
                )
                finger_error = max(finger_error, dist(expected, drawn) - twist * ratio)
        if "scaleModelError" in row:
            band_error = max(band_error, abs(row["scaleModelError"]))
            if row.get("rubberBand") or band_start:
                band_frames += 1
            else:
                scale_error = max(scale_error, abs(row["scaleRatioError"]))
    # Every arrangement keeps the content it first drew under the centroid
    # under the centroid, from the frame it joins (or the touches change).
    lock_error = 0.0
    joined: dict[int, tuple[float, float]] = {}
    for row in pinch:
        events = row.get("events") or []
        if "began" in events or "rebase" in events:
            joined = {}
        reference = row.get("centroid") or ((row.get("touches") or [None])[0])
        layers = {layer[0]: layer for layer in row.get("layers") or [] if len(layer) >= 6}
        joined = {columns: point for columns, point in joined.items() if columns in layers}
        if reference is None:
            continue
        for columns, layer in layers.items():
            scale, tx, ty = layer[3], layer[4], layer[5]
            if columns not in joined:
                joined[columns] = ((reference[0] - tx) / scale, (reference[1] - ty) / scale)
                continue
            q = joined[columns]
            lock_error = max(lock_error, dist((scale * q[0] + tx, scale * q[1] + ty), reference))
    result["lock"] = round(lock_error, 6)
    if lock_error > LOCK_LIMIT:
        fail.append(f"an arrangement slid under the fingers: {lock_error:.3f} pt")

    # The circle under the fingers in the other arrangement of a crossfade.
    crossfade = [0.0, 0.0, 0.0, 0.0]
    for row in gesture:
        for entry in row.get("crossfadeCard") or []:
            _, _, dx, dy, pitch = entry
            crossfade[0] = max(crossfade[0], abs(dx))
            crossfade[1] = max(crossfade[1], abs(dy))
            if pitch > 0:
                crossfade[2] = max(crossfade[2], abs(dx) / pitch)
                crossfade[3] = max(crossfade[3], abs(dy) / pitch)
    result["crossfade"] = {
        "dx": round(crossfade[0], 2), "dy": round(crossfade[1], 2),
        "dxPitches": round(crossfade[2], 3), "dyPitches": round(crossfade[3], 3),
    }

    result["anchor"] = round(anchor_error, 4)
    result["fingers"] = round(max(finger_error, 0.0), 4)
    result["fingerTwist"] = round(finger_twist, 4)
    result["scale"] = round(scale_error, 6)
    result["rubberBand"] = {"frames": band_frames, "error": round(band_error, 6)}
    result["pinchFrames"] = len(pinch)
    if anchor_error > ANCHOR_LIMIT:
        fail.append(f"anchor {anchor_error:.3f} pt")
    if finger_error > FINGER_LIMIT:
        fail.append(f"fingers {finger_error:.3f} pt")
    if scale_error > SCALE_LIMIT or band_error > SCALE_LIMIT:
        fail.append(f"scale {max(scale_error, band_error) * 100:.3f} %")

    # A finger lifted or added: the grid moves only with the fingers' own
    # motion in that frame, through each change of fingers.
    rebase_error = 0.0
    rebases = 0
    for index, row in enumerate(gesture):
        if "rebase" not in (row.get("events") or []) or index == 0 or "rebases" not in row:
            continue
        previous = gesture[index - 1]
        if not previous.get("touches") or not row.get("touches"):
            continue
        rebases += 1
        move = finger_motion(previous["touches"], row["rebases"], row["touches"])
        before_cells = cells_by_path(previous)
        before_scales = {l[0]: l[3] for l in previous.get("layers") or []}
        after_scales = {l[0]: l[3] for l in row.get("layers") or []}
        for path, cell in cells_by_path(row).items():
            old = before_cells.get(path)
            columns = path[0] + 1
            if old is None or columns not in before_scales or columns not in after_scales:
                continue
            predicted = move((old[2], old[3]), after_scales[columns] / before_scales[columns])
            rebase_error = max(rebase_error, dist(predicted, (cell[2], cell[3])))
    result["rebase"] = {"count": rebases, "error": round(rebase_error, 4)}
    if rebase_error > REBASE_LIMIT:
        fail.append(f"rebase {rebase_error:.3f} pt")

    release_index = next(
        (i for i, r in enumerate(gesture) if "release" in (r.get("events") or [])), None
    )
    settled_index = next(
        (i for i, r in enumerate(gesture) if "settled" in (r.get("events") or [])), None
    )
    # A settle that a new pinch interrupts ends where that pinch begins.
    interrupted = release_index is not None and settled_index is None and not last
    if release_index is None or (settled_index is None and not interrupted):
        fail.append("no release or no settle")
        return result
    result["interrupted"] = interrupted
    end_index = len(gesture) if interrupted else settled_index

    release = gesture[release_index]
    settle_rows = [r for r in gesture[release_index:end_index] if r["phase"] == "settle"]
    result["settleFrames"] = len(settle_rows)
    result["releaseVelocity"] = release.get("releaseVelocity")
    result["settleColumns"] = release.get("settleColumns")

    # The settle draws the anchor where the spring puts it, every frame.
    settle_anchor = 0.0
    for row in settle_rows:
        value = row.get("settleValue")
        if value is None:
            continue
        for layer in row.get("anchorLayers", []):
            settle_anchor = max(
                settle_anchor, dist(value[1:3], layer[1:3]), dist(value[1:3], layer[3:5])
            )
    result["settleAnchor"] = round(settle_anchor, 4)
    if settle_anchor > ANCHOR_LIMIT:
        fail.append(f"settle anchor {settle_anchor:.3f} pt")

    # The release frame shows the state the spring starts from (the last
    # pinch update can land in the same run loop pass as the lift, so the
    # frame before it may be one finger step older). Each later frame is the
    # previous one moved by the spring's own step; the first such step is
    # the release.
    release_error = 0.0
    settle_error = 0.0
    step = 0.0
    released = False
    start = release.get("settleStart")
    release_time = release.get("settleTime") or 0
    if start is not None and release_index > 0 and "settleValue" in release and release_time > 0:
        # The frame before the release shows the spring's start; the
        # release frame is the spring's first step from it.
        before = dict(gesture[release_index - 1], settleValue=start)
        release_error, _ = similarity_error(before, release)
        released = True
        va, vb = start, release["settleValue"]
        step = math.hypot(vb[1] - va[1], vb[2] - va[2])
    times = sorted(b["target"] - a["target"] for a, b in zip(gesture, gesture[1:]) if b["target"] > a["target"])
    frame = times[len(times) // 2] if times else 1 / 60
    clock_error = 0.0
    if start is not None:
        def when(row):
            return row.get("presented", row["target"])

        if release_time > 0:
            # One display frame on from the picture before it.
            clock_error = abs(release_time - frame)
        elif "presented" not in release:
            # Spring time 0 means the last pinch update was drawn in this
            # frame; without a drawing the frame repeats the one before.
            clock_error = frame
        origin = when(release) - release_time
        for row in settle_rows[1:]:
            if row.get("settleStart") != start or "settleValue" not in row:
                break  # retargeted: the spring's time starts again
            expected = when(row) - origin
            clock_error = max(clock_error, abs((row.get("settleTime") or 0) - expected))
        result["clock"] = round(clock_error * 1_000, 3)
        if clock_error > frame / 4:
            fail.append(f"settle clock off by {clock_error * 1_000:.1f} ms (a frame repeated or skipped)")
    result["lateFrames"] = sum(
        1 for r in gesture
        if r["phase"] in ("pinch", "settle") and "presented" in r and r["target"] - r["presented"] > frame / 2
    )
    for a, b in zip(settle_rows, settle_rows[1:]):
        error, _ = similarity_error(a, b)
        if not released:
            release_error = max(release_error, error)
            if b.get("settleTime", 0) > 0:
                released = True
                va, vb = a["settleValue"], b["settleValue"]
                step = math.hypot(vb[1] - va[1], vb[2] - va[2])
        else:
            settle_error = max(settle_error, error)
    result["release"] = {"error": round(release_error, 4), "step": round(step, 3)}
    result["releaseSteps"] = release_stall(gesture, release_index)["steps"]
    travel = release.get("releaseTravel")
    if travel and len(travel) >= 6:
        settle_x, settle_y, needed_x, needed_y, glide, heaviest_y = travel[:6]
        result["travel"] = {
            "x": round(settle_x, 2), "y": round(settle_y, 2), "neededX": round(needed_x, 2),
            "neededY": round(needed_y, 2), "glide": round(glide, 2), "heaviestY": round(heaviest_y, 2),
        }
        off = max(abs(settle_x - needed_x), abs(settle_y - needed_y))
        if off > TRAVEL_LIMIT:
            fail.append(
                f"the settle moves the grid ({settle_x:.2f}, {settle_y:.2f}) pt; "
                f"a scroll view would move it ({needed_x:.2f}, {needed_y:.2f}) pt"
            )
    result["settle"] = round(settle_error, 4)
    if release_error > RELEASE_LIMIT:
        fail.append(f"release jump {release_error:.3f} pt")
    if settle_error > SETTLE_LIMIT:
        fail.append(f"settle jump {settle_error:.3f} pt")

    # The release velocity against the fingers' last 0.1 s, for the report.
    recent = [
        r for r in gesture[:release_index]
        if r.get("centroid") and r.get("n") == 2 and r["t"] >= release["t"] - 0.1
    ]
    if len(recent) >= 3:
        times = [r["t"] for r in recent]
        mean_t = sum(times) / len(times)
        denominator = sum((t - mean_t) ** 2 for t in times) or 1

        def slope(values):
            mean_v = sum(values) / len(values)
            return sum((t - mean_t) * (v - mean_v) for t, v in zip(times, values)) / denominator

        result["fingerVelocity"] = [
            round(slope([r["logWidth"] for r in recent]), 3),
            round(slope([r["centroid"][0] for r in recent]), 1),
            round(slope([r["centroid"][1] for r in recent]), 1),
        ]

    # The arrangements are built for the width on screen once the grid
    # rests (a rotation or a window resize rebuilds them).
    stale = [
        r for r in gesture[end_index:] if r["phase"] == "rest"
        and "layoutWidth" in r and abs(r["layoutWidth"] - r["contentWidth"]) > 0.5
    ]
    if stale:
        fail.append(
            f"arrangements for width {stale[0]['layoutWidth']} on a {stale[0]['contentWidth']} pt wide grid"
        )

    # Overshoot: how far the spring carries each component past its
    # target (the anchor in points, the scale in percent). Reduce Motion
    # allows none.
    overshoot = [0.0, 0.0, 0.0]
    for row in settle_rows:
        start, target, value = row.get("settleStart"), row.get("settleTarget"), row.get("settleValue")
        if start is None or target is None or value is None:
            continue
        for k in range(3):
            if (start[k] - target[k]) * (value[k] - target[k]) < 0:
                amount = abs(value[k] - target[k]) * (100 if k == 0 else 1)
                overshoot[k] = max(overshoot[k], amount)
    result["overshoot"] = {
        "scalePercent": round(overshoot[0], 4), "x": round(overshoot[1], 4), "y": round(overshoot[2], 4),
    }
    if REQUIRE_NO_OVERSHOOT and max(overshoot) > 1e-6:
        fail.append(f"overshoot {result['overshoot']} with Reduce Motion")

    # A rotation or a window resize ends the settle at rest at once; the
    # rest layout is then a different one, so there is no hand-off to check.
    sizes = {tuple(r["viewport"]) for r in gesture if "viewport" in r}
    if len(sizes) > 1:
        result["resized"] = sorted(sizes)
        settled_row = gesture[settled_index] if settled_index is not None else gesture[-1]
        finish(result, gesture, release_index, settled_row, pinch)
        return result

    if interrupted:
        finish(result, gesture, release_index, gesture[-1], pinch)
        return result

    # Hand-off: the last spring frame against the rest layout.
    settled = gesture[settled_index]
    last_settle = settle_rows[-1] if settle_rows else release
    rest_cells = cells_by_path(settled)
    handoff = 0.0
    compared = 0
    for path, cell in cells_by_path(last_settle).items():
        rest = rest_cells.get(path)
        if rest is None or cell[9] < VISIBLE_ALPHA:
            continue
        compared += 1
        handoff = max(handoff, dist(cell[2:4], rest[2:4]), dist(cell[6:8], rest[6:8]))
        if abs(rest[8] - 1) > 1e-6:
            fail.append(f"rest cell {path} scale {rest[8]}")
    result["handoff"] = {"error": round(handoff, 4), "cells": compared}
    if handoff > HANDOFF_LIMIT:
        fail.append(f"hand-off {handoff:.3f} pt")

    # After the settle nothing moves. The probe logs a short quiet tail after
    # the settle and then stops; rows after a gap belong to whatever the
    # attendee did next (a scroll), not to this zoom.
    tail = []
    for row in gesture[settled_index:]:
        if tail and row["t"] - tail[-1]["t"] > 0.1:
            break
        if row["phase"] == "rest":
            tail.append(row)
    offsets = {r["offsetY"] for r in tail}
    moved = 0.0
    for a, b in zip(tail, tail[1:]):
        cells_a = cells_by_path(a)
        for path, cell in cells_by_path(b).items():
            old = cells_a.get(path)
            if old is not None:
                moved = max(moved, dist(old[2:4], cell[2:4]))
    result["after"] = {
        "frames": len(tail),
        "offsets": sorted(offsets),
        "cellMotion": round(moved, 4),
        "insetTop": sorted({r["insetTop"] for r in tail}),
    }
    if len(offsets) > 1 or moved > 0:
        fail.append(f"moved after settle: offsets {sorted(offsets)}, cells {moved:.3f} pt")
    if tail and tail[-1]["offsetY"] < -tail[-1]["insetTop"] - 1e-3:
        fail.append(f"rest offset {tail[-1]['offsetY']} above the top inset {tail[-1]['insetTop']}")

    finish(result, gesture, release_index, tail[-1] if tail else settled, pinch)
    return result


def finish(result: dict, gesture: list[dict], release_index: int, end: dict, pinch: list[dict]) -> None:
    """Counters, loading fills and work from release to `end`."""
    fail = result["failures"]
    release = gesture[release_index]
    deltas = {
        name: counter_delta(release, end, name)
        for name in (
            "cellForItem", "reconfigure", "reloadData", "fullInvalidation",
            "artworkRequest", "placeholderShown", "placeholderFlash",
            "layoutPrepare", "attributesQuery",
        )
    }
    opened = counter_delta(gesture[0], gesture[-1], "cardOpened")
    result["opened"] = opened
    if opened:
        fail.append(f"{opened} card detail pages opened")
    result["afterRelease"] = deltas
    # A rotation that ends a settle rebuilds the layout for the new width;
    # only a release without one must leave the layout alone.
    for name in ("reconfigure", "reloadData", "fullInvalidation", "placeholderFlash"):
        if deltas[name] and not (result.get("resized") and name != "placeholderFlash"):
            fail.append(f"{name} +{deltas[name]} after release")
    if deltas["artworkRequest"] > deltas["cellForItem"]:
        fail.append(
            f"artwork requests +{deltas['artworkRequest']} > new cells +{deltas['cellForItem']}"
        )

    # After release a loading fill may show only on a cell that was not
    # visible at release (it scrolled in or its layer faded in) or that was
    # still loading then; a cell that showed its cover at release must not
    # turn gray.
    def is_gray(cell) -> bool:
        return len(cell) > 10 and bool(cell[10])

    visible_at_release = {
        path: cell for path, cell in cells_by_path(release).items() if cell[9] >= VISIBLE_ALPHA
    }
    gray = 0
    gray_new = 0
    gray_loading = 0
    for row in gesture[release_index:]:
        for path, cell in cells_by_path(row).items():
            if not is_gray(cell) or cell[9] < VISIBLE_ALPHA:
                continue
            before = visible_at_release.get(path)
            if before is None:
                gray_new += 1
            elif is_gray(before):
                gray_loading += 1
            else:
                gray += 1
    result["grayAfterRelease"] = {"old": gray, "stillLoading": gray_loading, "scrolledIn": gray_new}
    if gray:
        fail.append(f"loading fill on {gray} cell-frames that showed a cover at release")

    gray_pinch = sum(
        1 for row in pinch for cell in row.get("cells", [])
        if len(cell) > 10 and cell[10] and cell[9] >= VISIBLE_ALPHA
    )
    result["grayDuringPinch"] = gray_pinch

    work = [r["workMs"] for r in gesture if r["phase"] in ("pinch", "settle")]
    result["workMs"] = {"max": round(max(work or [0]), 3), "p95": round(percentile(work, 0.95), 3)}
    probe = [r.get("probeMs", 0) for r in gesture if r["phase"] in ("pinch", "settle")]
    result["probeMs"] = {"max": round(max(probe or [0]), 3), "p95": round(percentile(probe, 0.95), 3)}
    builds = [
        r["timersMs"]["cellForItem"] for r in gesture
        if r["phase"] in ("pinch", "settle") and "cellForItem" in (r.get("timersMs") or {})
    ]
    result["cellBuildMs"] = round(max(builds or [0]), 3)
    # Frames the main thread missed: gaps between samples longer than one
    # and a half display frames (the probe samples every frame it gets).
    moving = [
        (a, b) for a, b in zip(gesture, gesture[1:])
        if b["phase"] in ("pinch", "settle") and "began" not in (b.get("events") or [])
    ]
    gaps = sorted(b["t"] - a["t"] for a, b in moving)
    if gaps:
        interval = gaps[len(gaps) // 2]
        result["missedFrames"] = sum(
            max(0, round((b["t"] - a["t"]) / interval) - 1) for a, b in moving
        )
        result["movingFrames"] = len(moving)


def describe(index: int, result: dict) -> str:
    status = "PASS" if not result["failures"] else "FAIL"
    parts = [
        f"gesture {index} (frame {result['firstFrame']}, at {result.get('startPosition')} of the content, "
        f"{result['pinchFrames']} pinch, "
        f"{result.get('settleFrames', 0)} settle frames, to {result.get('settleColumns')} columns): {status}",
        f"  anchor {result['anchor']} pt, fingers {result['fingers']} pt "
        f"(twist {result['fingerTwist']} pt), lock {result.get('lock')} pt, scale {result['scale'] * 100:.3f} %, "
        f"rubber band {result['rubberBand']['frames']} frames {result['rubberBand']['error'] * 100:.3f} %, "
        f"crossfade {result.get('crossfade')}",
        f"  rebase {result['rebase']}, release {result.get('release')}, clock {result.get('clock')} ms, "
        f"settle {result.get('settle')} pt, settle anchor {result.get('settleAnchor')} pt, "
        f"hand-off {result.get('handoff')}",
        f"  release velocity {result.get('releaseVelocity')}, fingers {result.get('fingerVelocity')}, "
        f"steps {result.get('releaseSteps')}, travel {result.get('travel')}, "
        f"overshoot {result.get('overshoot')}" + (f", resized {result['resized']}" if "resized" in result else ""),
        f"  after {result.get('after')}" + (" (interrupted by the next pinch)" if result.get("interrupted") else "")
        + (f", grab {result['grab']}" if "grab" in result else "")
        + (", starts in the rubber band" if result.get("bandStart") else ""),
        f"  after release {result.get('afterRelease')}, gray {result.get('grayAfterRelease')}, "
        f"gray during pinch {result.get('grayDuringPinch')}, work {result.get('workMs')} ms "
        f"(cell builds up to {result.get('cellBuildMs')} ms, probe {result.get('probeMs')} ms), "
        f"missed {result.get('missedFrames')} of {result.get('movingFrames')} frames "
        f"({result.get('lateFrames')} late), "
        f"opened {result.get('opened')}",
    ]
    for failure in result["failures"]:
        parts.append(f"  ! {failure}")
    return "\n".join(parts)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("logs", nargs="+", type=Path, help="probe .jsonl files")
    parser.add_argument("--json", type=Path, help="also write the results here")
    parser.add_argument(
        "--reduce-motion", action="store_true",
        help="the log was taken with Reduce Motion on: fail on any overshoot",
    )
    arguments = parser.parse_args()
    global REQUIRE_NO_OVERSHOOT
    REQUIRE_NO_OVERSHOOT = arguments.reduce_motion

    everything = {}
    failed = False
    for path in arguments.logs:
        gestures = split_gestures(load(path))
        results = [
            analyze(g, gestures[i - 1] if i else None, i == len(gestures) - 1)
            for i, g in enumerate(gestures)
        ]
        everything[str(path)] = results
        print(f"{path}: {len(results)} gestures")
        if not results:
            print("  ! no gesture in the log")
            failed = True
        for index, result in enumerate(results, 1):
            print(describe(index, result))
            failed = failed or bool(result["failures"])
    if arguments.json:
        arguments.json.write_text(json.dumps(everything, indent=2) + "\n")
    print("FAIL" if failed else "PASS")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
