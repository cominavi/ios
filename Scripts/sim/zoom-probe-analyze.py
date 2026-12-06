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
  With one finger only the height counts: one finger scrolls, up and down
  only (see "sideways"), and past an end of the scroll range the content
  lags it by `UIScrollView`'s rubber band (`scrollBand`, checked against
  the formula).
- fingers: the largest distance between a touch and the content first under
  it, through the cells of every drawn arrangement (the height only, with
  one finger). A similarity transform
  cannot follow a twist of the fingers, so a rotating pinch adds
  |angle| * distance / 2, the angle counted from where the pair started
  (`startTouches` at `began`); that part is printed apart. In the rubber band
  the content lags the fingers by design; there the content is checked
  against the model's scale about the centroid. Limit 1 pt.
- lock: for every arrangement drawn in the frame (opacity above 0), from
  the frame it shows, the content it first drew under the centroid stays
  under the centroid (its pose against the centroid). Limit 0.5 pt. An
  arrangement never slides under the fingers while it shows; one that
  goes back to zero opacity starts again when it next shows.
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
  change itself moves nothing). Limit 0.5 pt. `remaining`: the content
  that was under each finger still down (the previous frame's touch
  it, followed through the frame's changes, so a finger that landed is
  not taken for one that stayed) is under that finger now, less what the
  pair's turn in the frame moves a finger (the zoom does not rotate).
  Limit 0.5 pt. `inputJump`: how
  far a touch moves through the finger change, each touch matched to the
  one before it; more than 15 pt (or three of the gesture's usual finger
  steps) in one frame is no finger but an input artifact, such as the
  Simulator reporting a lifting touch at another finger's place, and fails:
  the scenario then checks garbage.
- release: the largest distance between where a cell is drawn in the first
  settle frame and where the spring's own step from the release frame puts
  it. Limit 0.5 pt. `step` is that first step of the anchor, for scale.
  When the release itself draws the spring's first frame, the last pinch
  frame counts as the spring's start.
- release step: the release frame's step against the frames on either
  side of it, per display frame (per frame of the motion it shows when the
  fingers' last touches came with a gap: their time since the picture
  before plus the spring's), in each of the zoom's own components:
  the log item width, and the x and y on screen of the content point the
  spring anchors (under the fingers' centroid at the release). When the
  fingers moved in the frame before the release, a component that moves
  the same way in the frames before and after the release, by more than
  noise (0.002 in log width, 0.5 pt), moves that way in the release frame
  too, by at least half the smaller and at most 1.5 times the larger of
  those steps: the release frame neither holds still nor jumps. A
  component at rest before the release (the spring starts it) or that the
  spring turns around (it passes through rest) has no such bracket. Per
  component, because the fastest cell's motion adds a scale step and a
  translation step that a settle can turn against each other; that motion
  is reported as `steps`, with each component's release step over the
  mean of its neighbours (`ratios`).
- clock: the spring's time in the release frame against the touch time
  that frame shows (that of the last pinch picture drawn in an earlier
  frame, plus the frames since) less the touch time of the newest pinch
  picture, where the spring starts; at most one frame. Later frames
  advance by the display time between them. Limit a quarter of a frame:
  a release frame that repeats the last pinch picture, or a frame that
  skips a step, fails. The display time is the one the app drew the frame for; a frame
  that reached the screen later than that (the main thread overran) is
  counted as late, with the missed frames. `steps` is the fastest cell's
  motion per frame around the release, for the report.
- travel: how far the spring moves the content under the fingers against
  how far a scroll view would: the arrangement it settles in, where the
  release found it, brought into its scroll range after a one-finger
  glide's projection. Off by more than 0.5 pt fails: the grid would slide
  after the fingers lift. `heaviestY` is what settling in the arrangement
  most on screen would need, for the report.
- shared: in every frame that draws two arrangements, both draw the card
  whose row they share (the one under the fingers when the incoming one
  joined, or the first card when they share their tops near the top of
  the list) at the same height: the top and bottom of its artwork, read
  from the cells' layers. Limit 0.5 pt on each. Across they share no
  card: each grid spans the screen as the other does, scaled about the
  fingers (see `travel`). Two arrangements drawn without a shared card, or
  with the card's cell missing in one while it is on screen, fail.
- edges: a crossfade reflows the grid, as the Photos grid does: in every
  frame that draws two arrangements, the wider grid reaches past the
  narrower one on both sides (from the model's poses, `grids`), so neither
  sticks out on one side and leaves the other side of the screen blank.
  Limit 0.5 pt.
- crossfade: during a crossfade, how far the other arrangement draws the
  center of the card under the fingers from where the main one draws it,
  in points and in that arrangement's column pitch (reported: across a
  reflow it is another card's place).
- sideways: Explore never scrolls sideways. Under one finger (one that
  took a settle, or the one left of a pinch) the zoom goes on settling:
  the scale and the position across spring to rest under it, whatever the
  finger does across. Once they have (`scrollSettles` false), the content
  first under the finger stays where it was across, through every drawn
  arrangement; the largest move across, limit 1/3 pt. `settling`: the
  one-finger frames in which the settle under the finger still moved. At rest the content offset across is the
  scroll view's own (-left inset), the content is no wider than the
  viewport between the side insets, and the scroll view does not bounce
  sideways: `rest` counts the rest frames, `offsetX` the largest offset
  away from -left inset, `wider` how much wider the content is, limit
  1/1000 pt each.
- bars: the navigation bar, the search field, the scroll edge effects, the
  scroll indicator and the header show what a scroll at the frame's content
  offset shows, at every pinch and settle frame. The content offset is the
  one the frame names (where the frame draws its header; within 1/3 pt, the
  pixel grid), so UIKit drives the bars from it. The top inset is the bar
  bottom, which follows the offset between the collapsed and the open
  search field. Nothing is drawn above the content a scroll at that offset
  shows (above both the header and the bar bottom), where the edge effect
  is off and it would show unblurred. `held`: while two fingers pinch the
  offset and the search field's height stay where they were in the frame
  before the pinch (the grab, or the second finger); the largest move,
  limit 1/3 pt. While one finger scrolls they move as in a scroll
  (`finger`): between two frames the offset moves no more than the finger
  (FINGER_BARS_LIMIT), even when the finger took the grid far from where
  the bars were. `settle`:
  the same through the settle, where the offset goes to its rest offset
  without turning back (`reversals`: steps against the motion so far,
  more than 1/6 pt, where the bars show the offset (below `barsHidden`),
  fail). `field`: after two fingers lift, the search field opens or
  closes over several frames, by at most FIELD_STEP_LIMIT of its height
  per 120 Hz display frame, and once a settle frame has left the offset
  and the field where they were, the field does not move again in that
  settle (`restarts`, which fail). Both stop at a rotation. `wait`: after two fingers lift, the release
  frame and the frame after it leave the offset where the pinch held it
  (`moved`: the most either moved it, limit 1/3 pt); the bars start a
  frame later. A one-finger glide moves them from its first frame.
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
- main thread: per pinch and settle frame, all the main thread's time
  from each wake-up of the run loop to the end of its Core Animation commit
  (touches, display links, layout, cell builds, text drawing, the commit),
  without the probe's own sampling: max, p95, median, how many frames went
  over WORK_BUDGET_MS and how many of those built cells, and the thread's
  CPU time (cpuMax, cpuP95; far below the wall-clock time, the thread
  waited for a CPU on a busy Mac rather than worked). `cpuOverBudget`: the
  frames whose CPU time went over WORK_BUDGET_MS, and how many of them
  changed which cells exist (built, added or removed one). commits: the
  commits alone. longest frame: the longest a frame stayed on screen
  (between the display frames two samples reached). Any frame on screen
  longer than MAX_INTERVAL_MS fails, listed with its main-thread and
  commit time and the cells it built, created, added and removed.
- release CPU: the main thread's CPU time in the release frame and the
  frame after it, split into the zoom's own code (`zoom`: the pinch
  handler and the settle tick, the layout they force included), the
  collection view's layout passes (`layout`, wherever they ran), cell
  builds, the commit and everything else (`other`: UIKit outside these,
  such as the navigation bar), with the cells built, added and removed.
  Over RELEASE_CPU_LIMIT_MS fails: the release must cost no more than an
  ordinary frame at 120 Hz.
- mask: the zoom cuts its picture off above the content a scroll shows
  with a mask layer (read from the layer itself). In every frame that has
  one, its top must be on screen (a line above the screen cuts nothing
  visible, and a mask there would hide the whole grid) and it must cover
  the viewport from that line to the bottom edge, side to side. `blank`:
  pinch and settle frames in which no drawn cell (opacity over 0.01) has
  its center in the part of the viewport the mask leaves drawn. Any frame
  that fails either fails the gesture.
- budget: each pinch and settle frame's main-thread CPU time against
  FRAME_120_MS (a 120 Hz frame), the first frame of the pinch included,
  split into the zoom's code, its layout pass, cell builds, the cover
  prefetch and the rest (UIKit and Core Animation); `shownBuilds` counts
  cells a frame had to build because it showed a card with none built
  ahead. Any frame over the budget fails, and so does a missed frame (on
  screen longer than MAX_INTERVAL_MS) that spent HALF_FRAME_MS or more
  itself, and a settle frame (the release frame included) that built a
  cell for a card on screen.
- opened: a card's detail page opened during the gesture. Fails: no
  scenario taps a card, and a touch that lands during a zoom never opens
  one. Over the whole log too (`cardOpened` from the first row to the
  last), so a drag or flick across the grid at rest, after the last
  pinch, which must not open the card under it, is checked as well.
- A settle that a new pinch interrupts is checked up to that pinch; one
  that a rotation ends (the viewport changes size) up to the rotation.
- overshoot: how far the spring carries the anchor (points) and the scale
  (percent) past the rest pose. With --reduce-motion any overshoot fails.
- bars after rest: once the settle's crossfade is over and its offset has
  reached its rest offset (within 1/6 pt, or past it), the search field's
  height may only come the
  rest of the way to its rest height, never move away from it: a scroll
  springing back to its top never passes it.

Exit status: 0 when every gesture passes, 1 otherwise.
"""

from __future__ import annotations

import argparse
import itertools
import json
import math
import sys
from pathlib import Path

ANCHOR_LIMIT = 0.5
SHARED_LIMIT = 0.5
RELEASE_STEP_RANGE = (0.5, 1.5)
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
# True for a log whose pinches arrive whole before their first frame
# (XCUIElement.pinch, the `xcuitest` scenario): see `input_jump`.
WHOLE_PINCH_INPUT = False
# The search field's open height for each viewport size over the whole log
# (`open_field_height`).
FIELD_HEIGHTS: dict[tuple, float] = {}


def open_field_height(rows: list[dict]) -> float:
    """The search field's height when open, for the viewport of `rows`: the
    tallest the log shows it at that size. A gesture that starts with the
    field collapsed and ends as it starts to open shows only a sliver of it."""
    heights = [FIELD_HEIGHTS.get(tuple(r["viewport"]), 0.0) for r in rows if "viewport" in r]
    own = [(r.get("searchBar") or [0, 0])[1] for r in rows]
    return max(heights + own, default=0.0)
# Main-thread milliseconds a frame may take: a third of a 120 Hz frame is
# left for the render server, so a ProMotion device never misses one.
WORK_BUDGET_MS = 4.0
# The longest a pinch or settle frame may stay on screen: a 60 Hz display
# that misses one frame shows it for 33 ms.
MAX_INTERVAL_MS = 25.0
# Half a 60 Hz display frame of main-thread CPU time.
HALF_FRAME_MS = 8.0
# A 120 Hz display frame: no pinch, release or settle frame may spend more
# main-thread CPU time than this, or a ProMotion device misses it.
FRAME_120_MS = 1000 / 120
# The most main-thread CPU time the release frame and the frame after it
# may take: one 120 Hz display frame, less a little for the render server.
RELEASE_CPU_LIMIT_MS = 1000 / 120
# How much more the bars may move than the finger between two one-finger
# frames, in points: the touches the probe logs can be a touch event ahead
# of the ones the frame drew.
FINGER_BARS_LIMIT = 1.0
# The largest share of the search field's height a two-finger settle may
# open or close it by in one 120 Hz display frame: it takes at least three.
# (The Simulator draws at 60 Hz: a logged frame is two of them.)
FIELD_STEP_LIMIT = 1 / 3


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


def moved_to(row: dict, layers: list | None) -> dict:
    """`row` with its cells moved from its own layers' poses to `layers`
    ([columns, scale, x, y] each); cells of a layer missing in either are
    dropped. Without `layers`, the row as it is."""
    if not layers:
        return dict(row)
    own = {l[0]: l for l in row.get("layers") or []}
    target = {l[0]: l for l in layers}
    cells = []
    for cell in row.get("cells", []):
        columns = cell[0] + 1
        a, b = own.get(columns), target.get(columns)
        if a is None or b is None:
            continue
        ratio = b[1] / a[3]

        def move(x, y):
            return b[2] + ratio * (x - a[4]), b[3] + ratio * (y - a[5])

        center = move(cell[2], cell[3])
        presented = move(cell[6], cell[7])
        cells.append([cell[0], cell[1], *center, cell[4], cell[5], *presented, *cell[8:]])
    return dict(row, cells=cells)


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


def band_of(row: dict) -> float:
    """How far the content under one finger lags it past an end of the
    scroll range (`scrollBand`); 0 with two fingers."""
    return row.get("scrollBand", 0.0) if len(row.get("touches") or []) == 1 else 0.0


def finger_motion(previous: list, changes: list, touches: list):
    """How the fingers move a point in a frame with changes of fingers:
    from the previous frame's touches through each change (touches before
    and after it, flattened) to this frame's. Each step with the same
    fingers down moves a point with their centroid (one finger: up and down
    only) and, with two or more, scales it about it; the frame's scale
    change `ratio` goes to the one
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
            if len(a) == 1:
                # One finger scrolls: it moves a point up or down only.
                y += cb[1] - ca[1]
                continue
            k = scales.get(i, 1.0)
            x, y = cb[0] + k * (x - ca[0]), cb[1] + k * (y - ca[1])
        return (x, y)

    return move


def touch_points(flat) -> list:
    """Touches logged flat ([x0, y0, x1, y1]) or as pairs."""
    if flat and not isinstance(flat[0], list):
        return [(flat[i], flat[i + 1]) for i in range(0, len(flat), 2)]
    return [tuple(t) for t in flat]


def matched_jump(a: list, b: list) -> float:
    """The largest move of a touch from `a` to `b`, with the touches of the
    smaller list matched one to one to those of the larger list so that the
    largest move is as small as it can be."""
    small, large = (a, b) if len(a) <= len(b) else (b, a)
    best = math.inf
    for chosen in itertools.permutations(range(len(large)), len(small)):
        best = min(best, max((dist(small[i], large[j]) for i, j in enumerate(chosen)), default=0.0))
    return 0.0 if best == math.inf else best


def matched_pairs(a: list, b: list) -> list:
    """The touches of `b` matched one to one to those of `a`: for each
    touch of `b`, the index of its touch in `a`, or None for a touch that
    has none (a finger that landed). Matched so that the largest move is as
    small as it can be."""
    if len(a) <= len(b):
        best, choice = math.inf, ()
        for chosen in itertools.permutations(range(len(b)), len(a)):
            worst = max((dist(a[i], b[j]) for i, j in enumerate(chosen)), default=0.0)
            if worst < best:
                best, choice = worst, chosen
        pairs = [None] * len(b)
        for i, j in enumerate(choice):
            pairs[j] = i
        return pairs
    best, choice = math.inf, ()
    for chosen in itertools.permutations(range(len(a)), len(b)):
        worst = max((dist(a[i], b[j]) for j, i in enumerate(chosen)), default=0.0)
        if worst < best:
            best, choice = worst, chosen
    return list(choice)


def staying_touches(previous: list, changes: list, touches: list) -> tuple[list, float]:
    """The touches of a frame with changes of fingers that were down in the
    frame before it, each with where it was then: followed from the
    previous frame's touches through each change (touches before and after
    it, flattened) to this frame's, so a finger that landed in the frame is
    never taken for one that stayed. Also how far the pair's turn in the
    frame moves a finger off the content (the zoom does not rotate): each
    step with the same two fingers down turns them about their centroid,
    by 2 r sin(angle / 2) at the distance r from it."""
    chain = [touch_points(previous)]
    for before, after in changes:
        chain += [touch_points(before), touch_points(after)]
    chain.append(touch_points(touches))
    chain = [c for c in chain if c]
    origins = list(chain[0])
    twist = 0.0
    for a, b in zip(chain, chain[1:]):
        pairs = matched_pairs(a, b)
        if len(a) == len(b) >= 2 and None not in pairs:
            a0, a1 = a[pairs[0]], a[pairs[1]]
            turn = math.atan2(b[1][1] - b[0][1], b[1][0] - b[0][0]) - math.atan2(a1[1] - a0[1], a1[0] - a0[0])
            turn = (turn + math.pi) % (2 * math.pi) - math.pi
            twist += dist(b[0], b[1]) / 2 * 2 * abs(math.sin(turn / 2))
        origins = [None if i is None else origins[i] for i in pairs]
    return [(touch, origin) for touch, origin in zip(chain[-1], origins) if origin is not None], twist


def bars(
    rows: list[dict], context: list[dict], fail: list[str], name: str, before: dict | None = None
) -> dict:
    """The bars against a scroll at each zoom frame's offset (see "bars").
    With `before` (the frame before a pinch), the bars must hold where it
    left them through `rows`; without it (a settle) they must not turn back."""
    opened = max((r["insetTop"] for r in context if "insetTop" in r), default=0)
    offset_error = 0.0
    inset_error = 0.0
    above = []
    edge_off = 0
    held = 0.0
    reversals = []
    direction = 0.0
    previous_offset = None
    # Where the bars hold: the frame before the pinch, or the frame before
    # a second finger landed. One finger scrolls, and the bars follow it.
    # A pinch that a scroll turns into holds the bars where the scroll left
    # them in the pinch's first frame.
    reference = None if before is not None and before.get("scrolling") else before
    previous_row = before
    for row in rows:
        if before is not None and row.get("trackerTouches", 2) == 1:
            reference = None
        elif before is not None:
            # A second finger that lands holds the bars where the frame it
            # lands in leaves them: the finger that stayed down may have
            # moved them earlier in that frame.
            if reference is None:
                moving = previous_row.get("trackerTouches") == 1 or previous_row.get("scrolling")
                reference = row if moving else previous_row
            if "offsetY" in reference and "offsetY" in row:
                held = max(held, abs(row["offsetY"] - reference["offsetY"]))
            if reference.get("searchBar") and row.get("searchBar"):
                held = max(held, abs(row["searchBar"][1] - reference["searchBar"][1]))
        previous_row = row
        if before is None and "offsetY" in row:
            if previous_offset is not None:
                step = row["offsetY"] - previous_offset
                # Past `barsHidden` the bars and the header show the same
                # whatever the offset: a step there that turns back shows
                # nothing turning back.
                hidden = row.get("barsHidden")
                shows = hidden is None or min(row["offsetY"], previous_offset) < hidden - 1e-6
                if direction and step * direction < 0 and abs(step) > 1 / 6 and shows:
                    reversals.append((row["frame"], round(step, 3)))
                if abs(step) > 0.01:
                    direction = step
            previous_offset = row["offsetY"]
        if "zoomOffsetY" not in row:
            continue
        offset = row["offsetY"]
        offset_error = max(offset_error, abs(offset - row["zoomOffsetY"]))
        field = row.get("searchBar")
        collapsed = field[0] if field else opened
        expected = min(max(-offset, collapsed), opened)
        if row.get("barBottom") is not None:
            inset_error = max(inset_error, abs(row["insetTop"] - expected), abs(row["barBottom"] - row["insetTop"]))
        top = row.get("contentTop")
        if top is None:
            continue
        if row.get("clipTop") is not None:
            top = max(top, row["clipTop"])
        # Content above the screen's top edge shows nowhere: only a line on
        # screen can have content drawn above it.
        line = min(-offset, row.get("barBottom", row["insetTop"]))
        if line > 0.5 and top < line - 0.5:
            above.append((row["frame"], round(top, 1), round(line, 1)))
        edge = (row.get("edge") or [[None]])[0]
        if top < row.get("barBottom", row["insetTop"]) - 0.5 and edge[0] is not None and edge[0] < VISIBLE_ALPHA:
            edge_off += 1
    if offset_error > HANDOFF_LIMIT:
        fail.append(f"the content offset is {offset_error:.3f} pt off the zoom's during the {name}")
    if inset_error > 0.5:
        fail.append(f"the top inset is {inset_error:.3f} pt off a scroll's during the {name}")
    if above:
        fail.append(f"content drawn above what a scroll shows during the {name}: frames {above[:4]}")
    if held > HANDOFF_LIMIT:
        fail.append(f"the bars moved {held:.3f} pt while the fingers were down")
    if reversals:
        fail.append(f"the bars turned back during the {name}: frames {reversals[:4]}")
    result = {
        "offsetError": round(offset_error, 4),
        "insetError": round(inset_error, 4),
        "above": len(above),
        # Content under the bars while the edge effect is still fading in,
        # as in a scroll (UIKit fades it in over about 0.25 s).
        "underFadingEdge": edge_off,
    }
    if before is not None:
        result["held"] = round(held, 4)
    else:
        result["reversals"] = len(reversals)
    return result


def same_viewport(rows: list[dict]) -> list[dict]:
    """`rows` up to the first whose viewport differs from the first's: a
    rotation or a window resize ends a settle at rest at once and sets the
    offset and the bars anew, so frame-to-frame checks stop there."""
    size = next((r["viewport"] for r in rows if "viewport" in r), None)
    for index, row in enumerate(rows):
        if size is not None and "viewport" in row and row["viewport"] != size:
            return rows[:index]
    return rows


def field_steps(gesture: list[dict], fail: list[str]) -> dict:
    """After two fingers lift, the search field opens or closes over several
    frames, as in a scroll, never at once (see "bars"): its height changes
    by at most FIELD_STEP_LIMIT of its full height per 120 Hz display frame
    (between two logged frames, divided by the 120 Hz frames between the
    times they reached the screen). `frames`: the settle frames that moved
    it; `largest`: the largest change per 120 Hz frame, as a share of the
    full height.

    Once it has moved, a settle frame that leaves both the zoom's offset
    and the field where they were ends its motion: the field must not move
    again in that settle (`restarts`). A rest offset a pixel off the one
    UIKit rests the field at made the field stop a pixel short, hold a
    frame, and move that pixel later, with a layout of the bars of its
    own. Checked up to a change of the viewport (a rotation)."""
    rows = same_viewport(gesture)
    opened = open_field_height(rows)
    frames = 0
    largest = 0.0
    worst = None
    glides = False
    moved = False
    held = None
    restarts = []
    for a, b in zip(rows, rows[1:]):
        events = b.get("events") or []
        if "release" in events:
            glides = a.get("trackerTouches") == 1
            moved = False
            held = None
        if b.get("phase") != "settle" or opened <= 0:
            continue
        if moves_search_field(a, b):
            if held is not None:
                restarts.append((held, b["frame"], round(b["searchBar"][1] - a["searchBar"][1], 3)))
                held = None
            moved = True
        elif moved and held is None and a.get("phase") == "settle" \
                and "zoomOffsetY" in a and "zoomOffsetY" in b and abs(b["zoomOffsetY"] - a["zoomOffsetY"]) < 1e-6:
            held = b["frame"]
        if glides or not moves_search_field(a, b):
            continue
        frames += 1
        elapsed = max(round((b.get("target", 0) - a.get("target", 0)) * 120), 1)
        share = abs(b["searchBar"][1] - a["searchBar"][1]) / opened / elapsed
        if share > largest:
            largest = share
            worst = b["frame"]
    if largest > FIELD_STEP_LIMIT:
        fail.append(
            f"after two fingers lifted the search field moved {largest * 100:.0f} % of its height "
            f"per 120 Hz frame (frame {worst})"
        )
    if restarts:
        fail.append(
            f"the search field moved again after it held during a settle (held at, moved at, step): {restarts[:4]}"
        )
    return {"frames": frames, "largest": round(largest, 3), "restarts": len(restarts)}


def release_bars(gesture: list[dict], fail: list[str]) -> dict:
    """After two fingers lift, the release frame and the frame after it
    leave the content offset where the pinch held it (see "bars"): the
    bars start one frame later, out of the settle's costliest frames.
    `frames`: the frames checked; `moved`: the most either moved the
    offset from the frame before the release."""
    index = next((i for i, r in enumerate(gesture) if "release" in (r.get("events") or [])), None)
    if index is None or index == 0:
        return {"frames": 0, "moved": 0.0}
    before = gesture[index - 1]
    if before.get("trackerTouches") == 1 or "offsetY" not in before:
        # A one-finger glide moves the bars from its first frame.
        return {"frames": 0, "moved": 0.0}
    frames = 0
    moved = 0.0
    worst = None
    for row in gesture[index:index + 2]:
        events = row.get("events") or []
        if row.get("phase") != "settle" or "offsetY" not in row or "began" in events:
            break
        if row.get("viewport") != before.get("viewport"):
            break  # a rotation ends the settle and sets the offset anew
        frames += 1
        step = abs(row["offsetY"] - before["offsetY"])
        if step > moved:
            moved, worst = step, row["frame"]
    if moved > HANDOFF_LIMIT:
        fail.append(
            f"the bars moved {moved:.3f} pt in the release frame or the frame after it (frame {worst})"
        )
    return {"frames": frames, "moved": round(moved, 4)}


def finger_bars(gesture: list[dict], fail: list[str]) -> dict:
    """Under one finger the bars move as a scroll moves them (see "bars"):
    between two frames of the same finger the offset moves no more than
    the finger did, up or down. `frames`: the frame pairs compared;
    `excess`: the most the offset moved beyond the finger's travel, limit
    FINGER_BARS_LIMIT."""
    frames = 0
    excess = 0.0
    worst = None
    for a, b in zip(gesture, gesture[1:]):
        events = b.get("events") or []
        if a.get("phase") != "pinch" or b.get("phase") != "pinch" or "began" in events or "rebase" in events:
            continue
        if a.get("trackerTouches") != 1 or b.get("trackerTouches") != 1:
            continue
        ta, tb = a.get("touches") or [], b.get("touches") or []
        if len(ta) != 1 or len(tb) != 1 or "zoomOffsetY" not in a or "zoomOffsetY" not in b:
            continue
        frames += 1
        beyond = abs(b["zoomOffsetY"] - a["zoomOffsetY"]) - abs(tb[0][1] - ta[0][1])
        if beyond > excess:
            excess = beyond
            worst = b["frame"]
    if excess > FINGER_BARS_LIMIT:
        fail.append(
            f"under one finger the bars moved {excess:.2f} pt more than the finger in a frame (frame {worst})"
        )
    return {"frames": frames, "excess": round(excess, 3)}


def sideways(gesture: list[dict], fail: list[str]) -> dict:
    """Explore never scrolls sideways (see "sideways")."""
    one_finger = 0.0
    one_finger_frames = 0
    held: dict[int, float] = {}
    worst = None
    rest = 0
    offset_x = 0.0
    wider = 0.0
    bounces = 0
    settling = 0
    for row in gesture:
        events = row.get("events") or []
        touches = row.get("touches") or []
        if "began" in events or "rebase" in events or len(touches) != 1 or row.get("phase") != "pinch" \
                or row.get("scrollSettles"):
            # The content first under the finger starts again (the probe
            # starts it again at the same events), and while the settle
            # under the finger moves it across it is not held.
            held = {}
        if row.get("phase") == "pinch" and len(touches) == 1 and row.get("scrollSettles"):
            settling += 1
            continue
        if row.get("phase") == "pinch" and len(touches) == 1 and row.get("trackerTouches", 1) == 1:
            one_finger_frames += 1
            for entry in row.get("fingerLayers") or []:
                if len(entry) < 3:
                    continue
                columns, x = entry[0], entry[1]
                if columns not in held:
                    held[columns] = x
                    continue
                moved = abs(x - held[columns])
                if moved > one_finger:
                    one_finger = moved
                    worst = row["frame"]
        if row.get("phase") == "rest" and "offsetX" in row:
            rest += 1
            offset_x = max(offset_x, abs(row["offsetX"] + row.get("insetLeft", 0)))
            if "contentSizeWidth" in row and row.get("viewport"):
                room = row["viewport"][0] - row.get("insetLeft", 0) - row.get("insetRight", 0)
                wider = max(wider, row["contentSizeWidth"] - room)
            if row.get("bouncesSideways"):
                bounces += 1
    if one_finger > 1 / 3:
        fail.append(f"one finger moved the grid {one_finger:.3f} pt across (frame {worst})")
    if offset_x > 1e-3:
        fail.append(f"the content offset at rest is {offset_x:.3f} pt off across")
    if wider > 1e-3:
        fail.append(f"the content at rest is {wider:.3f} pt wider than the viewport")
    if bounces:
        fail.append(f"the gallery bounces sideways in {bounces} rest frames")
    return {
        "settling": settling,
        "oneFingerFrames": one_finger_frames,
        "oneFinger": round(one_finger, 4),
        "rest": rest,
        "offsetX": round(offset_x, 4),
        "wider": round(max(wider, 0.0), 4),
    }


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


def release_components(gesture: list[dict], release_index: int, frame: float) -> list | None:
    """Per component (log width, anchor x, anchor y): the signed steps per
    display frame into the frame before the release, into the release
    frame and into the frame after it."""
    release = gesture[release_index]
    if release_index < 2 or release_index + 1 >= len(gesture):
        return None
    start, layers = release.get("settleStart"), release.get("settleStartLayers")
    if layers is None:
        # Logs from before the start's layers were written: the frame
        # before the release, which is the start unless the fingers' last
        # move came in the release frame.
        layers = [[l[0], *l[3:6]] for l in gesture[release_index - 1].get("layers") or [] if l[1] > 0]
    if not start or not layers:
        return None
    # The step into the frame before the release starts at the last frame
    # whose touches moved: a frame that got no new touches (the input
    # skipped it) leaves the next one two frames of the fingers' motion.
    begin = release_index - 2
    while begin > 0 and gesture[begin].get("touches") \
            and gesture[begin]["touches"] == gesture[begin - 1].get("touches"):
        begin -= 1
    window = [gesture[begin], *gesture[release_index - 1:release_index + 2]]
    drawn = [{l[0]: l for l in row.get("layers") or []} for row in window]
    shared = [l for l in layers if all(l[0] in d for d in drawn)]
    if not shared or any(row.get("logWidth") is None for row in window):
        return None
    columns, scale, x, y = shared[0][:4]
    anchor = ((start[1] - x) / scale, (start[2] - y) / scale)
    values = []
    for row, layer in zip(window, drawn):
        s, tx, ty = layer[columns][3:6]
        values.append((row["logWidth"], s * anchor[0] + tx, s * anchor[1] + ty, row.get("presented", row["target"])))
    steps = []
    for index, (a, b) in enumerate(zip(values, values[1:])):
        frames = max(round((b[3] - a[3]) / frame), 1)
        if index == 0:
            # The fingers' own step before the release, per display frame of
            # their motion: by the touches' times, as the input does not
            # arrive once per display frame (a frame that got no touch shows
            # the same picture, and the next one a whole touch step).
            first, last = window[0].get("touchTime"), window[1].get("touchTime")
            if first is not None and last is not None and last - first > frame / 4:
                frames = (last - first) / frame
        steps.append([(b[i] - a[i]) / frames for i in range(3)])
    # The release frame shows the fingers' motion from the picture before
    # it to their newest touches, and then the spring's time: one frame,
    # unless the touches came with a gap (the release frame then shows the
    # fingers where they lifted, as a pinch frame after a gap does).
    clock, spring_time = release.get("releaseClock"), release.get("settleTime")
    if clock and len(clock) >= 3 and clock[2] >= 0 and spring_time is not None:
        covered = max((clock[0] - clock[2] + spring_time) / frame, 1.0)
        span = (values[2][3] - values[1][3]) / frame
        if covered > max(round(span), 1) + 0.25:
            steps[1] = [(values[2][i] - values[1][i]) / covered for i in range(3)]
    return [[steps[0][i], steps[1][i], steps[2][i]] for i in range(3)]


def mask_coverage(result: dict, gesture: list[dict]) -> None:
    """The mask covers the viewport below its line, and every pinch and
    settle frame draws a cell there."""
    fail = result["failures"]
    masked = []
    uncovered = []
    blank = []
    for row in gesture:
        width, height = row["viewport"]
        top = 0.0
        mask = row.get("mask")
        if mask is None and row.get("clipTop") is not None:
            # A log from before the probe read the mask layer: the mask was
            # three viewports wide and tall from the line down.
            mask = [-width, row["clipTop"], 3 * width, 3 * height]
        if mask is not None:
            x, y, w, h = mask
            masked.append(row["frame"])
            top = max(y, 0.0)
            if y < -0.5 or y >= height or x > 0.5 or x + w < width - 0.5 or y + h < height - 0.5:
                uncovered.append((row["frame"], [round(v, 1) for v in mask]))
        if row["phase"] not in ("pinch", "settle"):
            continue
        # A cell shows on screen when part of it does: its center may be
        # off screen (a 1-column card zoomed and dragged sideways). Its
        # half-width is a little under half a column's at its scale.
        def reach(c: list) -> float:
            return 0.4 * width / (c[0] + 1) * c[8]
        drawn = any(
            c[9] >= VISIBLE_ALPHA
            and -reach(c) <= c[2] <= width + reach(c)
            and top - reach(c) <= c[3] <= height + reach(c)
            for c in row.get("cells", [])
        )
        if not drawn:
            blank.append(row["frame"])
    result["mask"] = {"frames": len(masked), "uncovered": len(uncovered), "blank": len(blank)}
    if uncovered:
        fail.append(f"{len(uncovered)} frames with a mask that leaves the viewport undrawn: {uncovered[:5]}")
    if blank:
        fail.append(f"{len(blank)} pinch or settle frames draw no cell on screen: frames {blank[:10]}")


def analyze(
    gesture: list[dict],
    previous: list[dict] | None = None,
    last: bool = True,
    lead_in: list[dict] | None = None,
) -> dict:
    """`lead_in`: for the first gesture, the rows logged before it."""
    before = ((previous or lead_in or [])[-1:] or [None])[0]
    result = analyze_gesture(gesture, previous, last, before)
    # The first frame of a pinch counts too: its cell changes and its bars
    # are measured from the last frame logged before it. When a touch
    # grabbed the zoom in its release frame, the previous gesture ends with
    # a copy of that frame (`handover`); the frame before it is the real one.
    lead = [r for r in (previous or lead_in or []) if r.get("phase") != "handover"]
    frame_budget(result, lead[-1:] + gesture, result.get("longFrames", []))
    return result


def analyze_gesture(
    gesture: list[dict], previous: list[dict] | None, last: bool, before: dict | None = None
) -> dict:
    """`before`: the frame logged before the gesture's first."""
    result: dict = {
        "frames": len(gesture),
        "firstFrame": gesture[0]["frame"],
        "failures": [],
    }
    fail = result["failures"]
    mask_coverage(result, gesture)
    # This gesture's rows and the previous one's: the bars' open inset.
    context = (previous or []) + gesture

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
        touches = row.get("touches") or []
        if centroid:
            for layer in row.get("anchorLayers", []):
                if len(touches) == 1:
                    # One finger scrolls: across, the content holds (see
                    # `sideways`); past an end it lags by the rubber band.
                    held_y = centroid[1] - row.get("scrollBand", 0.0)
                    anchor_error = max(
                        anchor_error, abs(held_y - layer[2]), abs(held_y - layer[4])
                    )
                    continue
                anchor_error = max(
                    anchor_error,
                    dist(centroid, layer[1:3]),
                    dist(centroid, layer[3:5]),
                )
        layer_fingers = [
            [entry[1 + 2 * k:3 + 2 * k] for k in range((len(entry) - 1) // 2)]
            for entry in row.get("fingerLayers") or []
        ]
        if not layer_fingers and row.get("fingerLayer"):
            layer_fingers = [row["fingerLayer"]]
        if "began" in (row.get("events") or []) or "rebase" in (row.get("events") or []):
            start_angle = None
            # A pinch from rest holds the content that was under the pair
            # where it started, before the recognizer took it: its turn
            # counts from there.
            start = row.get("startTouches") or []
            if "began" in (row.get("events") or []) and len(start) == 2:
                start_angle = math.atan2(start[1][1] - start[0][1], start[1][0] - start[0][0])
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
                if len(touches) == 1:
                    finger_error = max(finger_error, abs(expected[1] - row.get("scrollBand", 0.0) - drawn[1]))
                    continue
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
        # Only drawn layers: one at zero opacity shows nothing, and the
        # gallery may place it again (it joins from the fingers anew).
        layers = {layer[0]: layer for layer in row.get("layers") or [] if len(layer) >= 6 and layer[2] > 0}
        joined = {columns: point for columns, point in joined.items() if columns in layers}
        if reference is None:
            continue
        for columns, layer in layers.items():
            scale, tx, ty = layer[3], layer[4], layer[5]
            if columns not in joined:
                # Under one finger past an end the content it holds lags it
                # by the rubber band.
                band = row.get("scrollBand", 0.0) if len(row.get("touches") or []) == 1 else 0.0
                joined[columns] = ((reference[0] - tx) / scale, (reference[1] - band - ty) / scale)
                continue
            q = joined[columns]
            if len(row.get("touches") or []) == 1:
                # One finger scrolls: it holds the content's height under
                # it, and across the content does not move (`sideways`).
                lock_error = max(lock_error, abs(scale * q[1] + ty - reference[1] + row.get("scrollBand", 0.0)))
                continue
            lock_error = max(lock_error, dist((scale * q[0] + tx, scale * q[1] + ty), reference))
    result["lock"] = round(lock_error, 6)

    # Past an end of the scroll range one finger pulls against UIScrollView's
    # rubber band: the offset moves (1 - 1 / (x * 0.55 / d + 1)) * d for the
    # finger's pull x past the end (`scrollPull`: x, the offset's move, d),
    # and the pull follows the finger one to one.
    band_formula = 0.0
    band_rows = 0
    previous_pull = None
    for row in pinch:
        touches = row.get("touches") or []
        pull = row.get("scrollPull")
        events = row.get("events") or []
        if pull is None or len(touches) != 1 or "began" in events or "rebase" in events:
            previous_pull = None
            continue
        raw, banded, height = pull[:3]
        if height > 0:
            expected = math.copysign((1 - 1 / (abs(raw) * 0.55 / height + 1)) * height, raw)
            band_formula = max(band_formula, abs(expected - banded))
        if abs(raw) > 1e-6:
            band_rows += 1
            if previous_pull is not None and abs(previous_pull[0]) > 1e-6:
                band_formula = max(band_formula, abs((raw - previous_pull[0]) + (touches[0][1] - previous_pull[1])))
        previous_pull = (raw, touches[0][1])
    result["scrollBand"] = {"frames": band_rows, "error": round(band_formula, 4)}
    if band_formula > ANCHOR_LIMIT:
        fail.append(f"the rubber band under one finger is {band_formula:.3f} pt off UIScrollView's")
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

    # The two arrangements of a crossfade draw the card whose row they share
    # at the same height.
    shared_error = 0.0
    shared_frames = 0
    unshared = []
    for row in gesture:
        if "sharedCards" not in row:
            continue
        entries = [e for e in row["sharedCards"] if len(e) >= 11 or (len(e) == 4 and e[3] == -1)]
        if not entries:
            unshared.append(row["frame"])
            continue
        shared_frames += 1
        for entry in entries:
            if len(entry) < 11:
                continue  # off screen in one of them
            own, partner = entry[3:7], entry[7:11]
            edges = lambda r: (r[1], r[1] + r[3])
            shared_error = max(
                shared_error, max(abs(a - b) for a, b in zip(edges(own), edges(partner)))
            )
    result["shared"] = {"frames": shared_frames, "error": round(shared_error, 4)}

    # A crossfade reflows the grid: the wider grid reaches past the narrower
    # one on both sides.
    edge_error = 0.0
    edge_frames = []
    for row in gesture:
        drawn = {layer[0] for layer in row.get("layers") or [] if len(layer) >= 3 and layer[2] > 0}
        grids = [grid for grid in row.get("grids") or [] if grid[0] in drawn]
        worst = 0.0
        for a, b in itertools.combinations(grids, 2):
            wide, narrow = (a, b) if a[2] - a[1] >= b[2] - b[1] else (b, a)
            worst = max(worst, wide[1] - narrow[1], narrow[2] - wide[2])
        if worst > SHARED_LIMIT:
            edge_frames.append((row["frame"], round(worst, 1)))
        edge_error = max(edge_error, worst)
    result["edges"] = round(edge_error, 3)
    if edge_frames:
        fail.append(f"a crossfading grid sticks out on one side by up to {edge_error:.1f} pt: frames {edge_frames[:4]}")
    if shared_error > SHARED_LIMIT:
        fail.append(f"the shared row differs between the crossfading grids by {shared_error:.3f} pt")
    if unshared:
        fail.append(f"two grids drawn without a shared card in frames {unshared[:5]}")

    # The bars and the header hold while the fingers are down.
    result["bars"] = bars(pinch, context, fail, "pinch", before)
    result["bars"]["finger"] = finger_bars(gesture, fail)
    result["bars"]["field"] = field_steps(gesture, fail)
    result["bars"]["wait"] = release_bars(gesture, fail)
    # Nothing scrolls sideways.
    result["sideways"] = sideways(gesture, fail)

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
    banded_rebases = 0
    for index, row in enumerate(gesture):
        if "rebase" not in (row.get("events") or []) or index == 0 or "rebases" not in row:
            continue
        previous = gesture[index - 1]
        if not previous.get("touches") or not row.get("touches"):
            continue
        rebases += 1
        if abs(band_of(previous)) > 1e-6 or abs(band_of(row)) > 1e-6:
            # One finger past an end of the scroll range moved the content
            # by the rubber band within the frame, which the touches at the
            # changes do not show; `scrollBand` checks the band.
            banded_rebases += 1
            continue
        move = finger_motion(previous["touches"], row["rebases"], row["touches"])
        before_cells = cells_by_path(previous)
        # Only arrangements on screen in both frames: one drawn at zero
        # opacity (built ahead) is placed again under the new fingers, so
        # that it shares the card under them when it fades in.
        before_scales = {l[0]: l[3] for l in previous.get("layers") or [] if l[2] > 0}
        after_scales = {l[0]: l[3] for l in row.get("layers") or [] if l[2] > 0}
        for path, cell in cells_by_path(row).items():
            old = before_cells.get(path)
            columns = path[0] + 1
            if old is None or columns not in before_scales or columns not in after_scales:
                continue
            predicted = move((old[2], old[3]), after_scales[columns] / before_scales[columns])
            rebase_error = max(rebase_error, dist(predicted, (cell[2], cell[3])))
    # Through a finger change every touch moves by at most a finger's step.
    finger_steps = sorted(
        max(dist(a, b) for a, b in zip(r0["touches"], r1["touches"]))
        for r0, r1 in zip(pinch, pinch[1:])
        if r0.get("touches") and r1.get("touches") and len(r0["touches"]) == len(r1["touches"])
        and "rebase" not in (r1.get("events") or [])
    )
    usual_step = finger_steps[len(finger_steps) // 2] if finger_steps else 0.0
    jump_limit = max(15.0, 3 * usual_step)
    input_jump = 0.0
    for index, row in enumerate(gesture):
        if "rebase" not in (row.get("events") or []) or index == 0:
            continue
        chain = [gesture[index - 1].get("touches") or []]
        for before, after in row.get("rebases") or []:
            chain += [touch_points(before), touch_points(after)]
        chain.append(row.get("touches") or [])
        chain = [c for c in chain if c]
        for a, b in zip(chain, chain[1:]):
            input_jump = max(input_jump, matched_jump(a, b))
    if input_jump > jump_limit:
        fail.append(
            f"a touch jumped {input_jump:.1f} pt through a finger change (input artifact; limit {jump_limit:.1f})"
        )

    # The content under each finger that stays down stays under it.
    remaining_error = 0.0
    for index, row in enumerate(gesture):
        if "rebase" not in (row.get("events") or []) or index == 0:
            continue
        previous = gesture[index - 1]
        before, after = previous.get("touches") or [], row.get("touches") or []
        if not before or not after:
            continue
        banded = any(
            r.get("rawLogWidth") is not None and r.get("logWidth") is not None
            and abs(r["rawLogWidth"] - r["logWidth"]) > 1e-6
            for r in (previous, row)
        )
        layers_before = {l[0]: l for l in previous.get("layers") or []}
        layers_after = {l[0]: l for l in row.get("layers") or []}
        common = [c for c in layers_before if c in layers_after]
        if banded or not common or abs(band_of(previous)) > 1e-6 or abs(band_of(row)) > 1e-6:
            continue
        columns = max(common, key=lambda c: layers_before[c][1])
        _, _, _, s0, x0, y0 = layers_before[columns][:6]
        _, _, _, s1, x1, y1 = layers_after[columns][:6]
        staying, twist = staying_touches(before, row.get("rebases") or [], after)
        for touch, start in staying:
            content = ((start[0] - x0) / s0, (start[1] - y0) / s0)
            drawn = (s1 * content[0] + x1, s1 * content[1] + y1)
            if len(before) == 1 or len(after) == 1:
                # One finger scrolls: only its height moves the grid. A
                # finger that lifts in the frame in which the pair also
                # turned took the turn's move with it (the two-finger steps
                # before the lift), as with two fingers.
                remaining_error = max(remaining_error, abs(drawn[1] - touch[1]) - twist)
                continue
            remaining_error = max(remaining_error, dist(drawn, touch) - twist)
    result["rebase"] = {
        "count": rebases, "banded": banded_rebases,
        "error": round(rebase_error, 4), "remaining": round(remaining_error, 4),
        "inputJump": round(input_jump, 2),
    }
    if rebase_error > REBASE_LIMIT:
        fail.append(f"rebase {rebase_error:.3f} pt")
    if remaining_error > REBASE_LIMIT:
        fail.append(f"the content under a finger that stayed down jumped {remaining_error:.3f} pt at a rebase")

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
    # A rotation ends the settle: frame-to-frame checks stop there.
    settle_rows = [r for r in same_viewport(gesture[release_index:end_index]) if r["phase"] == "settle"]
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

    # The spring starts from the last pinch picture (`settleStartLayers`).
    # When the release frame draws the spring past its start, it is the
    # spring's step from that picture: from the frame before it, moved to
    # the start first when the fingers' last move came in the release frame
    # itself (it then shows that part step and the spring's rest of the
    # frame). Each later frame is the previous one moved by the spring's
    # own step.
    release_error = 0.0
    settle_error = 0.0
    step = 0.0
    released = False
    start = release.get("settleStart")
    release_time = release.get("settleTime") or 0
    if start is not None and release_index > 0 and "settleValue" in release and release_time > 0:
        before = moved_to(gesture[release_index - 1], release.get("settleStartLayers"))
        before["settleValue"] = start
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

        clock = release.get("releaseClock")
        if clock and len(clock) >= 3 and "presented" in release:
            # The release frame shows the touch time of the last picture
            # drawn in an earlier frame plus the frames since; the spring
            # starts at the newest picture's touch time; at most one frame.
            newest, earlier_presented, earlier_touch = clock[:3]
            expected = 0.0
            if earlier_presented > 0:
                shown = release["presented"] - earlier_presented + earlier_touch
                expected = min(max(shown - newest, 0.0), frame)
            clock_error = abs(release_time - expected)
            result["releaseTime"] = round(release_time * 1_000, 2)
        elif release_time > 0:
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
    components = release_components(gesture, release_index, frame)
    if components and "presented" in gesture[release_index - 1]:
        ratios = {}
        low, high = RELEASE_STEP_RANGE
        for name, (before_step, release_step, after_step), floor in zip(
            ("logWidth", "x", "y"), components, (0.002, 0.5, 0.5)
        ):
            mean = (abs(before_step) + abs(after_step)) / 2
            if mean > floor:
                ratios[name] = round(release_step * math.copysign(1, before_step) / mean, 3)
            if abs(before_step) <= floor or abs(after_step) <= floor or before_step * after_step < 0:
                continue
            way = math.copysign(1, before_step)
            smaller, larger = sorted((abs(before_step), abs(after_step)))
            if not low * smaller <= way * release_step <= high * larger:
                fail.append(
                    f"release frame steps {release_step:.4g} in {name} between {before_step:.4g} and "
                    f"{after_step:.4g}"
                )
        result["releaseStepRatio"] = ratios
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

    # Once the settle has brought the offset to its rest offset, the bars
    # stay as they are: a scroll that springs back to its top never passes
    # it, so the search field does not shrink and grow back.
    if not interrupted:
        rest_offset = gesture[settled_index].get("offsetY")
        tail = []
        for row in same_viewport(gesture[release_index:settled_index + 1]):
            if "offsetY" not in row or not row.get("searchBar"):
                continue
            # In a crossfade the header lies between two grids' tops; the
            # check starts once one arrangement is left.
            weighted = [layer for layer in row.get("layers") or [] if layer[1] > 0]
            if len(weighted) > 1:
                tail = []
                continue
            tail.append(row)
        if rest_offset is not None and tail:
            side = tail[0]["offsetY"] - rest_offset
            reached = next((
                i for i, r in enumerate(tail)
                if abs(r["offsetY"] - rest_offset) <= 1 / 6 or (r["offsetY"] - rest_offset) * side < 0
            ), None)
            # From there the field may only come the rest of the way to
            # its rest height, never move away from it.
            changes = []
            if reached is not None:
                rest_height = gesture[settled_index].get("searchBar", tail[-1]["searchBar"])[1]
                for a, b in zip(tail[reached:], tail[reached + 1:]):
                    if abs(b["searchBar"][1] - rest_height) > abs(a["searchBar"][1] - rest_height) + 0.01:
                        changes.append((b["frame"], round(a["searchBar"][1], 2), round(b["searchBar"][1], 2)))
            result["barsAfterRest"] = len(changes)
            if changes:
                fail.append(
                    f"the search field moved away from its rest height {len(changes)} times after the settle "
                    f"reached its rest offset: {changes[:4]}"
                )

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

    # And a settle.
    result["bars"]["settle"] = bars(settle_rows, context, fail, "settle")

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
    # the settle and then stops; rows after a gap, or from a scroll (the
    # probe keeps logging while cells are built ahead at rest), belong to
    # whatever the attendee did next, not to this zoom.
    tail = []
    for row in gesture[settled_index:]:
        if tail and (row["t"] - tail[-1]["t"] > 0.1 or row.get("scrolling")):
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
            "layoutPrepare", "attributesQuery", "aheadArtworkRequest", "aheadPlaceholderShown",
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

    # A card built ahead may get its text a frame or two later, drawn off
    # the main thread, but never while it is drawn.
    textless = sorted({
        row["frame"] for row in gesture for cell in row.get("cells", [])
        if len(cell) > 11 and cell[11] and cell[9] >= VISIBLE_ALPHA
    })
    result["textlessFrames"] = len(textless)
    if textless:
        fail.append(f"{len(textless)} frames draw a card without its text: {textless[:5]}")

    work = [r["workMs"] for r in gesture if r["phase"] in ("pinch", "settle")]
    result["workMs"] = {"max": round(max(work or [0]), 3), "p95": round(percentile(work, 0.95), 3)}
    probe = [r.get("probeMs", 0) for r in gesture if r["phase"] in ("pinch", "settle")]
    result["probeMs"] = {"max": round(max(probe or [0]), 3), "p95": round(percentile(probe, 0.95), 3)}
    builds = [
        r["timersMs"]["cellForItem"] for r in gesture
        if r["phase"] in ("pinch", "settle") and "cellForItem" in (r.get("timersMs") or {})
    ]
    result["cellBuildMs"] = round(max(builds or [0]), 3)
    timing(result, gesture)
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


def timing(result: dict, gesture: list[dict]) -> None:
    """Frame intervals on screen and the main thread's time per frame.

    The interval is between the display frames two samples reached
    (`target`): a frame the main thread or the render server could not
    finish in time stays on screen for two display frames or more. Each
    long interval is reported with the main-thread time of the frame that
    ended it (`mainMs`: everything from each wake-up of the run loop to the
    end of its Core Animation commit; `commitMs`: the commits, which lay out
    cells and draw their text), and the cells that frame built and created,
    and the analyzer counts the long frames whose main thread ran for less
    than half a display frame (`mainCpuMs`, its CPU time): those waited
    for the Mac or the render server, not for the app. The first frame of
    a pinch is left out: it carries the time since the last frame before
    the pinch.
    """
    fail = result["failures"]
    rows = [
        r for r in gesture
        if r["phase"] in ("pinch", "settle") and "began" not in (r.get("events") or [])
    ]
    if not rows or "mainMs" not in rows[0]:
        return
    main = [r["mainMs"] for r in rows]
    result["mainMs"] = {
        "max": round(max(main), 3),
        "p95": round(percentile(main, 0.95), 3),
        "median": round(percentile(main, 0.5), 3),
        "overBudget": sum(1 for m in main if m > WORK_BUDGET_MS),
        "frames": len(main),
    }
    if "mainCpuMs" in rows[0]:
        cpu = [r["mainCpuMs"] for r in rows]
        result["mainMs"]["cpuMax"] = round(max(cpu), 3)
        result["mainMs"]["cpuP95"] = round(percentile(cpu, 0.95), 3)
    commit = [r.get("commitMs", 0) for r in rows]
    result["commitMs"] = {"max": round(max(commit), 3), "p95": round(percentile(commit, 0.95), 3)}
    # Frames over the budget that built cells.
    over_building = 0
    for a, b in zip(gesture, gesture[1:]):
        if b["phase"] in ("pinch", "settle") and "began" not in (b.get("events") or []) \
                and b["mainMs"] > WORK_BUDGET_MS:
            if counter_delta(a, b, "cellForItem") > 0:
                over_building += 1
    result["mainMs"]["overBudgetBuildingCells"] = over_building
    # Frames whose CPU time went over the budget, and those of them that
    # changed which cells exist.
    if "mainCpuMs" in rows[0]:
        over_cpu = []
        counted = {id(r) for r in rows}
        for a, b in zip(gesture, gesture[1:]):
            if id(b) in counted and b.get("mainCpuMs", 0) > WORK_BUDGET_MS:
                over_cpu.append(cell_changes(a, b))
        result["cpuOverBudget"] = {
            "frames": len(over_cpu),
            "changingCells": sum(1 for c in over_cpu if any(c.values())),
        }
    release_cpu(result, gesture)
    # Display-frame intervals, from the frame that ended each one.
    pairs = [
        (a, b) for a, b in zip(gesture, gesture[1:])
        if b["phase"] in ("pinch", "settle") and "began" not in (b.get("events") or [])
        and "target" in a and "target" in b
    ]
    long = []
    worst = 0.0
    for a, b in pairs:
        interval = (b["target"] - a["target"]) * 1_000
        worst = max(worst, interval)
        if interval > MAX_INTERVAL_MS:
            long.append({
                "frame": b["frame"],
                "ms": round(interval, 1),
                "mainMs": round(b["mainMs"], 2),
                "cpuMs": round(b.get("mainCpuMs", -1), 2),
                "commitMs": round(b.get("commitMs", 0), 2),
                **cell_changes(a, b),
            })
    result["intervalMs"] = round(worst, 1)
    result["longFrames"] = long
    idle = sum(1 for entry in long if 0 <= entry["cpuMs"] < HALF_FRAME_MS)
    result["longFramesAppIdle"] = idle
    if long:
        with_cells = sum(1 for entry in long if entry["cells"] > 0)
        worst_entry = max(long, key=lambda entry: entry["ms"])
        fail.append(
            f"{len(long)} frames on screen longer than {MAX_INTERVAL_MS:.0f} ms "
            f"({with_cells} built cells, {idle} with under {HALF_FRAME_MS:.0f} ms of main-thread CPU), "
            f"worst {worst_entry}"
        )


def frame_budget(result: dict, gesture: list[dict], long: list[dict]) -> None:
    """Each pinch and settle frame's main-thread work against a 120 Hz frame,
    and where it went: the zoom's own code (`zoom`: the pinch handler and
    the settle tick), the collection view's layout pass inside it
    (`zoomLayout`), cell builds (`cellForItem`), the cover prefetch, and
    everything else UIKit and Core Animation did in the frame (`other`: the
    bars, the commit). `shownBuilds` counts cells a frame had to build
    because it showed a card that had none built ahead (no budget limits
    those here). Any frame over FRAME_120_MS of CPU fails, whatever it did,
    and so does a missed frame (on screen longer than MAX_INTERVAL_MS) whose
    own CPU time went over HALF_FRAME_MS: the app, not the Mac, missed it.
    A settle frame (the release frame included) that built a cell for a
    card on screen fails too: the cells a settle shows are built before.
    The bars hold while two fingers pinch, and move as in a scroll under
    one finger and in the settle: a frame that opens or closes the search
    field costs UIKit what that frame of a plain scroll costs (median 4.1,
    p90 6.9, max 16.3 ms over 74 frames at a load average of 10,
    round-10/plain-scroll). Such a frame under one finger (one that scrolls
    the grid, or the glide after it lifts) over the budget whose own zoom
    work (`own_work`: without UIKit's answer to the new offset inside the
    offset setter) stays within WORK_BUDGET_MS is reported (`scrollBars`),
    not failed. After two fingers lift, the bars open or close the search field
    over several frames (`field_steps`). Only the two at its ends, the one
    that takes the field away from fully open or fully closed and the one
    that brings it there, are reported instead of failed: UIKit spends up
    to 11 ms on each whatever the step (it lays the bar out again, and on
    closing starts the scroll edge effect), as in the same frames of a
    plain scroll. Over six scrolls from the top and back at a load average
    of 7 to 8 those frames took 3.7 to 10.6 ms (6 of 18 over 8.33 ms), and
    the frames between them 3.0 to 5.8 ms. Any other two-finger settle
    frame over the budget fails."""
    fail = result["failures"]
    over = []
    scroll_bars = []
    shown_builds = 0
    settle_builds = []
    jumps = []
    glides = False
    opened = open_field_height(gesture)
    for a, b in zip(gesture, gesture[1:]):
        events = b.get("events") or []
        if "release" in events:
            # The settle after a release glides when one finger lifted.
            glides = a.get("trackerTouches") == 1
        if "began" in events:
            glides = False
        one_finger = (b["phase"] == "pinch" and b.get("trackerTouches") == 1) \
            or (b["phase"] == "settle" and glides)
        if b["phase"] not in ("pinch", "settle") or "mainCpuMs" not in b:
            continue
        built_shown = counter_delta(a, b, "shownBuild")
        shown_builds += built_shown
        if b["phase"] == "settle" and built_shown > 0:
            settle_builds.append({"frame": b["frame"], "shownBuilds": built_shown, **cell_changes(a, b)})
        cpu = b["mainCpuMs"]
        if cpu <= FRAME_120_MS:
            continue
        if input_jump(b):
            jumps.append({"frame": b["frame"], "cpu": round(cpu, 2), "shownBuilds": built_shown})
            continue
        timers = b.get("timersMs") or {}
        zoom = timers.get("pinch", 0) + timers.get("settle", 0)
        heights = (a.get("searchBar") or [0, 0])[1], (b.get("searchBar") or [0, 0])[1]
        field_end = any(height < 0.01 or height > opened - 0.01 for height in heights)
        own = own_work(timers)
        if (one_finger or field_end) and moves_search_field(a, b) and own <= WORK_BUDGET_MS:
            scroll_bars.append({
                "frame": b["frame"], "cpu": round(cpu, 2), "zoom": round(zoom, 2), "own": round(own, 2),
                "accessibilityReads": counter_delta(a, b, "accessibilityRead"),
            })
            continue
        over.append({
            "frame": b["frame"],
            "cpu": round(cpu, 2),
            "zoom": round(zoom, 2),
            "own": round(own, 2),
            "uikitOffset": round(timers.get("zoomOffset", 0), 2),
            "zoomLayout": round(timers.get("zoomLayout", 0), 2),
            "cellBuilds": round(timers.get("cellForItem", 0), 2),
            "prefetch": round(timers.get("coverPrefetch", 0), 2),
            "other": round(max(cpu - zoom, 0), 2),
            "events": b.get("events") or [],
            "shownBuilds": counter_delta(a, b, "shownBuild"),
            # An accessibility client (XCUITest's snapshots) read the
            # gallery in this frame: its main-thread time is in the frame.
            "accessibilityReads": counter_delta(a, b, "accessibilityRead"),
            **cell_changes(a, b),
        })
    building = [entry for entry in over if entry["cells"] > 0]
    busy_missed = [entry for entry in long if entry["cpuMs"] >= HALF_FRAME_MS]
    result["budget"] = {
        "overCpu": len(over),
        "settleShownBuilds": sum(entry["shownBuilds"] for entry in settle_builds),
        "overCpuBuilding": len(building),
        "missed": len(long),
        "missedBuilding": sum(1 for entry in long if entry["cells"] > 0),
        "missedBusy": len(busy_missed),
        "shownBuilds": shown_builds,
        "inputJumps": len(jumps),
        "scrollBars": len(scroll_bars),
        "scrollBarsWorst": max((entry["cpu"] for entry in scroll_bars), default=0.0),
    }
    if scroll_bars:
        result["scrollBarsFrames"] = scroll_bars
    result["overCpuFrames"] = over
    if jumps:
        result["inputJumpFrames"] = jumps
    if over:
        worst = max(over, key=lambda entry: entry["cpu"])
        fail.append(
            f"{len(over)} frames over {FRAME_120_MS:.2f} ms of main-thread CPU "
            f"({len(building)} of them changed cells), worst {worst}"
        )
    if settle_builds:
        fail.append(
            f"{len(settle_builds)} settle frames built cells for cards on screen: {settle_builds[:4]}"
        )
    if busy_missed:
        worst = max(busy_missed, key=lambda entry: entry["cpuMs"])
        fail.append(
            f"{len(busy_missed)} missed frames spent {HALF_FRAME_MS:.0f} ms or more of main-thread CPU, worst {worst}"
        )


def input_jump(row: dict) -> bool:
    """True for a pinch's first frame that already draws arrangements more
    than one step from the one it started at rest in, in a log taken with
    --whole-pinch-input: the whole pinch arrived before the recognizer
    began (XCUIElement.pinch does this), so the frame shows a screenful no
    pinch from rest builds ahead. Such a frame is reported (`inputJumps`)
    and not held to the budget. Without the flag every first frame is: one
    that arrives late because the main thread was busy is the costly kind
    the budget is there to catch."""
    if not WHOLE_PINCH_INPUT:
        return False
    if "began" not in (row.get("events") or []) or "restColumns" not in row:
        return False
    drawn = [layer[0] for layer in row.get("layers") or [] if layer[1] > 0]
    return bool(drawn) and min(abs(columns - row["restColumns"]) for columns in drawn) > 1


def cell_changes(a: dict, b: dict) -> dict:
    """The cells frame `b` built (`cellForItem`), created, added to the
    collection view and took out of it."""
    return {
        "cells": counter_delta(a, b, "cellForItem"),
        "created": counter_delta(a, b, "cellCreated"),
        "added": counter_delta(a, b, "cellShown"),
        "removed": counter_delta(a, b, "cellRemoved"),
    }


def own_work(timers: dict) -> float:
    """The gallery's own main-thread time in a frame: its pinch and settle
    callbacks, less what UIKit spends inside the content offset setter the
    zoom calls (`zoomOffset`): the navigation controller and its bar
    appearance observers answering the new offset, as they answer a
    scroll's, among them the Swift runtime's one-time conformance lookup of
    the first scroll off the top in a launch. The gallery's own scroll
    delegate runs in there too and counts as its own (`didScroll`)."""
    zoom = timers.get("pinch", 0) + timers.get("settle", 0)
    return max(zoom - timers.get("zoomOffset", 0), 0) + timers.get("didScroll", 0)


def moves_search_field(a: dict, b: dict) -> bool:
    """True when the search field's height changes from frame `a` to `b`."""
    field = (a.get("searchBar") or [0, 0])[1], (b.get("searchBar") or [0, 0])[1]
    return abs(field[1] - field[0]) > 0.01


def release_cpu(result: dict, gesture: list[dict]) -> None:
    """The release frame's and the next frame's main-thread CPU time, split
    by what spent it; over RELEASE_CPU_LIMIT_MS fails."""
    index = next((i for i, r in enumerate(gesture) if "release" in (r.get("events") or [])), None)
    if index is None or index == 0 or "mainCpuMs" not in gesture[index]:
        return
    frames = []
    one_finger = gesture[index - 1].get("trackerTouches") == 1
    for i in (index, index + 1):
        if i >= len(gesture) or gesture[i]["phase"] != "settle":
            continue
        row, before = gesture[i], gesture[i - 1]
        timers = row.get("timersMs") or {}
        cpu = row["mainCpuMs"]
        zoom = timers.get("pinch", 0) + timers.get("settle", 0)
        layout = timers.get("layout", 0)
        commit = row.get("commitMs", 0)
        entry = {
            "frame": row["frame"],
            "cpu": round(cpu, 2),
            "zoom": round(zoom, 2),
            "layout": round(layout, 2),
            "cellBuilds": round(timers.get("cellForItem", 0), 2),
            "commit": round(commit, 2),
            # The layout the zoom forces runs inside its own time.
            "other": round(max(cpu - zoom - commit - max(layout - zoom, 0), 0), 2),
            **cell_changes(before, row),
            # Cells the release's own hold draw built (cards it shows that
            # had none); the rest of the frame's cell changes come from the
            # pinch update the same display frame ran before it.
            "holdBuilds": counter_delta(before, row, "holdBuild"),
        }
        frames.append(entry)
        if one_finger and moves_search_field(before, row) and own_work(timers) <= WORK_BUDGET_MS:
            # A one-finger flick's glide moves the bars from its first
            # frame, as a scroll's deceleration does: what UIKit spends on
            # them is what a scroll's frame spends (see `frame_budget`).
            # After a pinch the bars start two frames after the release.
            entry["scrollBars"] = True
            continue
        if cpu > RELEASE_CPU_LIMIT_MS:
            which = "release frame" if i == index else "frame after the release"
            result["failures"].append(
                f"{which} took {cpu:.2f} ms of main-thread CPU (limit {RELEASE_CPU_LIMIT_MS:.0f} ms): {entry}"
            )
    result["releaseCpu"] = frames


def describe(index: int, result: dict) -> str:
    status = "PASS" if not result["failures"] else "FAIL"
    parts = [
        f"gesture {index} (frame {result['firstFrame']}, at {result.get('startPosition')} of the content, "
        f"{result['pinchFrames']} pinch, "
        f"{result.get('settleFrames', 0)} settle frames, to {result.get('settleColumns')} columns): {status}",
        f"  anchor {result['anchor']} pt, fingers {result['fingers']} pt "
        f"(twist {result['fingerTwist']} pt), lock {result.get('lock')} pt, scale {result['scale'] * 100:.3f} %, "
        f"rubber band {result['rubberBand']['frames']} frames {result['rubberBand']['error'] * 100:.3f} %, "
        f"crossfade {result.get('crossfade')}, shared card {result.get('shared')}, edges {result.get('edges')} pt, "
        f"bars {result.get('bars')}, "
        f"mask {result.get('mask')}, sideways {result.get('sideways')}",
        f"  rebase {result['rebase']}, release {result.get('release')}, clock {result.get('clock')} ms, "
        f"settle {result.get('settle')} pt, settle anchor {result.get('settleAnchor')} pt, "
        f"hand-off {result.get('handoff')}",
        f"  release velocity {result.get('releaseVelocity')}, fingers {result.get('fingerVelocity')}, "
        f"steps {result.get('releaseSteps')} (ratios {result.get('releaseStepRatio')}), travel {result.get('travel')}, "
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
        f"  main thread {result.get('mainMs')} ms, commits {result.get('commitMs')} ms, "
        f"longest frame {result.get('intervalMs')} ms, CPU over budget {result.get('cpuOverBudget')}, "
        f"budget {result.get('budget')}",
        f"  release CPU {result.get('releaseCpu')}",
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
    parser.add_argument(
        "--whole-pinch-input", action="store_true",
        help="the pinches arrive whole before their first frame (XCUIElement.pinch): "
        "exempt a first frame that jumps past the next arrangement from the frame budget",
    )
    arguments = parser.parse_args()
    global REQUIRE_NO_OVERSHOOT, WHOLE_PINCH_INPUT
    REQUIRE_NO_OVERSHOOT = arguments.reduce_motion
    WHOLE_PINCH_INPUT = arguments.whole_pinch_input

    everything = {}
    failed = False
    for path in arguments.logs:
        rows = load(path)
        FIELD_HEIGHTS.clear()
        for row in rows:
            if row.get("searchBar") and "viewport" in row:
                key = tuple(row["viewport"])
                FIELD_HEIGHTS[key] = max(FIELD_HEIGHTS.get(key, 0.0), row["searchBar"][1])
        gestures = split_gestures(rows)
        # The first pinch's first frame is measured from the last row
        # logged before it.
        lead_in = rows[:rows.index(gestures[0][0])] if gestures else []
        results = [
            analyze(g, gestures[i - 1] if i else None, i == len(gestures) - 1, lead_in if not i else None)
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
        counted = [r for r in rows if "counters" in r]
        if counted:
            opened = counter_delta(counted[0], counted[-1], "cardOpened")
            print(f"  cards opened over the whole log: {opened}")
            if opened:
                print(f"  ! {opened} card detail pages opened (no scenario taps a card)")
                failed = True
    if arguments.json:
        arguments.json.write_text(json.dumps(everything, indent=2) + "\n")
    print("FAIL" if failed else "PASS")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
