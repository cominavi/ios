"""Slide layouts for every device. Lengths in u (1u = canvas width / 1000).

Crop rectangles ("crop", "rect") are [x, y, w, h] in raw screenshot pixels.
Every circle name, pen name, description, handle and cut on these captures comes
from the fictional demo catalog (raw2/): no real circle appears on a slide.
"""
import os

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(BASE, "raw2")


def P(*parts):
    return os.path.join(RAW, *parts)


# Plan and favourite colours as the map draws them (sampled from raw2/promax/23).
PLAN_GREEN = ("#95DDA9", "#34C759")
FAV_ORANGE = ("#F9B78A", "#FF9349")

FRAMES = {
    # bezel: frame thickness / outer width. radius: screen corner / screen width.
    # The raw size of each screen comes from its PNG; "raw" here is documentation only.
    "iphone": {"kind": "phone", "raw": (1320, 2868), "bezel": 0.026, "radius": 0.135, "island": (0.286, 0.084, 0.025)},
    "ipad": {"kind": "tablet", "raw": (2064, 2752), "bezel": 0.022, "radius": 0.045},
    "duo_inner": {"kind": "fold", "raw": (2853, 2007), "bezel": 0.016, "radius": 0.04, "hinge": True,
                  "status_patch": {"rect": [2618, 150, 184, 168], "c": [2708, 228], "h": 34,
                                   "glass": [2628, 150, 162, 162, 80]}},
    "duo_cover": {"kind": "phone", "raw": (1398, 2034), "bezel": 0.026, "radius": 0.11,
                  "status_patch": {"rect": [1163, 316, 194, 164], "c": [1256, 382], "h": 34,
                                   "glass": [1172, 316, 163, 152, 80]}},
}

# ---------------------------------------------------------------- iPhone 6.9"
PM = lambda f: P("promax", f)  # noqa: E731

PROMAX = [
    # 01 Hero: the venue map, with a zoom into the West hall floor plan.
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
                # The West hall floor plan (raw 03) linked to the West hall badge on the campus map.
                "src": PM("03-hall-floor-plan-circles.png"), "crop": [110, 700, 820, 700],
                "x": 46, "y": 1300, "w": 430, "rot": -3, "label": "ホールの中まで", "icon": "zoom",
                "anchor": {"device": 0, "rect": [530, 1790, 230, 200], "link": True},
            }
        ],
        "stickers": [
            # The pill covers the event chip (its 過去の開催 badge dates the demo catalog).
            {"kind": "pill", "text": "東京ビッグサイト対応", "icon": "map", "x": 380, "y": 782, "size": 38, "rot": 3, "color": "ink"},
            {"kind": "circle", "text": "無料", "x": 790, "y": 520, "d": 180, "size": 56, "rot": 10, "color": "white"},
        ],
    },
    # 02 Floor map colours: the plan run on the map, a map key, and the cards of the tapped table.
    {
        "bg": "soft",
        "shapes": [
            {"type": "circle", "x": 980, "y": 760, "r": 380, "color": "#FFFFFF"},
            {"type": "icon", "name": "palette", "x": 30, "y": 1780, "size": 380, "opacity": 0.05, "rot": -12},
        ],
        "text": {
            "x": 70, "y": 140, "w": 880, "size": 100, "eyebrow": "フロアマップ",
            "title": "気になるサークルを\n[色分け]して整理",
            "sub": "プランとお気に入りが地図に色で並び、\nタップでサークルがわかる",
        },
        # Raw 26: the plan run on the あ wall at the closest zoom, with the plan status marks
        # (iPhone draws marks here: its closest zoom stays under the cut threshold).
        "devices": [{"src": PM("26-map-plan-run-marks.png"), "x": 330, "y": 640, "w": 630, "rot": 2}],
        "callouts": [
            {
                # Raw 22: the circle sheet of the tapped table あ03 (苺大福商店 あ03a, 黒猫ラボ あ03b).
                "src": PM("22-map-circle-sheet-large.png"), "crop": [57, 478, 1206, 1100],
                "x": 40, "y": 1650, "w": 400, "rot": -2, "label": "タップでサークルを表示", "icon": "pin", "z": 62,
                "anchor": {"device": 0, "rect": [600, 1420, 272, 384], "link": True},
            },
            {
                # Raw 08: the genre colours legend of the same hall.
                "src": PM("08-map-genre-distribution.png"), "crop": [192, 1462, 1080, 534],
                "x": 600, "y": 1760, "w": 360, "rot": 3, "label": "ジャンル分布", "icon": "palette",
                "label_side": "right", "z": 60,
            },
        ],
        "connectors": [
            # Map key: lines from the green band of the plan run and from the orange table.
            {"device": 0, "raw": [360, 1405], "to": [200, 1045]},
            {"device": 0, "raw": [215, 1610], "to": [215, 1240]},
        ],
        "stickers": [
            {"kind": "legend", "text": [(*PLAN_GREEN, "プラン")], "x": 50, "y": 1000, "size": 40, "rot": -2, "z": 75},
            {"kind": "legend", "text": [(*FAV_ORANGE, "お気に入り")], "x": 50, "y": 1195, "size": 40, "rot": 2, "z": 75},
            # Covers the event chip (過去の開催).
            {"kind": "pill", "text": "Circle.msと同期", "icon": "refresh", "x": 560, "y": 740, "size": 30, "rot": 2, "color": "green"},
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
                # The live activity row, without its clock time.
                "src": PM("05-plans-board-today.png"), "crop": [80, 868, 860, 134],
                "x": 70, "y": 1880, "w": 860, "rot": -1, "label": "変更がすぐ届く", "icon": "radio", "z": 60,
            },
        ],
        "stickers": [
            {"kind": "pill", "text": "リアルタイム共有", "icon": "users", "x": 560, "y": 690, "size": 38, "rot": -4, "color": "green"},
        ],
    },
    # 04 Plan statuses: three status lines zoomed at the same aspect as on the screen.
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
        "devices": [{"src": PM("07-plans-board-statuses.png"), "x": 40, "y": 740, "w": 600, "rot": 0}],
        "callouts": [
            {
                "src": PM("07-plans-board-statuses.png"), "crop": [210, 1170, 410, 84],
                "x": 560, "y": 900, "w": 400, "rot": 2, "label": "完売", "icon": "check", "label_side": "right",
                "anchor": {"device": 0, "rect": [210, 1170, 410, 84]},
            },
            {
                "src": PM("07-plans-board-statuses.png"), "crop": [205, 1737, 1020, 96],
                "x": 320, "y": 1390, "w": 650, "rot": -1.5, "label": "買えた数の食い違い", "icon": "users", "label_side": "right",
                "anchor": {"device": 0, "rect": [205, 1737, 1020, 96]},
            },
            {
                "src": PM("07-plans-board-statuses.png"), "crop": [210, 2280, 540, 84],
                "x": 430, "y": 1830, "w": 530, "rot": 1.5, "label": "一部だけ買えた", "icon": "bag", "label_side": "right",
                "anchor": {"device": 0, "rect": [210, 2280, 540, 84]},
            },
        ],
        "stickers": [],
    },
    # 05 Search: the query 猫 finds the circle by name and by description; its details card.
    {
        "bg": "soft",
        "shapes": [
            {"type": "circle", "x": 960, "y": 1000, "r": 380, "color": "#FFFFFF"},
            {"type": "icon", "name": "search", "x": 620, "y": 140, "size": 400, "opacity": 0.05},
        ],
        "text": {
            "x": 70, "y": 140, "w": 880, "size": 100, "eyebrow": "サークルを探す",
            "title": "名前も紹介文も\nまとめて[検索]",
            "sub": "サークル名・作家名・紹介文から探して\n地図で場所まで確認",
        },
        # Raw 20: the list results for 猫 with the fictional cat cuts; 黒猫ラボ (西あ03b) is first.
        # The list, not the gallery: on iPhone the gallery cell is 4:5 and frames each cut with grey bars.
        "devices": [{"src": PM("20-explore-search-ichiji.png"), "x": 40, "y": 700, "w": 560, "rot": -3}],
        "callouts": [
            {
                # Details of the same circle: cut, pen name, invented X handle and its space.
                "src": PM("09-circle-details.png"), "crop": [40, 390, 1240, 990],
                "x": 635, "y": 700, "w": 340, "rot": 3, "label": "サークル詳細", "icon": "pin", "label_side": "right",
                "anchor": {"device": 0, "rect": [48, 500, 1250, 335], "link": True},
            },
            {
                # The description of the same row matches 猫 as well (a zoom of the same capture).
                "src": PM("20-explore-search-ichiji.png"), "crop": [300, 700, 900, 112],
                "x": 300, "y": 1200, "w": 660, "rot": -2, "label": "紹介文もヒット", "icon": "search", "z": 62,
                "anchor": {"device": 0, "rect": [300, 700, 900, 112]},
            },
        ],
        "stickers": [
            {"kind": "pill", "text": "「猫」で9件", "icon": "search", "x": 560, "y": 1560, "size": 40, "rot": 4, "color": "green"},
        ],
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
                "src": PM("12-where-am-i-hall.png"), "crop": [55, 1000, 1210, 1000],
                "x": 50, "y": 1040, "w": 400, "rot": -5, "label": "会場を選ぶ", "icon": "pin", "z": 15,
            },
        ],
        "connectors": [{"device": 0, "raw": [190, 1352], "rect": [70, 1090, 250, 262], "to": [250, 1700]}],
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
# Inner display: the app runs in landscape, so the inner slides are landscape (2853 x 2007) and
# show each inner capture whole, at its own 2853 x 2007 aspect. Units: 1u = 2853 / 1400 px, so the
# canvas is 1400 x 985 u. Text on the left, the device on the right, cards at the bottom left.
# Cover display: portrait 1398 x 2034, every cover capture whole.
DI = lambda f: P("duo", f)  # noqa: E731

# Device position on the inner canvas: screen origin = (x + 0.016 w, y + 0.016 w),
# scale = 0.968 w / 2853 u per raw px.
_DEV = {"x": 500, "y": 140, "w": 860}

DUO_INNER = [
    # 01 Hero: the venue map with the West hall floor plan.
    {
        "bg": "green",
        "brand": {"x": 60, "y": 52, "size": 50},
        "shapes": [
            {"type": "circle", "x": 1300, "y": 900, "r": 330, "color": "#FFFFFF", "opacity": 0.22},
            {"type": "circle", "x": 80, "y": 980, "r": 230, "color": "#FFFFFF", "opacity": 0.18},
        ],
        "text": {"x": 60, "y": 150, "w": 420, "size": 76, "title": "会場全体を、\n[地図]で\n見渡す",
                 "sub": "東京ビッグサイトのホールと\n配置をフロアマップで確認", "sub_size": 25},
        "devices": [{"src": DI("01-map-campus.png"), "status": "glass", "x": 500, "y": 130, "w": 860, "rot": 2}],
        "callouts": [
            {"src": DI("09-map-west-hall-located.png"), "crop": [650, 470, 1320, 1060], "x": 60, "y": 650, "w": 320,
             "rot": -3, "label": "ホールの中まで", "icon": "zoom",
             "anchor": {"device": 0, "rect": [1200, 1440, 300, 280], "link": True}},
        ],
        "stickers": [
            # Covers the event chip (過去の開催).
            {"kind": "pill", "text": "東京ビッグサイト対応", "icon": "map", "x": 520, "y": 150, "size": 30, "rot": 2, "color": "ink"},
            {"kind": "circle", "text": "無料", "x": 1235, "y": 790, "d": 140, "size": 44, "rot": 10, "color": "white"},
        ],
    },
    # 02 Floor map colours: the plan run with a map key, and the cards of the tapped table あ03.
    {
        "bg": "soft",
        "shapes": [
            {"type": "circle", "x": 1350, "y": 120, "r": 260, "color": "#FFFFFF"},
            {"type": "icon", "name": "palette", "x": 300, "y": 820, "size": 200, "opacity": 0.05, "rot": -12},
        ],
        "text": {"x": 60, "y": 60, "w": 420, "size": 76, "eyebrow": "フロアマップ", "title": "気になる\nサークルを\n[色分け]して整理",
                 "sub": "プランとお気に入りが地図に\n色で並び、タップでわかる", "sub_size": 25},
        # Raw 30: the plan run of the あ wall at a high zoom, turned so the cuts stand upright.
        "devices": [{"src": DI("30-map-cuts-on-tables.png"), "status": "glass", **_DEV}],
        "callouts": [
            # Raw 19: the circle sheet of table あ03 (苺大福商店 あ03a, 黒猫ラボ あ03b).
            {"src": DI("19-map-circle-sheet-cuts.png"), "crop": [490, 290, 1880, 1610], "x": 60, "y": 585, "w": 380,
             "rot": -2, "label": "タップでサークルを表示", "icon": "pin",
             "anchor": {"device": 0, "rect": [1448, 868, 354, 329], "start": [1625, 1300], "link": True}},
            {"src": DI("18-map-genre-distribution.png"), "crop": [1476, 757, 1076, 524], "x": 1090, "y": 770, "w": 270,
             "rot": 2, "label": "ジャンル分布", "icon": "palette", "label_side": "right"},
        ],
        "connectors": [
            # Map key: the green band of the plan run, and the orange table of くじら舎.
            {"device": 0, "raw": [1345, 775], "to": [905, 318]},
            {"device": 0, "raw": [2275, 1290], "to": [1080, 610]},
        ],
        "stickers": [
            {"kind": "legend", "text": [(*PLAN_GREEN, "プラン")], "x": 840, "y": 290, "size": 28, "rot": 2, "z": 75},
            {"kind": "legend", "text": [(*FAV_ORANGE, "お気に入り")], "x": 900, "y": 590, "size": 28, "rot": -2, "z": 75},
            # Covers the event chip (過去の開催).
            {"kind": "pill", "text": "Circle.msと同期", "icon": "refresh", "x": 625, "y": 163, "size": 19, "rot": -2, "color": "green"},
        ],
    },
    # 03 Shared Plans: the board, the item sheet, the live activity row.
    {
        "bg": "soft",
        "shapes": [
            {"type": "circle", "x": 150, "y": 820, "r": 300, "color": "#FFFFFF"},
            {"type": "icon", "name": "users", "x": 1180, "y": 780, "size": 180, "opacity": 0.05, "rot": 8},
        ],
        "text": {"x": 60, "y": 60, "w": 420, "size": 76, "eyebrow": "共有プラン", "title": "仲間と\n買い物を、\n[リアルタイム]で共有",
                 "sub": "誰が何を買うか、\nひとつのプランで確かめられる", "sub_size": 25},
        "devices": [{"src": DI("10-plans-board.png"), "status": "#F2F2F7", **_DEV}],
        "callouts": [
            {"src": DI("12-plan-item-sheet.png"), "crop": [452, 678, 1948, 1300], "x": 60, "y": 610, "w": 420,
             "rot": -2, "label": "欲しい人と買う人", "icon": "users", "z": 62},
            {"src": DI("10-plans-board.png"), "crop": [300, 890, 720, 130], "x": 800, "y": 845, "w": 470,
             "rot": -1, "label": "変更がすぐ届く", "icon": "radio",
             "anchor": {"device": 0, "rect": [300, 890, 720, 130]}},
        ],
        "stickers": [{"kind": "pill", "text": "リアルタイム共有", "icon": "users", "x": 1080, "y": 66, "size": 28, "rot": -3, "color": "green"}],
    },
    # 04 Statuses: three status lines, each zoomed at its own aspect.
    {
        "bg": "white",
        "shapes": [
            {"type": "rect", "x": 20, "y": 560, "w": 460, "h": 400, "r": 60, "color": "#F3F6EF"},
        ],
        "text": {"x": 60, "y": 60, "w": 420, "size": 76, "eyebrow": "買い物の状況", "title": "買えた？完売？\n[ひと目]で\nわかる",
                 "sub": "メンバーの買い物の状況を\nみんなで同じ画面に", "sub_size": 25},
        "devices": [{"src": DI("17-plans-board-statuses-more.png"), "status": "#F2F2F7", **_DEV}],
        "callouts": [
            {"src": DI("17-plans-board-statuses-more.png"), "crop": [430, 770, 406, 69], "x": 60, "y": 590, "w": 300,
             "rot": 2, "label": "完売", "icon": "check",
             "anchor": {"device": 0, "rect": [430, 770, 406, 69]}},
            {"src": DI("17-plans-board-statuses-more.png"), "crop": [430, 1348, 476, 67], "x": 60, "y": 745, "w": 340,
             "rot": -1.5, "label": "買えた数の食い違い", "icon": "users",
             "anchor": {"device": 0, "rect": [430, 1348, 476, 67]}},
            {"src": DI("17-plans-board-statuses-more.png"), "crop": [430, 1882, 544, 69], "x": 60, "y": 900, "w": 380,
             "rot": 1.5, "label": "一部だけ買えた", "icon": "bag",
             "anchor": {"device": 0, "rect": [430, 1882, 544, 69]}},
        ],
        "stickers": [],
    },
    # 05 Search 猫: the gallery of cat cuts, the same circle's details and its list row.
    {
        "bg": "soft",
        "shapes": [
            {"type": "circle", "x": 1350, "y": 120, "r": 260, "color": "#FFFFFF"},
            {"type": "icon", "name": "search", "x": 330, "y": 40, "size": 160, "opacity": 0.05},
        ],
        "text": {"x": 60, "y": 60, "w": 420, "size": 76, "eyebrow": "サークルを探す", "title": "名前も紹介文も\nまとめて\n[検索]",
                 "sub": "サークル名・作家名・紹介文から\n探して、地図で場所まで確認", "sub_size": 25},
        "devices": [{"src": DI("28-explore-search-gallery.png"), "status": "#FFFFFF", **_DEV}],
        "callouts": [
            {"src": DI("15-circle-details.png"), "crop": [220, 300, 2165, 1490], "x": 60, "y": 590, "w": 420,
             "rot": -2, "label": "サークル詳細", "icon": "pin",
             "anchor": {"device": 0, "rect": [52, 360, 606, 1047], "link": True}},
            {"src": DI("26-explore-search-original.png"), "crop": [55, 388, 1400, 322], "x": 760, "y": 820, "w": 560,
             "rot": -1.5, "label": "紹介文もヒット", "icon": "search", "label_side": "right"},
        ],
        "stickers": [{"kind": "pill", "text": "「猫」で9件", "icon": "search", "x": 1090, "y": 60, "size": 30, "rot": 3, "color": "green"}],
    },
    # 06 Where am I: step 1 card, the kana grid, the あ sign.
    {
        "bg": "green",
        "shapes": [
            {"type": "circle", "x": 1350, "y": 100, "r": 240, "color": "#FFFFFF", "opacity": 0.2},
            {"type": "circle", "x": 80, "y": 950, "r": 230, "color": "#FFFFFF", "opacity": 0.18},
        ],
        "text": {"x": 60, "y": 60, "w": 420, "size": 76, "eyebrow": "現在地", "title": "見えている\n文字で\n[現在地]を設定",
                 "sub": "位置情報を許可しなくても\n会場を手動で選べます", "sub_size": 25},
        "devices": [{"src": DI("06-where-am-i-block-letter.png"), "status": "glass", **_DEV}],
        "callouts": [
            {"src": DI("05-where-am-i-venue.png"), "crop": [480, 300, 1890, 1540], "x": 60, "y": 665, "w": 290,
             "rot": -4, "label": "会場を選ぶ", "icon": "pin", "z": 15},
        ],
        "connectors": [{"device": 0, "rect": [548, 917, 190, 166], "to": [480, 790]}],
        "stickers": [
            # Covers the event chip (過去の開催).
            {"kind": "pill", "text": "手動で設定", "icon": "pin", "x": 450, "y": 138, "size": 36, "rot": -2, "color": "ink"},
            {"kind": "circle", "text": "3\nステップ", "x": 1250, "y": 30, "d": 130, "size": 28, "rot": 8, "color": "ink"},
            {"kind": "sign", "text": "あ", "caption": "会場の大きな文字", "x": 400, "y": 720, "d": 160, "rot": -6, "z": 80},
            {"kind": "pill", "text": "位置情報は端末内だけで処理", "icon": "lock", "x": 820, "y": 880, "size": 26, "rot": -2, "color": "white"},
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
        # The whole cover capture, at its own 1398 x 2034 aspect.
        "devices": [{"src": DI("21-cover-map-campus.png"), "status": "glass", "x": 390, "y": 610, "w": 560, "rot": 3}],
        "callouts": [
            {"src": DI("09-map-west-hall-located.png"), "crop": [650, 470, 1320, 1060], "x": 40, "y": 1020, "w": 340,
             "rot": -3, "label": "ホールの中まで", "icon": "zoom",
             "anchor": {"device": 0, "rect": [540, 1370, 230, 230], "link": True}},
        ],
        "stickers": [
            # Covers the event chip (過去の開催).
            {"kind": "pill", "text": "東京ビッグサイト対応", "icon": "map", "x": 410, "y": 638, "size": 32, "rot": 3, "color": "ink"},
            {"kind": "circle", "text": "無料", "x": 90, "y": 700, "d": 170, "size": 52, "rot": -8, "color": "white"},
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
        "devices": [{"src": DI("20-cover-plans-board.png"), "status": "#F2F2F7", "x": 110, "y": 600, "w": 560, "rot": -3}],
        "callouts": [
            {"src": DI("20-cover-plans-board.png"), "crop": [70, 895, 700, 130], "x": 400, "y": 1180, "w": 560, "rot": 2,
             "label": "変更がすぐ届く", "icon": "radio",
             "anchor": {"device": 0, "rect": [70, 895, 700, 130]}},
        ],
        "stickers": [{"kind": "pill", "text": "リアルタイム共有", "icon": "users", "x": 560, "y": 545, "size": 36, "rot": -4, "color": "green"}],
    },
]

_PM = ("promax", {"W": 1320, "H": 2868, "frames": FRAMES, "default_frame": "iphone", "slides": PROMAX, "store": "promax"})
_IP = ("ipad", {"W": 2064, "H": 2752, "frames": FRAMES, "default_frame": "ipad", "slides": IPAD, "store": "ipad"})
_DI = ("duo-inner", {"W": 2853, "H": 2007, "units": 1400, "out_dir": "duo", "prefix": "inner-", "frames": FRAMES, "default_frame": "duo_inner", "slides": DUO_INNER, "store": "duo-inner"})
_DO = ("duo-outer", {"W": 1398, "H": 2034, "out_dir": "duo", "prefix": "outer-", "frames": FRAMES, "default_frame": "duo_cover", "slides": DUO_OUTER, "store": "duo-outer"})

DEVICES = {
    "promax": [_PM],
    "ipad": [_IP],
    "duo": [_DI, _DO],
    "duo-inner": [_DI],
    "duo-outer": [_DO],
    "all": [_PM, _IP, _DI, _DO],
}
