# ComiNavi App Store screenshots: design spec

Generated from `slides.py`, which is the source of truth for every layout.

## System

- Canvas sizes: promax 1320x2868, ipad 2064x2752, duo-inner 2007x2853, duo-outer 1398x2034. Units in slides.py: 1u = canvas width / 1000; crops are raw pixels [x, y, w, h].
- Colours: accent #A3D21B, accent ink #253200, ink #161815, muted #62685F, soft #F3F6EF. Font: Hiragino Sans W8 headline, W6 sub line.
- Story order (all devices): 01 map hero (green bg, brand lockup, 非公式/無料 stickers) → 02 floor map colours → 03 Shared Plans realtime → 04 purchase statuses → 05 search + circle details → 06 where-am-i (green bg). Duo outer: 01 map hero, 02 Shared Plans.
- Elements: CSS device frame (iPhone frame with Dynamic Island; iPad frame with status bar cropped off because the iPad status bar shows an English date; Duo inner landscape frame with a fold line), eyebrow pill with slide number, headline with one green-underlined key word, zoom callout cards (white die-cut border, green label pill, green connector line with a ring stop + green highlight box on the source area), sticker badges (circle, pill, block-letter sign), soft white circles and a low-opacity Lucide symbol in the background.
- Copy sources: fastlane/metadata/ja/description.txt (search by name/author/genre, floor map, colour-coded saved circles, Circle.ms sync, manual venue selection, location processed on device, unofficial), cominavi.net homepage (Shared Plans realtime sharing, search across 紹介文), and what each screenshot shows. 無料 is true (no purchases).
- Files: render.py (renderer), slides.py (layouts), style.css (shared styles), render.sh (wrapper), html/<device>/NN.html (generated pages).

## Slides

### promax (1320x2868)

**01** bg green, eyebrow (brand)
- Headline: 会場全体を、 / 地図で見渡す
- Sub: 東京ビッグサイトのホールと配置を / フロアマップで確認
- Device: promax/01-map-campus.png at x315 y690 w640 rot3
- Zoom callout 'ホールの中まで': promax/03-hall-floor-plan-circles.png crop [112, 700, 820, 700], connected to device 0 rect [530, 1790, 230, 200]
- Sticker (pill): 非公式アプリ
- Sticker (circle): 無料

**02** bg soft, eyebrow フロアマップ
- Headline: 気になるサークルを / 色分けして整理
- Sub: 保存したサークルとプランが / フロアマップに色で並ぶ
- Device: promax/11-map-destination-closeup.png at x50 y740 w600 rot-3; status-bar backing from promax/19-plan-strip-z120.png crop [0, 0, 1320, 190]
- Zoom callout 'プランとお気に入り': promax/19-plan-strip-z120.png crop [80, 1648, 712, 316], connected to device 0 rect [630, 1372, 350, 116]
- Zoom callout 'ジャンル分布': promax/08-map-genre-distribution.png crop [200, 1462, 1068, 528]
- Sticker (pill): Circle.msと同期

**03** bg soft, eyebrow 共有プラン
- Headline: 仲間と買い物を、 / リアルタイムで共有
- Sub: 誰が何を買うか、 / ひとつのプランで確かめられる
- Device: promax/05-plans-board-today.png at x40 y760 w560 rot-5
- Device: promax/06-plan-item-sheet.png at x420 y880 w540 rot4
- Zoom callout '変更がすぐ届く': promax/05-plans-board-today.png crop [64, 856, 1192, 146]
- Sticker (pill): リアルタイム共有

**04** bg white, eyebrow 買い物の状況
- Headline: 買えた？完売？ / ひと目でわかる
- Sub: メンバーの買い物の状況を / みんなで同じ画面に
- Device: promax/18-plans-board-statuses-top.png at x40 y740 w600 rot0
- Zoom callout '買えた数の食い違い': promax/18-plans-board-statuses-top.png crop [196, 940, 1040, 124], connected to device 0 rect [60, 952, 1200, 100]
- Zoom callout '完売・一部だけ買えた': promax/18-plans-board-statuses-top.png crop [196, 1474, 600, 120], connected to device 0 rect [60, 1497, 1200, 80]

**05** bg soft, eyebrow サークルを探す
- Headline: 名前も紹介文も / まとめて検索
- Sub: サークル名・作家名・紹介文から探して / 地図で場所まで確認
- Device: promax/20-explore-search-ichiji.png at x370 y760 w610 rot3; blurred raw rects [[300, 500, 700, 50], [290, 768, 940, 70], [0, 850, 1320, 2018]]
- Zoom callout '紹介文もヒット': promax/20-explore-search-ichiji.png crop [300, 708, 900, 56], connected to device 0 rect [296, 708, 910, 56]
- Zoom callout 'サークル詳細': promax/09-circle-details.png crop [57, 1173, 1208, 645]

**06** bg green, eyebrow 現在地
- Headline: 見えている文字で / 現在地を設定
- Sub: 位置情報を許可しなくても / 会場を手動で選べます
- Device: promax/13-where-am-i-block-letter.png at x360 y780 w600 rot4
- Zoom callout '会場を選ぶ': promax/12-where-am-i-hall.png crop [55, 1000, 1100, 1010]
- Sticker (circle): 3ステップ
- Sticker (sign): あ / 会場の大きな文字
- Sticker (pill): 位置情報は端末内だけで処理

Promax notes (round 2):
- 01 and 02: a sticker covers the event chip, so the 過去の開催 badge does not show.
- 02: raw 19 (map zoom 120) gives the plan strip zoom at native size. Raw 11 gets a plain status-bar backing from raw 19.
- 04: raw 18 starts on a row header. Two callouts zoom only the status lines (about 1.8x and 2x).
- 05: the query is 一次創作. Blur hides the first hit's pen name and all other results (real C104 data, trademarks). The callout shows only the matched description line.
- 06: step 1 is a small card of the hall list behind the keypad phone. The 3ステップ sticker sits on the background.

### ipad (2064x2752)

Layouts live in `slides_ipad.py` (imported by slides.py). One large iPad per slide (72-86 % of
the canvas width), cropped to the part that matters, bleeding off the bottom or faded out. Every
map crop leaves out the status bar, the event chip (2024 date, 過去の開催) and the hall pill.

**01** bg green, brand lockup
- Headline: 会場全体を、 / 地図で見渡す; sub: 東京ビッグサイトのホールと配置を / フロアマップで確認
- Device: ipad/20-map-campus-halls.png crop [250, 352, 1814, 2400] at x190 y575 w860 rot3 (bleeds)
- Zoom callout 'ホールの中まで': ipad/02-hall-west-floor.png crop [120, 745, 805, 935] (W1 hall at about 1x), connected to device rect [790, 1290, 445, 420] (the West halls)
- Stickers (circle): 非公式 (no コミケ), 無料

**02** bg soft, eyebrow フロアマップ
- Headline: 気になるサークルを / 色分けして整理; sub: 保存したサークルとプランが / フロアマップに色で並ぶ
- Device: ipad/03-genre-distribution.png crop [0, 560, 2064, 2192] at x90 y532 w880 rot-2 (genre colours and the ジャンル分布 legend are on the device; no duplicate legend card)
- Zoom callout 'お気に入りの色': ipad/04-circle-details-sheet.png crop [495, 1740, 1074, 320] (favourite colour picker). The plan-mark strip is not used: its marks overlap half-hidden space numbers at every zoom.
- Sticker (pill, ink): Circle.msと同期

**03** bg soft, eyebrow 共有プラン
- Headline: 仲間と買い物を、 / リアルタイムで共有; sub: 誰が何を買うか、 / ひとつのプランで確かめられる
- Device: ipad/13-plans-board.png crop [0, 375, 2064, 2377] (below the chips, so no English plan name) at x-35 y545 w700 rot-3, fade [0.6, 0.84]
- Zoom callout '欲しい人と買う人': ipad/14-plan-item-sheet.png crop [453, 1018, 1159, 1110] (the item sheet only)
- Zoom callout '変更がすぐ届く': ipad/13-plans-board.png crop [360, 712, 1340, 92]
- Sticker (pill, ink): リアルタイム共有

**04** bg white, eyebrow 買い物の状況
- Headline: 買えた？完売？ / ひと目でわかる (same as promax and Duo); sub: メンバーの買い物の状況を / みんなで同じ画面で確認
- Device: ipad/22-plans-board-statuses.png crop [0, 830, 2064, 1922] (starts at the top of the 農耕地 card) at x30 y545 w720, fade [0.62, 0.92]
- Zoom callouts at 2x of the status line only, stacked on the right; highlight boxes span the full row width [356..1710] and the lines start at their right ends:
  - '完売': crop [430, 1076, 300, 60] (全部完売・Hina), rect [356, 1074, 1354, 64]
  - '食い違い': crop [430, 1462, 345, 60] (買えた数が食い違い), rect [356, 1459, 1354, 66]
  - '一部だけ買えた': crop [430, 1820, 390, 60] (完売・2つ中1つ買えた), rect [356, 1818, 1354, 64]

**05** bg soft, eyebrow サークルを探す
- Headline: 名前も紹介文も / まとめて検索; sub: サークル名・作家名・紹介文から探して / 地図で場所まで確認
- Device: ipad/24-explore-search-plants.png (query 植物, day 2: 6 hits, no trademarks in any row) crop [0, 60, 2064, 2692] at x40 y545 w780 rot-2
- Zoom callout '紹介文もヒット': same raw crop [826, 1645, 818, 50], one description phrase only (no circle name or pen name), connected to the same rect, line starts at its right end
- Zoom callout 'サークル詳細': ipad/25-circle-details-plants.png crop [300, 995, 1460, 330] (location card only; no cut)

**06** bg green, eyebrow 現在地
- Headline: 見えている文字で / 現在地を設定; sub: 位置情報を許可しなくても / 会場を手動で選べます
- Device (behind): ipad/11-where-am-i-venue.png crop [0, 440, 2064, 2312] at x30 y560 w640 rot-4 (hall list)
- Zoom callout '見えている文字は？': ipad/12-where-am-i-block-letter.png crop [453, 870, 1045, 1170]; the crop ends before the scrolled-off は/ひ/へ column, so only whole columns show
- Free connector from the あ cell of the card [404, 891] (u) to the sign sticker
- Stickers: 3ステップ (circle, on the background), あ sign with 会場の大きな文字, 位置情報は端末内だけで処理 (pill)

iPad raws added on 2026-12-23: 24-explore-search-plants.png (scenario team explore, list layout, day 2 via the day chip, query 植物 pasted with simctl pbcopy + Cmd-V because AXe cannot type kana) and 25-circle-details-plants.png (tap the first row, ひのきぐらし).

### duo-inner (2007x2853)

**01** bg green, eyebrow (brand)
- Headline: 会場全体を、 / 地図で見渡す
- Sub: 東京ビッグサイトのホールと配置を / フロアマップで確認
- Device: duo/01-map-campus.png at x20 y610 w960 rot-2 crop [0, 345, 2420, 1435]
- Zoom callout 'ホールの中まで': duo/09-map-west-hall-located.png crop [666, 333, 1284, 1236], connected to device 0 rect [1255, 1495, 190, 210]
- Sticker (circle): 非公式
- Sticker (circle): 無料

**02** bg soft, eyebrow フロアマップ
- Headline: 気になるサークルを / 色分けして整理
- Sub: 保存したサークルとプランが / フロアマップに色で並ぶ
- Device: duo/02-map-hall-plan-marks.png at x20 y590 w960 rot0 crop [40, 420, 2140, 1587]
- Zoom callout 'プランとお気に入り': duo/25-map-plan-marks-zoom.png crop [1215, 695, 910, 305], connected to device 0 rect [1305, 540, 400, 135]
- Zoom callout 'ジャンル分布': duo/18-map-genre-distribution.png crop [1474, 756, 1077, 523]
- Sticker (pill): Circle.msと同期

**03** bg soft, eyebrow 共有プラン
- Headline: 仲間と買い物を、 / リアルタイムで共有
- Sub: 誰が何を買うか、 / ひとつのプランで確かめられる
- Device: duo/10-plans-board.png at x20 y590 w680 rot-4, status rail painted clean (bg #F2F2F7)
- Device: duo/12-plan-item-sheet.png at x300 y770 w680 rot4, status rail painted clean (bg #C2C2C6)
- Zoom callout '変更がすぐ届く': duo/10-plans-board.png crop [281, 888, 1745, 146]
- Sticker (pill): リアルタイム共有

**04** bg white, eyebrow 買い物の状況
- Headline: 買えた？完売？ / ひと目でわかる
- Sub: メンバーの買い物の状況を / みんなで同じ画面に
- Device: duo/17-plans-board-statuses-more.png at x40 y735 w920 rot0 crop [250, 400, 2100, 1130]
- Zoom callout '完売': duo/17-plans-board-statuses-more.png crop [410, 798, 440, 100], connected to device 0 rect [300, 805, 2000, 90]
- Zoom callout '買えた数の食い違い': duo/17-plans-board-statuses-more.png crop [410, 1378, 520, 105], connected to device 0 rect [300, 1383, 2000, 95]

**05** bg soft, eyebrow サークルを探す
- Headline: 名前も紹介文も / まとめて検索
- Sub: サークル名・作家名・紹介文から探して / 地図で場所まで確認
- Device: duo/26-explore-search-original.png at x20 y590 w960 rot0, status rail painted clean (bg #FFFFFF)
- Zoom callout '紹介文もヒット': duo/26-explore-search-original.png crop [300, 1324, 935, 62], connected to device 0 rect [312, 1328, 900, 56]
- Zoom callout 'サークル詳細': duo/15-circle-details.png crop [221, 1365, 1250, 400]

**06** bg green, eyebrow 現在地
- Headline: 見えている文字で / 現在地を設定
- Sub: 位置情報を許可しなくても / 会場を手動で選べます
- Device: duo/05-where-am-i-venue.png at x30 y590 w540 rot-4 crop [450, 270, 1957, 1590]
- Device: duo/06-where-am-i-block-letter.png at x370 y760 w600 rot3 crop [450, 0, 1957, 1760]
- Connector: device 1 rect [511, 868, 257, 262] to the sticker (sticker drawn above the line)
- Sticker (circle): 3ステップ
- Sticker (sign): あ
- Sticker (pill): 位置情報は端末内だけで処理

### duo-outer (1398x2034)

**01** bg green, eyebrow (brand)
- Headline: 会場全体を、 / 地図で見渡す
- Sub: 東京ビッグサイトのホールと配置を / フロアマップで確認
- Device: duo/21-cover-map-campus.png at x320 y640 w640 rot3 crop [0, 470, 1398, 1564]
- Zoom callout 'ホールの中まで': duo/09-map-west-hall-located.png crop [666, 333, 1284, 1236], connected to device 0 rect [575, 1420, 165, 185]
- Sticker (circle): 非公式
- Sticker (circle): 無料

**02** bg soft, eyebrow 共有プラン
- Headline: 仲間と買い物を、 / リアルタイムで共有
- Sub: 誰が何を買うか、 / ひとつのプランで確かめられる
- Device: duo/20-cover-plans-board.png at x120 y600 w600 rot-3, status rail painted clean (bg #F2F2F7)
- Zoom callout '変更がすぐ届く': duo/20-cover-plans-board.png crop [51, 890, 770, 140], connected to device 0 rect [51, 890, 770, 140]
- Sticker (pill): リアルタイム共有
## Known limits

- The C104 demo shows 過去の開催 on the date chip and English seed plan names (Summer Run, Day 1 West) and romaji friend names.
- iPad raw 20 is a campus shot at camera zoom 1.15: the hall badges hide at this iPad zoom, so the vector hall names show. A seeded red 1 badge on the Profile tab was painted over in raw 20 only.
- Duo inner screens are landscape, so the device sits landscape on the portrait canvas.
- Duo output: final/duo/NN.png (inner) and final/duo/outer-NN.png (cover); copies in final/duo-inner and final/duo-outer. Duo raw 17 (statuses) and 18 (genre legend) were added on 2026-12-23.
- Duo shared-plan activity rows show a real clock time (13:36/13:38); the callout crops leave the time out.
- Duo status rail: iOS 27 draws a battery ring + Wi-Fi + dots that reads as 'searching'; simctl overrides do not change it. Device specs with "status" get a clean Wi-Fi + battery pair painted over it (FRAMES status_patch); Duo map shots crop the rail and the 過去の開催 chip away.
- Duo 05 uses the generic query オリジナル (raw 26). Results are still real C104 catalog text; row 1 names 邪神ちゃんドロップキック in small type. The callout enlarges one matched description line only, without the pen name.
- Duo 02 zoom (raw 25) is at native size, but table numbers still peek behind the ○ × marks, as the app draws them.
