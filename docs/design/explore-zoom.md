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
- Any frame that opens or closes the search field builds and retires no cell ahead.

## 3. One finger

- One finger scrolls up and down only. It is either one that lands while a settle or a glide still moves, or the one left when the other finger of a pinch lifts. It takes only the grid's height. The scale and the position across go on springing to rest under it from where they were, at the speed they had, as if no finger had landed. Moving the finger across changes nothing.
- Past either end of the scroll range it pulls against `UIScrollView`'s rubber band: the offset moves `(1 − 1/(x·0.55/d + 1))·d` for a pull of `x` past the end, where `d` is the viewport's height.
- The bars follow the scroll offset the finger sets, plus a gap that springs to zero from where the bars were when the finger took over.
- When it lifts, the scale and the position across carry on without a jump. The height glides like a scroll view's deceleration. A glide whose projection runs past an end slows down until it reaches the end, runs past it by the speed it has left, and comes back to rest on it once. With Reduce Motion it stops at the end.
- At rest, a touch that moved more than 10 pt or had two fingers at any point never opens a card.

## 4. Budgets

- Begin frames and pinch frames: under 8.33 ms of main-thread CPU at normal host load.
- Release and release+1 frames: under the release CPU limit.
- A frame whose only cost over 8.33 ms is UIKit opening or closing the search field under a one-finger glide is counted, not failed. The runner prints the count and the worst value next to the load average. A scroll's own frames cost the same.

## Decisions

- **A pinch reflows the grid; it does not keep the card under the fingers in place.** Keeping that card fixed moved the incoming grid by up to two columns. It left most of the screen blank on one side, and the settle then slid the grid 160 to 190 pt sideways. Photos keeps the row and spans the screen, so the column count is the only thing that visibly changes.
- **Near the top of the list the grids share their top, not the row under the fingers.** Sharing the row would start a grid with more columns lower than the list's top, under a blank band that the settle then closes. Reflowing from the top is what Photos does at the top of its grid.
- **One finger takes only the vertical; the zoom keeps settling under it.** A finger that froze the settle left the grid at a fractional scale and off to one side for as long as it stayed down, and dragging moved it sideways. That was the "drag freely in every direction" the owner reported after a zoom.
- **One finger uses UIScrollView's rubber band and bounces at the ends.** Without it, a grab during a settle had a hard stop at the ends and a flick stopped dead there, unlike every other scroll in the app.
- **The bars start one frame after a pinch's release.** The release frame and the frame after it are the settle's most expensive frames (cells built and retired ahead). The first frame that moves the bars costs UIKit 5 to 16 ms, as a scroll leaving the top does. Delaying the bars by one frame keeps the two costs apart. A one-finger glide moves the bars from its first frame, as a scroll's deceleration does.
- **A frame that draws what is already on screen does nothing.** When a release and a one-finger grab arrive in the same display frame, the grab draws the picture the release drew. Skipping the identical frame avoids a second layout pass that put the frame over budget.
- **Selection is refused after travel or a second finger.** A drag or a flick across the grid at rest, or two fingers moving across together, opened the card under the finger. The scroll view scrolls only vertically, so it never took those touches. Taps keep the system's 10 pt slop.
