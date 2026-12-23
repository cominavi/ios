"""Slide layouts for every device. Lengths in u (1u = canvas width / 1000).

Crop rectangles ("crop", "rect") are [x, y, w, h] in raw screenshot pixels.
"""
import os

RAW = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "raw")


def P(*parts):
    return os.path.join(RAW, *parts)


FRAMES = {
    # bezel: frame thickness / outer width. radius: screen corner / screen width.
    "iphone": {"kind": "phone", "raw": (1320, 2868), "bezel": 0.026, "radius": 0.135, "island": (0.286, 0.084, 0.025)},
    "ipad": {"kind": "tablet", "raw": (2064, 2752), "bezel": 0.022, "radius": 0.045},
    "duo_inner": {"kind": "fold", "raw": (2853, 2007), "bezel": 0.016, "radius": 0.04, "hinge": True,
                  "status_patch": {"rect": [2598, 148, 214, 172], "c": [2706, 222], "h": 34}},
    "duo_cover": {"kind": "phone", "raw": (1398, 2034), "bezel": 0.026, "radius": 0.11,
                  "status_patch": {"rect": [1163, 316, 194, 164], "c": [1256, 382], "h": 34}},
}

# ---------------------------------------------------------------- iPhone 6.9"
PM = lambda f: P("promax", f)  # noqa: E731

PROMAX = [
    # 01 Hero: the venue map.
    {
        "bg": "green",
        "brand": {"x": 70, "y": 96, "size": 70},
        "shapes": [
            {"type": "circle", "x": 1000, "y": 1450, "r": 520, "color": "#FFFFFF", "opacity": 0.22},
            {"type": "circle", "x": 60, "y": 2050, "r": 300, "color": "#FFFFFF", "opacity": 0.18},
        ],
        "text": {
            "x": 70, "y": 250, "w": 880, "size": 112,
            "title": "会場全体を、\n[地図]で見渡す",
            "sub": "東京ビッグサイトのホールと配置を\nフロアマップで確認",
        },
        "devices": [{"src": PM("01-map-campus.png"), "x": 315, "y": 690, "w": 640, "rot": 3}],
        "callouts": [
            {
                # Rows あ to the second お/か only: the card ends above the phone's hint pill.
                "src": PM("03-hall-floor-plan-circles.png"), "crop": [112, 700, 820, 700],
                "x": 46, "y": 1300, "w": 430, "rot": -3, "label": "ホールの中まで", "icon": "zoom",
                "anchor": {"device": 0, "rect": [530, 1790, 230, 200]},
            }
        ],
        "stickers": [
            # The pill covers the event chip (its 過去の開催 badge dates the demo catalog).
            {"kind": "pill", "text": "非公式アプリ", "icon": "map", "x": 394, "y": 782, "size": 40, "rot": 3, "color": "ink"},
            {"kind": "circle", "text": "無料", "x": 790, "y": 520, "d": 180, "size": 56, "rot": 10, "color": "white"},
        ],
    },
    # 02 Floor map with saved circles.
    {
        "bg": "soft",
        "shapes": [
            {"type": "circle", "x": 980, "y": 760, "r": 380, "color": "#FFFFFF"},
            {"type": "icon", "name": "palette", "x": 560, "y": 1650, "size": 520, "opacity": 0.05, "rot": -12},
        ],
        "text": {
            "x": 70, "y": 140, "w": 880, "size": 100, "eyebrow": "フロアマップ",
            "title": "気になるサークルを\n[色分け]して整理",
            "sub": "保存したサークルとプランが\nフロアマップに色で並ぶ",
        },
        "devices": [{
            "src": PM("11-map-destination-closeup.png"), "x": 50, "y": 740, "w": 600, "rot": -3,
            # Raw 11 has table tiles under the status bar: back it with the plain map ground of raw 19.
            "overlays": [{"src": PM("19-plan-strip-z120.png"), "crop": [0, 0, 1320, 190], "fade": 50}],
        }],
        "callouts": [
            {
                # Raw 19 is the same wall run at map zoom 120: each mark sits in its own cell at native size.
                "src": PM("19-plan-strip-z120.png"), "crop": [80, 1648, 712, 316],
                "x": 370, "y": 1500, "w": 590, "rot": 2, "label": "プランとお気に入り", "icon": "star",
                "anchor": {"device": 0, "rect": [630, 1372, 350, 116]},
            },
            {
                "src": PM("08-map-genre-distribution.png"), "crop": [200, 1462, 1068, 528],
                "x": 520, "y": 1900, "w": 420, "rot": -2, "label": "ジャンル分布", "icon": "palette",
            },
        ],
        "stickers": [
            # Covers the event chip (過去の開催).
            {"kind": "pill", "text": "Circle.msと同期", "icon": "refresh", "x": 62, "y": 818, "size": 36, "rot": -3, "color": "ink"},
        ],
    },
    # 03 Shared Plans.
    {
        "bg": "soft",
        "shapes": [
            {"type": "circle", "x": 160, "y": 1150, "r": 430, "color": "#FFFFFF"},
            {"type": "icon", "name": "users", "x": 600, "y": 120, "size": 440, "opacity": 0.05, "rot": 8},
        ],
        "text": {
            "x": 70, "y": 140, "w": 880, "size": 100, "eyebrow": "共有プラン",
            "title": "仲間と買い物を、\n[リアルタイム]で共有",
            "sub": "誰が何を買うか、\nひとつのプランで確かめられる",
        },
        "devices": [
            {"src": PM("05-plans-board-today.png"), "x": 40, "y": 760, "w": 560, "rot": -5, "z": 10},
            {"src": PM("06-plan-item-sheet.png"), "x": 420, "y": 880, "w": 540, "rot": 4, "z": 20},
        ],
        "callouts": [
            {
                # Starts below the row separator; the card covers both phones' lower edges.
                "src": PM("05-plans-board-today.png"), "crop": [64, 856, 1192, 146],
                "x": 55, "y": 1870, "w": 890, "rot": -1, "label": "変更がすぐ届く", "icon": "radio", "z": 60,
            },
        ],
        "stickers": [
            {"kind": "pill", "text": "リアルタイム共有", "icon": "users", "x": 560, "y": 690, "size": 38, "rot": -4, "color": "green"},
        ],
    },
    # 04 Plan statuses.
    {
        "bg": "white",
        "shapes": [
            {"type": "rect", "x": 560, "y": 760, "w": 520, "h": 1300, "r": 80, "color": "#F3F6EF"},
        ],
        "text": {
            "x": 70, "y": 140, "w": 880, "size": 104, "eyebrow": "買い物の状況",
            "title": "買えた？完売？\n[ひと目]でわかる",
            "sub": "メンバーの買い物の状況を\nみんなで同じ画面に",
        },
        # Raw 18 starts on a row header under the chips.
        "devices": [{"src": PM("18-plans-board-statuses-top.png"), "x": 40, "y": 740, "w": 600, "rot": 0}],
        "callouts": [
            {
                "src": PM("18-plans-board-statuses-top.png"), "crop": [196, 940, 1040, 124],
                "x": 330, "y": 1300, "w": 640, "rot": 1.5, "label": "買えた数の食い違い", "icon": "users",
                "anchor": {"device": 0, "rect": [60, 952, 1200, 100]},
            },
            {
                "src": PM("18-plans-board-statuses-top.png"), "crop": [196, 1474, 600, 120],
                "x": 60, "y": 1758, "w": 590, "rot": -1.5, "label": "完売・一部だけ買えた", "icon": "bag",
                "anchor": {"device": 0, "rect": [60, 1497, 1200, 80]},
            },
        ],
        "stickers": [],
    },
    # 05 Search and circle details.
    {
        "bg": "soft",
        "shapes": [
            {"type": "circle", "x": 960, "y": 1900, "r": 420, "color": "#FFFFFF"},
            {"type": "icon", "name": "search", "x": 620, "y": 140, "size": 400, "opacity": 0.05},
        ],
        "text": {
            "x": 70, "y": 140, "w": 880, "size": 100, "eyebrow": "サークルを探す",
            "title": "名前も紹介文も\nまとめて[検索]",
            "sub": "サークル名・作家名・紹介文から探して\n地図で場所まで確認",
        },
        # Query 一次創作 (no trademark). The first hit's pen name and every other result are blurred:
        # the demo catalog is real C104 data.
        "devices": [{
            "src": PM("20-explore-search-ichiji.png"), "x": 370, "y": 760, "w": 610, "rot": 3,
            "blurs": [[300, 500, 700, 50], [290, 768, 940, 70], [0, 850, 1320, 2018]],
        }],
        "callouts": [
            {
                # Only the matched description line, no author line.
                "src": PM("20-explore-search-ichiji.png"), "crop": [300, 708, 900, 56],
                "x": 40, "y": 1270, "w": 640, "rot": -2, "label": "紹介文もヒット", "icon": "search",
                "anchor": {"device": 0, "rect": [296, 708, 910, 56]},
            },
            {
                "src": PM("09-circle-details.png"), "crop": [57, 1173, 1208, 645],
                "x": 320, "y": 1580, "w": 640, "rot": -2, "label": "サークル詳細", "icon": "pin",
            },
        ],
        "stickers": [],
    },
    # 06 Where am I.
    {
        "bg": "green",
        "shapes": [
            {"type": "circle", "x": 900, "y": 300, "r": 360, "color": "#FFFFFF", "opacity": 0.2},
        ],
        "text": {
            "x": 70, "y": 140, "w": 880, "size": 104, "eyebrow": "現在地",
            "title": "見えている文字で\n[現在地]を設定",
            "sub": "位置情報を許可しなくても\n会場を手動で選べます",
        },
        "devices": [
            {"src": PM("13-where-am-i-block-letter.png"), "x": 360, "y": 780, "w": 600, "rot": 4, "z": 20},
        ],
        "callouts": [
            {
                # Step 1 as a small card behind the phone: the hall list only.
                "src": PM("12-where-am-i-hall.png"), "crop": [55, 1000, 1100, 1010],
                "x": 50, "y": 1040, "w": 400, "rot": -5, "label": "会場を選ぶ", "icon": "pin", "z": 15,
            },
        ],
        "connectors": [{"device": 0, "raw": [150, 1335], "rect": [95, 1125, 200, 200], "to": [250, 1700]}],
        "stickers": [
            {"kind": "circle", "text": "3\nステップ", "x": 790, "y": 560, "d": 180, "size": 38, "rot": 8, "color": "ink"},
            {"kind": "sign", "text": "あ", "caption": "会場の大きな文字", "x": 90, "y": 1690, "d": 300, "rot": -6, "z": 30},
            {"kind": "pill", "text": "位置情報は端末内だけで処理", "icon": "lock", "x": 340, "y": 2040, "size": 32, "rot": -3, "color": "white"},
        ],
    },
]

# ---------------------------------------------------------------- iPad 13"
# The iPad layouts live in slides_ipad.py (same folder).
from slides_ipad import IPAD  # noqa: E402

# ---------------------------------------------------------------- iPhone Duo
DI = lambda f: P("duo", f)  # noqa: E731

DUO_INNER = [
    # 01 Hero: the venue map, zoom into the West hall. The crop leaves out the past-event chip,
    # the status rail and the empty bottom bar; the callout sits below the east halls.
    {
        "bg": "green",
        "brand": {"x": 70, "y": 70, "size": 56},
        "shapes": [
            {"type": "circle", "x": 1000, "y": 1150, "r": 420, "color": "#FFFFFF", "opacity": 0.22},
            {"type": "circle", "x": 40, "y": 1380, "r": 260, "color": "#FFFFFF", "opacity": 0.18},
        ],
        "text": {"x": 70, "y": 175, "w": 760, "size": 88, "title": "会場全体を、\n[地図]で見渡す",
                 "sub": "東京ビッグサイトのホールと配置を\nフロアマップで確認"},
        "devices": [{"src": DI("01-map-campus.png"), "crop": [0, 345, 2420, 1435], "x": 20, "y": 610, "w": 960, "rot": -2}],
        "callouts": [
            {"src": DI("09-map-west-hall-located.png"), "crop": [666, 333, 1284, 1236], "x": 655, "y": 1125, "w": 290,
             "rot": 3, "label": "ホールの中まで", "icon": "zoom", "label_side": "right",
             "anchor": {"device": 0, "rect": [1255, 1495, 190, 210], "start": [1455, 1560]}},
        ],
        "stickers": [
            {"kind": "circle", "text": "非公式", "x": 800, "y": 420, "d": 160, "size": 40, "rot": 10, "color": "ink"},
            {"kind": "circle", "text": "無料", "x": 50, "y": 1210, "d": 150, "size": 46, "rot": -8, "color": "white"},
        ],
    },
    # 02 Floor map colours: hall plan, a native-size zoom of the plan/favourite run, genre legend.
    {
        "bg": "soft",
        "shapes": [
            {"type": "circle", "x": 980, "y": 420, "r": 300, "color": "#FFFFFF"},
            {"type": "icon", "name": "palette", "x": 640, "y": 1120, "size": 320, "opacity": 0.05, "rot": -12},
        ],
        "text": {"x": 70, "y": 80, "w": 860, "size": 88, "eyebrow": "フロアマップ", "title": "気になるサークルを\n[色分け]して整理",
                 "sub": "保存したサークルとプランが\nフロアマップに色で並ぶ"},
        "devices": [{"src": DI("02-map-hall-plan-marks.png"), "crop": [40, 420, 2140, 1587], "x": 20, "y": 590, "w": 960, "rot": 0}],
        "callouts": [
            {"src": DI("25-map-plan-marks-zoom.png"), "crop": [1215, 695, 910, 305], "x": 450, "y": 900, "w": 500, "rot": 2,
             "label": "プランとお気に入り", "icon": "star", "anchor": {"device": 0, "rect": [1305, 540, 400, 135]}},
            {"src": DI("18-map-genre-distribution.png"), "crop": [1474, 756, 1077, 523], "x": 40, "y": 1150, "w": 400, "rot": -3,
             "label": "ジャンル分布", "icon": "palette"},
        ],
        "stickers": [{"kind": "pill", "text": "Circle.msと同期", "icon": "refresh", "x": 600, "y": 500, "size": 32, "rot": 5, "color": "ink"}],
    },
    # 03 Shared Plans: board + item sheet, activity row.
    {
        "bg": "soft",
        "shapes": [
            {"type": "circle", "x": 120, "y": 1000, "r": 360, "color": "#FFFFFF"},
            {"type": "icon", "name": "users", "x": 660, "y": 50, "size": 300, "opacity": 0.05, "rot": 8},
        ],
        "text": {"x": 70, "y": 80, "w": 860, "size": 88, "eyebrow": "共有プラン", "title": "仲間と買い物を、\n[リアルタイム]で共有",
                 "sub": "誰が何を買うか、\nひとつのプランで確かめられる"},
        "devices": [
            {"src": DI("10-plans-board.png"), "status": "#F2F2F7", "x": 20, "y": 590, "w": 680, "rot": -4, "z": 10},
            {"src": DI("12-plan-item-sheet.png"), "status": "#C2C2C6", "x": 300, "y": 770, "w": 680, "rot": 4, "z": 20},
        ],
        "callouts": [
            {"src": DI("10-plans-board.png"), "crop": [281, 888, 1745, 146], "x": 60, "y": 1300, "w": 760, "rot": -1,
             "label": "変更がすぐ届く", "icon": "radio", "z": 60},
        ],
        "stickers": [{"kind": "pill", "text": "リアルタイム共有", "icon": "users", "x": 560, "y": 520, "size": 32, "rot": -4, "color": "green"}],
    },
    # 04 Statuses: the board cropped to two rows; two 1.7x zooms of the status lines only.
    {
        "bg": "white",
        "shapes": [
            {"type": "rect", "x": 600, "y": 520, "w": 480, "h": 700, "r": 70, "color": "#F3F6EF"},
            {"type": "icon", "name": "bag", "x": 700, "y": 1230, "size": 180, "opacity": 0.04, "rot": -8},
        ],
        "text": {"x": 70, "y": 80, "w": 860, "size": 92, "eyebrow": "買い物の状況", "title": "買えた？完売？\n[ひと目]でわかる",
                 "sub": "メンバーの買い物の状況を\nみんなで同じ画面に"},
        "devices": [{"src": DI("17-plans-board-statuses-more.png"), "crop": [250, 400, 2100, 1130], "x": 40, "y": 735, "w": 920, "rot": 0}],
        "callouts": [
            {"src": DI("17-plans-board-statuses-more.png"), "crop": [410, 798, 440, 100], "x": 500, "y": 625, "w": 340, "rot": 2,
             "label": "完売", "icon": "check", "label_side": "right",
             "anchor": {"device": 0, "rect": [300, 805, 2000, 90], "start": [1700, 795]}},
            {"src": DI("17-plans-board-statuses-more.png"), "crop": [410, 1378, 520, 105], "x": 110, "y": 1305, "w": 400, "rot": -1.5,
             "label": "買えた数の食い違い", "icon": "users",
             "anchor": {"device": 0, "rect": [300, 1383, 2000, 95], "start": [800, 1488]}},
        ],
        "stickers": [],
    },
    # 05 Search: a generic query; the callout shows only the matched description line.
    {
        "bg": "soft",
        "shapes": [
            {"type": "circle", "x": 960, "y": 1350, "r": 360, "color": "#FFFFFF"},
            {"type": "icon", "name": "search", "x": 700, "y": 40, "size": 300, "opacity": 0.05},
        ],
        "text": {"x": 70, "y": 80, "w": 860, "size": 88, "eyebrow": "サークルを探す", "title": "名前も紹介文も\nまとめて[検索]",
                 "sub": "サークル名・作家名・紹介文から探して\n地図で場所まで確認"},
        "devices": [{"src": DI("26-explore-search-original.png"), "status": "#FFFFFF", "x": 20, "y": 590, "w": 960, "rot": 0}],
        "callouts": [
            {"src": DI("26-explore-search-original.png"), "crop": [300, 1324, 935, 62], "x": 430, "y": 1150, "w": 530, "rot": 2,
             "label": "紹介文もヒット", "icon": "search", "label_side": "right",
             "anchor": {"device": 0, "rect": [312, 1328, 900, 56], "start": [1222, 1356]}},
            {"src": DI("15-circle-details.png"), "crop": [221, 1365, 1250, 400], "x": 40, "y": 1255, "w": 350, "rot": -3,
             "label": "サークル詳細", "icon": "pin"},
        ],
        "stickers": [],
    },
    # 06 Where am I: step 1 small and behind (hall list only), the kana grid in front, あ sign.
    {
        "bg": "green",
        "shapes": [
            {"type": "circle", "x": 960, "y": 220, "r": 300, "color": "#FFFFFF", "opacity": 0.2},
            {"type": "circle", "x": 60, "y": 1300, "r": 280, "color": "#FFFFFF", "opacity": 0.18},
        ],
        "text": {"x": 70, "y": 80, "w": 860, "size": 88, "eyebrow": "現在地", "title": "見えている文字で\n[現在地]を設定",
                 "sub": "位置情報を許可しなくても\n会場を手動で選べます"},
        "devices": [
            {"src": DI("05-where-am-i-venue.png"), "crop": [450, 270, 1957, 1590], "x": 30, "y": 590, "w": 540, "rot": -4, "z": 10},
            {"src": DI("06-where-am-i-block-letter.png"), "crop": [450, 0, 1957, 1760], "x": 370, "y": 760, "w": 600, "rot": 3, "z": 20},
        ],
        "callouts": [],
        "connectors": [{"device": 1, "raw": [511, 1000], "rect": [511, 868, 257, 262], "to": [245, 1100]}],
        "stickers": [
            {"kind": "circle", "text": "3\nステップ", "x": 810, "y": 400, "d": 150, "size": 32, "rot": 8, "color": "ink"},
            {"kind": "sign", "text": "あ", "caption": "会場の大きな文字", "x": 55, "y": 1085, "d": 200, "rot": -6, "z": 80},
            {"kind": "pill", "text": "位置情報は端末内だけで処理", "icon": "lock", "x": 390, "y": 1335, "size": 28, "rot": -2, "color": "white"},
        ],
    },
]

DUO_OUTER = [
    {
        "bg": "green",
        "brand": {"x": 70, "y": 80, "size": 64},
        "shapes": [
            {"type": "circle", "x": 1000, "y": 1100, "r": 420, "color": "#FFFFFF", "opacity": 0.22},
            {"type": "circle", "x": 60, "y": 1400, "r": 260, "color": "#FFFFFF", "opacity": 0.18},
        ],
        "text": {"x": 70, "y": 200, "w": 860, "size": 100, "title": "会場全体を、\n[地図]で見渡す",
                 "sub": "東京ビッグサイトのホールと配置を\nフロアマップで確認"},
        # The crop leaves out the past-event chip and the status rail.
        "devices": [{"src": DI("21-cover-map-campus.png"), "crop": [0, 470, 1398, 1564], "x": 320, "y": 640, "w": 640, "rot": 3}],
        "callouts": [
            {"src": DI("09-map-west-hall-located.png"), "crop": [666, 333, 1284, 1236], "x": 40, "y": 1060, "w": 330,
             "rot": -3, "label": "ホールの中まで", "icon": "zoom", "raw_size": [2853, 2007],
             "anchor": {"device": 0, "rect": [575, 1420, 165, 185]}},
        ],
        "stickers": [
            {"kind": "circle", "text": "非公式", "x": 790, "y": 520, "d": 180, "size": 46, "rot": 10, "color": "ink"},
            {"kind": "circle", "text": "無料", "x": 90, "y": 700, "d": 160, "size": 50, "rot": -8, "color": "white"},
        ],
    },
    {
        "bg": "soft",
        "shapes": [
            {"type": "circle", "x": 120, "y": 1000, "r": 380, "color": "#FFFFFF"},
            {"type": "icon", "name": "users", "x": 730, "y": 10, "size": 250, "opacity": 0.04, "rot": 8},
        ],
        "text": {"x": 70, "y": 90, "w": 880, "size": 96, "eyebrow": "共有プラン", "title": "仲間と買い物を、\n[リアルタイム]で共有",
                 "sub": "誰が何を買うか、\nひとつのプランで確かめられる"},
        "devices": [{"src": DI("20-cover-plans-board.png"), "status": "#F2F2F7", "x": 120, "y": 600, "w": 600, "rot": -3}],
        "callouts": [
            {"src": DI("20-cover-plans-board.png"), "crop": [51, 890, 770, 140], "x": 400, "y": 1150, "w": 560, "rot": 2,
             "label": "変更がすぐ届く", "icon": "radio", "raw_size": [1398, 2034],
             "anchor": {"device": 0, "rect": [51, 890, 770, 140]}},
        ],
        "stickers": [{"kind": "pill", "text": "リアルタイム共有", "icon": "users", "x": 560, "y": 545, "size": 36, "rot": -4, "color": "green"}],
    },
]

_PM = ("promax", {"W": 1320, "H": 2868, "frames": FRAMES, "default_frame": "iphone", "slides": PROMAX})
_IP = ("ipad", {"W": 2064, "H": 2752, "frames": FRAMES, "default_frame": "ipad", "slides": IPAD})
_DI = ("duo-inner", {"W": 2007, "H": 2853, "out_dir": "duo", "prefix": "", "frames": FRAMES, "default_frame": "duo_inner", "slides": DUO_INNER})
_DO = ("duo-outer", {"W": 1398, "H": 2034, "out_dir": "duo", "prefix": "outer-", "frames": FRAMES, "default_frame": "duo_cover", "slides": DUO_OUTER})

DEVICES = {
    "promax": [_PM],
    "ipad": [_IP],
    "duo": [_DI, _DO],
    "duo-inner": [_DI],
    "duo-outer": [_DO],
    "all": [_PM, _IP, _DI, _DO],
}
