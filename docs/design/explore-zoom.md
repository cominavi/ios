# Explore gallery zoom

How the Explore gallery's pinch zoom and scrolling behave. The bar is the Photos grid: a pinch changes the column count (1 to 5), the grid scrolls up and down only, and the chrome around it does not zoom. The arithmetic lives in `ComiNavi/Features/Explore/ExploreGalleryZoomGeometry.swift`; the UIKit side in `ComiNavi/Views/Gallery/ExploreGalleryCollection.swift`. The probe (`-cominavi-debug-zoom-probe`), `Scripts/sim/zoom-probe-run.py` and `Scripts/sim/zoom-probe-analyze.py` check every frame on a simulator (see `docs/simulator-automation.md`).

## 1. Two fingers

- The content under the fingers stays under them in every frame, within 0.0003 pt: the grid scales uniformly about the fingers' centroid and moves with it.
- The screen shows one or two rest arrangements, crossfaded by item width. An arrangement that joins a pinch is placed once, from the one it joins:
  - **Across**, it spans the screen as that one does, scaled about the fingers: the point under the fingers is as far across both grids, as a share of their widths. The grid with more columns is the wider one at the same item width, so it reaches past the other on both sides and never leaves one blank. At rest both span the screen, so the settle only scales it to fit and does not slide it.
  - **Down**, the card under the fingers keeps its row: its artwork's top and height on screen. Near the top of the list that would start a grid with more columns lower on screen than the one it joins, under a blank band; there the two grids' tops are drawn together, and the grid reflows from the top of the list.
- The bars (navigation bar, search field, header, scroll edge effects and indicator) hold where they are while two fingers are down.

## 2. Release

- The settle starts from the last pinch picture and springs (log scale, anchor across, anchor down) to the rest pose of the arrangement it picks, on the presentation clock.
- The release frame builds and drops no cell, reloads and reconfigures nothing, and requests no artwork.
- After a pinch the bars start toward the rest offset one display frame after the release frame, so the release frame and the frame after it never move them.
- The bars spring, critically damped over a quarter of a second, only over the part of the way that shows: until the search field is collapsed and the header is off the screen (`ExploreGalleryBarsMotion.hiddenOffset`). They take the rest of the way, which changes nothing on screen, in one step. The search field therefore opens or closes over four or more display frames at 120 Hz (no more than a third of its height in one), never in one.
- Any frame that opens or closes the search field builds and retires no cell ahead.

## 3. One finger

- One finger scrolls up and down only. It is either one that lands while a settle or a glide still moves, or the one left when the other finger of a pinch lifts. It takes only the grid's height. The scale and the position across go on springing to rest under it from where they were, at the speed they had, as if no finger had landed. Moving the finger across changes nothing.
- Past either end of the scroll range it pulls against `UIScrollView`'s rubber band: the offset moves `(1 − 1/(x·0.55/d + 1))·d` for a pull of `x` past the end, where `d` is the viewport's height.
- The bars move as a scroll moves them: by as much as the scroll offset the finger sets, never more than the finger's own travel. A finger can take the grid far from where the bars are (a settle after a zoom in at the top of the list rests 1,000 pt or more below them). The gap between them stays until the finger lifts. Pulled toward the top, the bars stop at the top of their range, with the search field open, and pass it only as far as the grid's own rubber band does.
- When it lifts with the bars at the grid's offset, they glide with it. When a gap remains, they close it as after a pinch (section 2).
- When it lifts, the scale and the position across carry on without a jump. The height glides like a scroll view's deceleration. A glide whose projection runs past an end slows down until it reaches the end, runs past it by the speed it has left, and comes back to rest on it once. With Reduce Motion it stops at the end.
- At rest, a touch that moved more than 10 pt or had two fingers at any point never opens a card.

## 4. Budgets

- Begin frames and pinch frames: under 8.33 ms of main-thread CPU at normal host load.
- Release and release+1 frames: under the release CPU limit.
- A frame whose only cost over 8.33 ms is UIKit opening or closing the search field under one finger (one that scrolls the grid, or its glide) is counted, not failed. A scroll's own frames cost the same.
- After two fingers lift, a settle frame over 8.33 ms fails, with one exception: the first frame that takes the search field away from fully open or fully closed. UIKit spends 7 to 11 ms on that frame whatever the step, as in the same frame of a plain scroll (6.6 to 10.3 ms at a load average of 22 to 27, against 3.2 to 5.9 ms for each later frame). It is counted like the one-finger frames. The runner prints the count and the worst value next to the load average.

## Decisions

- **A pinch reflows the grid; it does not keep the card under the fingers in place.** Keeping that card fixed moved the incoming grid by up to two columns. It left most of the screen blank on one side, and the settle then slid the grid 160 to 190 pt sideways. Photos keeps the row and spans the screen, so the column count is the only thing that visibly changes.
- **Near the top of the list the grids share their top, not the row under the fingers.** Sharing the row would start a grid with more columns lower than the list's top, under a blank band that the settle then closes. Reflowing from the top is what Photos does at the top of its grid.
- **One finger takes only the vertical; the zoom keeps settling under it.** A finger that froze the settle left the grid at a fractional scale and off to one side for as long as it stayed down, and dragging moved it sideways. That was the "drag freely in every direction" the owner reported after a zoom.
- **One finger uses UIScrollView's rubber band and bounces at the ends.** Without it, a grab during a settle had a hard stop at the ends and a flick stopped dead there, unlike every other scroll in the app.
- **The bars start one frame after a pinch's release.** The release frame and the frame after it are the settle's most expensive frames (cells built and retired ahead). The first frame that moves the bars costs UIKit 5 to 16 ms, as a scroll leaving the top does. Delaying the bars by one frame keeps the two costs apart. A one-finger glide moves the bars from its first frame, as a scroll's deceleration does.
- **Under one finger the bars move only as far as the grid, and a gap between them waits for the lift.** The bars followed the finger's offset plus a gap that sprang to zero in a quarter of a second. A finger that took a settle 1,000 pt from the bars then sent the bars, the search field and the header 70 to 140 pt per frame while the finger moved 2 to 12, closed the search field in one frame, and cost UIKit 9 to 14 ms in that frame, once in the frame the finger landed. That was the one-frame jump the owner reported, now under a finger. A scroll's bars never move further than its finger, so these do not either.
- **The bars spring over the part of the way that shows, and step over the rest.** After a zoom at the top of the list the rest offset can be 2,000 pt below the bars. One quarter-second spring over the whole way moved them 86 to 120 pt in its first frame: the search field closed in that single frame (10 to 14 ms of UIKit's time, a dropped frame at 120 Hz) and the header left the screen in the next. Past the collapsed field and the header nothing on screen depends on the offset, so the spring covers only the 170 pt or so before that and the offset takes the rest in one step. A cap on the bars' speed instead would have kept the zoom settling for a second or more.
- **The first frame that opens or closes the search field after a pinch is counted, not failed.** UIKit spends 7 to 11 ms on the frame in which the field leaves fully open or fully closed, whatever the step, in a plain scroll as after a pinch. The frames after it cost 3 to 6 ms. Nothing in the gallery's own work can lower it (the zoom's share of that frame is under 1 ms), so the budget checks every other frame of the settle and the size of each step.
- **A frame that draws what is already on screen does nothing.** When a release and a one-finger grab arrive in the same display frame, the grab draws the picture the release drew. Skipping the identical frame avoids a second layout pass that put the frame over budget.
- **Selection is refused after travel or a second finger.** A drag or a flick across the grid at rest, or two fingers moving across together, opened the card under the finger. The scroll view scrolls only vertically, so it never took those touches. Taps keep the system's 10 pt slop.
