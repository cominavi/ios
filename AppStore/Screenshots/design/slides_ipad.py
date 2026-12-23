"""iPad Pro 13" slide layouts (2064 x 2752). Imported by slides.py as IPAD.

Lengths in u (1u = canvas width / 1000 = 2.064 px). Crops are [x, y, w, h] in raw px.

One large iPad per slide (about 70-86 % of the canvas width), cropped to the part that
matters and bleeding off the bottom edge. The status bar, the event chip (it shows the
2024 date and 過去の開催) and the hall pill are cropped off every map screen.
"""
import os

RAW = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "raw2")
PLAN_GREEN = ("#95DDA9", "#34C759")
FAV_ORANGE = ("#F9B78A", "#FF9349")


def IP(f):
    return os.path.join(RAW, "ipad", f)


IPAD = [
    # 01 Hero: the venue map, with a zoom card into the West hall floor plan.
    {
        "bg": "green",
        "brand": {"x": 70, "y": 70, "size": 56},
        "shapes": [
            {"type": "circle", "x": 1000, "y": 520, "r": 330, "color": "#FFFFFF", "opacity": 0.22},
            {"type": "circle", "x": 40, "y": 1250, "r": 260, "color": "#FFFFFF", "opacity": 0.18},
            {"type": "icon", "name": "map", "x": 40, "y": 1060, "size": 300, "opacity": 0.06, "rot": -10, "color": "#253200"},
        ],
        "text": {"x": 70, "y": 175, "w": 760, "size": 84, "title": "会場全体を、\n[地図]で見渡す",
                 "sub": "東京ビッグサイトのホールと配置を\nフロアマップで確認"},
        # Crop: no status bar, no event chip, no 会場全体 pill (x < 250).
        "devices": [{"src": IP("20-map-campus-halls.png"), "crop": [250, 352, 1814, 2400],
                     "x": 190, "y": 575, "w": 860, "rot": 3}],
        "callouts": [
            {"src": IP("02-hall-west-floor.png"), "crop": [120, 745, 805, 935], "x": 40, "y": 620, "w": 380,
             "rot": -3, "label": "ホールの中まで", "icon": "zoom",
             "anchor": {"device": 0, "rect": [790, 1290, 445, 420], "link": True}},
        ],
        "stickers": [
            {"kind": "circle", "text": "無料", "x": 815, "y": 190, "d": 160, "size": 48, "rot": 10, "color": "white"},
        ],
    },
    # 02 Floor map colours: the plan run on the あ wall with a map key, and the cards of table あ03.
    {
        "bg": "soft",
        "shapes": [
            {"type": "circle", "x": 980, "y": 420, "r": 300, "color": "#FFFFFF"},
            {"type": "icon", "name": "palette", "x": 790, "y": 40, "size": 190, "opacity": 0.045, "rot": -12},
        ],
        "text": {"x": 70, "y": 80, "w": 860, "size": 84, "eyebrow": "フロアマップ", "title": "気になるサークルを\n[色分け]して整理",
                 "sub": "プランとお気に入りが地図に色で並び、\nタップでサークルがわかる"},
        # Raw 33: the plan run on the あ wall at a high zoom, turned so the cuts stand upright;
        # the crop leaves out the status bar (English date).
        "devices": [{"src": IP("33-map-cuts-on-tables.png"), "crop": [0, 70, 2064, 2682],
                     "x": 60, "y": 532, "w": 800, "rot": -2}],
        "callouts": [
            {
                # Raw 34: the circle sheet of table あ03 (苺大福商店 あ03a, 黒猫ラボ あ03b).
                "src": IP("34-booth-sheet-a03.png"), "crop": [480, 1220, 1100, 970],
                "x": 590, "y": 640, "w": 380, "rot": 3, "label": "タップでサークルを表示", "icon": "pin", "label_side": "right",
                "anchor": {"device": 0, "rect": [955, 1395, 255, 242], "start": [1082, 1328], "link": True},
            },
        ],
        "connectors": [
            # Map key: the green band of the plan run, and the orange table of 夜更かし喫茶.
            {"device": 0, "raw": [893, 1340], "to": [330, 790]},
            {"device": 0, "raw": [630, 1336], "to": [190, 900]},
        ],
        "stickers": [
            {"kind": "legend", "text": [(*PLAN_GREEN, "プラン")], "x": 250, "y": 760, "size": 32, "rot": -2, "z": 75},
            {"kind": "legend", "text": [(*FAV_ORANGE, "お気に入り")], "x": 60, "y": 870, "size": 32, "rot": 2, "z": 75},
            # Covers the event chip (過去の開催).
            {"kind": "pill", "text": "Circle.msと同期", "icon": "refresh", "x": 150, "y": 588, "size": 24, "rot": -2, "color": "green"},
        ],
    },
    # 03 Shared Plans: the board, the item sheet card and the live activity row.
    {
        "bg": "soft",
        "shapes": [
            {"type": "circle", "x": 120, "y": 900, "r": 380, "color": "#FFFFFF"},
            {"type": "icon", "name": "users", "x": 700, "y": 40, "size": 260, "opacity": 0.05, "rot": 8},
        ],
        "text": {"x": 70, "y": 80, "w": 860, "size": 84, "eyebrow": "共有プラン", "title": "仲間と買い物を、\n[リアルタイム]で共有",
                 "sub": "誰が何を買うか、\nひとつのプランで確かめられる"},
        # Crop below the filter chips: the English plan name is not shown.
        "devices": [{"src": IP("13-plans-board.png"), "crop": [0, 375, 2064, 2377], "x": -35, "y": 545, "w": 700, "rot": -3, "z": 10,
                     "fade": [0.6, 0.84]}],
        "callouts": [
            {"src": IP("14-plan-item-sheet.png"), "crop": [453, 1018, 1159, 1110], "x": 582, "y": 650, "w": 385, "rot": 3,
             "label": "欲しい人と買う人", "icon": "users", "label_side": "right", "z": 60},
            {"src": IP("13-plans-board.png"), "crop": [368, 700, 450, 104], "x": 70, "y": 1170, "w": 520, "rot": -1,
             "label": "変更がすぐ届く", "icon": "radio", "z": 60},
        ],
        "stickers": [{"kind": "pill", "text": "リアルタイム共有", "icon": "users", "x": 650, "y": 445, "size": 30, "rot": -4, "color": "ink"}],
    },
    # 04 Plan statuses: one large board, two status lines zoomed.
    {
        "bg": "white",
        "shapes": [
            {"type": "rect", "x": 600, "y": 500, "w": 480, "h": 600, "r": 70, "color": "#F3F6EF"},
            {"type": "icon", "name": "bag", "x": 800, "y": 70, "size": 170, "opacity": 0.04, "rot": 8},
        ],
        "text": {"x": 70, "y": 80, "w": 860, "size": 84, "eyebrow": "買い物の状況", "title": "買えた？完売？\n[ひと目]でわかる",
                 "sub": "メンバーの買い物の状況を\nみんなで同じ画面で確認"},
        # Crop starts at the top of the 植物園ノート card: no half rows under the header.
        "devices": [{"src": IP("22-plans-board-statuses.png"), "crop": [0, 830, 2064, 1922],
                     "x": 30, "y": 545, "w": 720, "rot": 0, "fade": [0.62, 0.92]}],
        # Three status lines at 2x, stacked on the right; lines start at the right end of
        # full-width highlight boxes so they run down the empty right margin of the screen.
        "callouts": [
            {"src": IP("22-plans-board-statuses.png"), "crop": [447, 1082, 275, 50], "x": 690, "y": 660, "w": 280,
             "rot": 2, "label": "完売", "icon": "check", "label_side": "right",
             "anchor": {"device": 0, "rect": [447, 1082, 275, 50]}},
            {"src": IP("22-plans-board-statuses.png"), "crop": [447, 1466, 322, 52], "x": 655, "y": 890, "w": 330,
             "rot": -1.5, "label": "食い違い", "icon": "users", "label_side": "right",
             "anchor": {"device": 0, "rect": [447, 1466, 322, 52]}},
            {"src": IP("22-plans-board-statuses.png"), "crop": [447, 1823, 366, 52], "x": 630, "y": 1120, "w": 355,
             "rot": 1.5, "label": "一部だけ買えた", "icon": "bag", "label_side": "right",
             "anchor": {"device": 0, "rect": [447, 1823, 366, 52]}},
        ],
        "stickers": [],
    },
    # 05 Search 猫 (fictional catalog): the gallery of cat cuts, the same circle's list row and details.
    {
        "bg": "soft",
        "shapes": [
            {"type": "circle", "x": 980, "y": 1250, "r": 330, "color": "#FFFFFF"},
            {"type": "icon", "name": "search", "x": 760, "y": 60, "size": 220, "opacity": 0.05},
        ],
        "text": {"x": 70, "y": 80, "w": 860, "size": 84, "eyebrow": "サークルを探す", "title": "名前も紹介文も\nまとめて[検索]",
                 "sub": "サークル名・作家名・紹介文から探して\n地図で場所まで確認"},
        # Raw 29: gallery results for 猫; 黒猫ラボ (西あ03b) is first. No status bar (English date).
        "devices": [{"src": IP("29-explore-search-gallery.png"), "crop": [0, 60, 2064, 2692],
                     "x": 40, "y": 545, "w": 760, "rot": -2}],
        "callouts": [
            # Details of the same circle, under its gallery cell (the line runs down the first column only).
            {"src": IP("25-circle-details-cat.png"), "crop": [310, 320, 1450, 990], "x": 120, "y": 1068, "w": 370,
             "rot": -2, "label": "サークル詳細", "icon": "pin",
             "anchor": {"device": 0, "rect": [36, 256, 488, 816], "link": True}},
            {"src": IP("24-explore-search-cat.png"), "crop": [36, 266, 960, 232], "x": 470, "y": 640, "w": 490,
             "rot": 2, "label": "紹介文もヒット", "icon": "search", "label_side": "right"},
        ],
        "stickers": [
            {"kind": "pill", "text": "「猫」で9件", "icon": "search", "x": 640, "y": 1150, "size": 32, "rot": -3, "color": "green"},
        ],
    },
    # 06 Where am I: step 1 behind, the kana grid as a zoom card, あ sign.
    {
        "bg": "green",
        "shapes": [
            {"type": "circle", "x": 980, "y": 200, "r": 300, "color": "#FFFFFF", "opacity": 0.2},
            {"type": "circle", "x": 60, "y": 1250, "r": 250, "color": "#FFFFFF", "opacity": 0.18},
        ],
        "text": {"x": 70, "y": 80, "w": 860, "size": 84, "eyebrow": "現在地", "title": "見えている文字で\n[現在地]を設定",
                 "sub": "位置情報を許可しなくても\n会場を手動で選べます"},
        "devices": [{"src": IP("11-where-am-i-venue.png"), "crop": [0, 440, 2064, 2312],
                     "x": 30, "y": 560, "w": 640, "rot": -4, "z": 10}],
        # The kana grid is cropped before its scrolled-off column (は ひ へ), so only whole columns show.
        "callouts": [
            {"src": IP("12-where-am-i-block-letter.png"), "crop": [453, 870, 1045, 1170], "x": 380, "y": 630, "w": 530,
             "rot": 3, "label": "見えている文字は？", "icon": "search", "label_side": "right", "z": 50},
        ],
        "connectors": [{"from": [404, 891], "to": [205, 1035]}],
        "stickers": [
            {"kind": "circle", "text": "3\nステップ", "x": 830, "y": 330, "d": 140, "size": 30, "rot": 8, "color": "ink"},
            {"kind": "sign", "text": "あ", "caption": "会場の大きな文字", "x": 45, "y": 1015, "d": 180, "rot": -6},
            {"kind": "pill", "text": "位置情報は端末内だけで処理", "icon": "lock", "x": 420, "y": 1255, "size": 28, "rot": -2, "color": "white"},
        ],
    },
]
