# ComiNavi App Store screenshots: design spec

`slides.py` (iPhone and iPhone Duo) and `slides_ipad.py` (iPad) are the source of truth for
every layout. `render.py` draws them. This file explains the system and the rules.

## Output

| Device | Canvas (px) | Units | Output |
| --- | --- | --- | --- |
| iPhone 6.9" | 1320 x 2868 | 1u = W/1000 | `final2/promax/NN.png` |
| iPad 13" | 2064 x 2752 | 1u = W/1000 | `final2/ipad/NN.png` |
| iPhone Duo inner | 2853 x 2007 (landscape) | 1u = W/1400 | `final2/duo/inner-NN.png` |
| iPhone Duo cover | 1398 x 2034 | 1u = W/1000 | `final2/duo/outer-NN.png` |

`./render.sh <promax|ipad|duo|duo-inner|duo-outer|all> [NN ...]`. Raw captures are read from
`raw2/<device>/` next to `design/`. `APPSTORE_SHOTS_OUT` changes the output folder.

## Rules that the renderer enforces

The render stops when one of these fails:

- The slide size is an App Store size of its display type.
- Every device screen and every zoom card is a uniform scale of its raw capture: the drawn
  aspect is the crop's aspect within 0.5 %. Each crop lies inside its raw capture. The raw size
  comes from the PNG header, never from configuration.
- A zoom card anchored to the same capture highlights a box with the crop's own aspect. A card
  anchored to another capture (for example a West hall floor plan linked to the West hall badge)
  must say `"link": True`.
- A link dot sits outside its highlight box: the dot circle never overlaps the box.
- A link line ends on the edge of its card (within a small tolerance).
- Every `file://` reference exists.
- Every PNG is RGB without alpha.

For each slide the renderer prints the drawn screen size, its aspect and the aspect of the
source capture.

## Data

Every capture in `raw2/` uses the fictional demo catalog (`-cominavi-scenario-fictional-catalog`).
Circle names, pen names, descriptions, X handles and cuts are invented. Genre labels are generic.
Friend names (Mika, Aoi, Ren, Hina, Sora, Yuki, Kai) belong to the scenario. No real circle
appears on any slide.

`Scripts/appstore/make-fictional-catalog.py` stores each cut at twice its design size
(360 x 512), so zoomed cards stay sharp. Map captures that show cuts on the tables use
`-cominavi-ui-testing-map-camera <lat>,<lon>,<zoom>,hall+180`: the turn makes the wall cuts
stand upright.

## System

- Colours: accent #A3D21B, accent ink #253200, ink #161815, muted #62685F, soft #F3F6EF.
  Map key colours as the app draws them: plan #34C759 on #95DDA9, favourite #FF9349 on #F9B78A.
- Font: Hiragino Sans W8 headline (one key word with a green underline), W6 sub line.
- Elements: CSS device frames (iPhone with Dynamic Island, iPad, Duo inner with a fold line,
  Duo cover), an eyebrow pill with the slide number, zoom cards (white die-cut border, green
  label pill, green connector with a ring stop and a green box on the source), stickers (circle,
  pill, map-key legend, block-letter sign) and soft background shapes and Lucide symbols.
- Stickers cover the event chip on map screens: it shows the 2024 date and 過去の開催.
- iPad screens are cropped below the status bar, which shows an English date.
- Duo inner: the app runs in landscape on the unfolded display, so the slides are landscape and
  show each 2853 x 2007 capture whole. Text is on the left, the device on the right, cards at
  the bottom left. Where the status rail sits on a plain background, a clean Wi-Fi and battery
  pair is painted over iOS 27's ring glyph (`status`). On map screens `"status": "glass"` draws a
frosted patch with the same pair over the ring glyph.
- Link lines and dots use the accent ink on green slides and the accent on light slides.
- Duo cover: each 1398 x 2034 capture whole.

## Story (all devices)

01 map hero (green, brand lockup, 無料) → 02 colour-coded floor map → 03 Shared Plans in real
time → 04 purchase statuses → 05 search by name and description → 06 where am I (green).
The Duo cover set has 01 map hero and 02 Shared Plans.

| Slide | Headline | Screen | Cards and stickers |
| --- | --- | --- | --- |
| 01 | 会場全体を、地図で見渡す | campus map | ホールの中まで: the West hall floor plan, linked to the 西 badge; 東京ビッグサイト対応; 無料 |
| 02 | 気になるサークルを色分けして整理 | the plan run on the あ wall at a high zoom (iPad and Duo: upright cuts on the tables; iPhone: plan status marks) | プラン and お気に入り keys with lines to the green band and an orange table; the tapped table あ03 with its circle sheet card; ジャンル分布 (iPhone, Duo); Circle.msと同期 |
| 03 | 仲間と買い物を、リアルタイムで共有 | Shared Plans board 夏コミ巡回 | the item sheet (欲しい人と買う人); the live activity row (変更がすぐ届く) without its clock time; リアルタイム共有 |
| 04 | 買えた？完売？ひと目でわかる | board scrolled to the statuses | 完売, 買えた数の食い違い, 一部だけ買えた: each status line zoomed at its own aspect |
| 05 | 名前も紹介文もまとめて検索 | search 猫 in the gallery layout (cat cuts); on iPhone in the list layout | サークル詳細 of 黒猫ラボ (西あ03b), linked to its gallery cell; 紹介文もヒット: the same circle's list row, whose description also matches 猫; 「猫」で9件 |
| 06 | 見えている文字で現在地を設定 | step 2, kana grid | 会場を選ぶ (step 1 hall list); あ sign linked to the あ cell; 3ステップ; 位置情報は端末内だけで処理 |

The circle on slide 05 is the same in the search result, the list row and the details card.

## Known limits

- On iPhone the closest map zoom stays under the cut threshold, so the tables show plan status
  marks, not cuts. iPad and Duo show the cuts.
- The 過去の開催 chip and the 2024 date are on every map and Explore header; stickers cover
  them on the map slides.
- On iPhone the gallery cell is 4:5 and the app frames each narrower cut with grey side bars,
  so the iPhone slide 05 uses the list layout.
