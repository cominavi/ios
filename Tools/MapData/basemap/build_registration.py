#!/usr/bin/env python3
"""Build ComiNavi/Resources/MapData/BigSight/registration-c<N>.json.

Each hall's control points pair a corner of the hall's inner walls on the
official hall map (the catalog's high-resolution units, the pixels of the
`LWMP<day><map>` images) with the same corner of the base map hall. The base
map corner comes from Tokyo Big Sight's campus plan through the same transform
that `build_basemap.py` uses, so the tables land inside the hall polygon by
construction. The fit is the map preview tool's (`Tools/MapPreview/mapdata.py`),
so its check refits to the same numbers.

Usage:
  python3 build_registration.py --event 108 --catalog webcatalog108.db \
      --out ../../../ComiNavi/Resources/MapData/BigSight/registration-c108.json

A new Comiket can take an earlier one's control points and regions with
`--like`, when its catalog draws every map and hall at the same size and place
(`MAP_LAYOUTS`) and has every block that a region names. `register_event.py`
runs this and the checks in one command.
"""

import argparse
import datetime
import json
import os
import sqlite3
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "..", "MapPreview"))

import build_basemap  # noqa: E402
import mapdata  # noqa: E402

CHECKED_ON = "2026-12-06"


# Inner wall corners on the official maps, read off the C108 images
# (`LWMP1E123` 4680×1760, `LWMP1W12` 3600×2680, `LWMP1S12` 2480×1360,
# `LWMP1E7` 2440×2640). The maps keep the plan's orientation except S12
# (turned a quarter: map x runs against plan y) and E7 (turned half).
# Each entry: hall code -> list of (label, map point, plan point).
def _east123(x0, x1, plan, y0=24, y1=1712):
    px0, py0, px1, py1 = plan
    return [
        ("outer-side corner toward E3", (x0, y0), (px0, py0)),
        ("outer-side corner toward E1", (x1, y0), (px1, py0)),
        ("galleria-side corner toward E1", (x1, y1), (px1, py1)),
        ("galleria-side corner toward E3", (x0, y1), (px0, py1)),
    ]


def _east456(x0, x1, plan, y0, y1):
    """E4-E6 on a map turned half: map x runs from E4 (plan east) to E6,
    and the map's top is the halls' outer (south) side."""
    px0, py0, px1, py1 = plan
    return [
        ("outer-side corner toward E4", (x0, y0), (px1, py1)),
        ("outer-side corner toward E6", (x1, y0), (px0, py1)),
        ("galleria-side corner toward E6", (x1, y1), (px0, py0)),
        ("galleria-side corner toward E4", (x0, y1), (px1, py0)),
    ]


def _west12(height=2680):
    return [
        ("W1 outer corner", (0, 0), (562.25, 346.25)),
        ("W2 outer corner", (3600, 0), (675.75, 346.25)),
        ("W2 outer end", (3600, height), (675.75, 430.5)),
        ("W1 outer end", (0, height), (562.25, 430.5)),
    ]


# Every event draws its own maps, so a new event needs its corners read again
# from its own images.
_E7 = [
    ("square corner by the Link Space", (80, 39), (240.0, 563.5)),
    ("corner by the cut", (2415.5, 39), (160.5, 563.5)),
    ("corner at the Link Space", (80, 2595.5), (240.0, 484.5)),
    ("where the outer walls would meet beyond the cut", (2415.5, 2595.5), (160.5, 484.5)),
]
OFFICIAL_CORNERS = {}
# C104 (`LWMP1E123` and `LWMP1E456` 4680×1680, `LWMP1E7` 2440×2640,
# `LWMP1W12` 3600×2560), read 2026-12-06. E123 and E456: the inner walls are
# the thin lines at y 25 and 1609; the partitions are not drawn, and lie in
# the aisle between the halls' tables (x 1520-1560 and 3080-3120), as in
# C108. E456 is turned half. E7 is drawn as in C108.
OFFICIAL_CORNERS[104] = {
    "E1": _east123(3100, 4680, (406.68, 405.25, 463.75, 460.0), 25, 1609),
    "E2": _east123(1540, 3100, (347.7, 405.25, 406.68, 460.0), 25, 1609),
    "E3": _east123(0, 1540, (290.75, 405.25, 347.7, 460.0), 25, 1609),
    "E4": _east456(0, 1540, (377.2, 493.75, 434.25, 548.5), 25, 1609),
    "E5": _east456(1540, 3100, (318.2, 493.75, 377.2, 548.5), 25, 1609),
    "E6": _east456(3100, 4680, (261.25, 493.75, 318.2, 548.5), 25, 1609),
    "E7": _E7,
    "W1": _west12(2560),
    "W2": _west12(2560),
}
# C108, read 2026-12-06.
OFFICIAL_CORNERS[108] = {
    "E1": _east123(3100, 4680, (406.68, 405.25, 463.75, 460.0)),
    "E2": _east123(1540, 3100, (347.7, 405.25, 406.68, 460.0)),
    "E3": _east123(0, 1540, (290.75, 405.25, 347.7, 460.0)),
    # W1 and W2 share one map, drawn to a single scale: both fit the four
    # outer corners of the pair. The official map draws the atrium's edge
    # rooms wider than the plan, so the inner corners are left out.
    "W1": _west12(),
    "W2": _west12(),
    "S1": [
        ("corner away from S2, west wall", (0, 17), (637.0, 303.1)),
        ("partition, west wall", (1258, 17), (637.0, 258.5)),
        ("partition, east wall", (1258, 1342), (677.5, 258.5)),
        ("corner away from S2, east wall", (0, 1342), (677.5, 303.1)),
    ],
    "S2": [
        ("partition, west wall", (1258, 17), (637.0, 258.5)),
        ("corner away from S1, west wall", (2480, 17), (637.0, 213.75)),
        ("corner away from S1, east wall", (2480, 1342), (677.5, 213.75)),
        ("partition, east wall", (1258, 1342), (677.5, 258.5)),
    ],
    "E7": _E7,
}


# Where the official map is not to scale along a wall, the tables against that
# wall get their own transform (`regions`). Every fit has no shear (see
# `mapdata.fit_orthogonal`), so a table stays a rectangle. Event -> hall code
# -> regions.
#
# E7: the map draws the diagonal wall 1.74° off the plan's and 18 m shorter
# (111 m against 129 m), and about 8 m further out. The tables along it keep
# the hall's scales and turn by those 1.74° about the wall's end at the Link
# Space, so their row runs along the plan's wall. That end is a corner on both
# drawings; the other two points are 400 map units into the hall, square to
# the wall from each of its ends on the map, placed on the plan by that turn
# (computed with the hall's fit and the "east-new" transform).
_E7_DIAGONAL = [
    ("diagonal wall at the Link Space", (1399, 2595.5), (203.06, 484.5)),
    ("400 units in from the diagonal wall's cut end, square to it", (2061.8, 485.1), (178.4, 549.0)),
    ("400 units in from the diagonal wall at the Link Space, square to it", (1045.3, 2408.6), (214.9, 490.6)),
]
_W1_SIDE = [
    ("W1 outer corner", (0, 0), (562.25, 346.25)),
    ("atrium edge at the outer wall", (976, 0), (587.25, 346.25)),
    ("W1 outer end", (0, 2560), (562.25, 430.5)),
]
_W2_SIDE = [
    ("W2 outer corner", (3600, 0), (675.75, 346.25)),
    ("atrium edge at the outer wall", (2624, 0), (650.75, 346.25)),
    ("W2 outer end", (3600, 2560), (675.75, 430.5)),
]

def _west_regions(side_blocks, north_blocks, wall_block, side, north):
    """C108 West 1 or 2. The wall block runs along the south wall and the outer
    wall (spaces 1-39), the north wall (40-57), the atrium's north side (58-61)
    and the atrium's side (66-73)."""
    side_note = "Tables between the outer wall and the West Atrium, scaled across to the plan's width"
    north_note = "Tables north of the West Atrium, scaled down to fit north of its side"
    return [
        {"note": side_note, "blocks": side_blocks, "points": side},
        {"note": side_note, "blocks": [wall_block], "spaces": [1, 39], "points": side},
        {"note": side_note, "blocks": [wall_block], "spaces": [66, 73], "points": side},
        {"note": north_note, "blocks": north_blocks, "points": north},
        {"note": north_note, "blocks": [wall_block], "spaces": [40, 61], "points": north},
    ]


REGIONS = {104: {
    "E7": [{
        "note": "Tables along the diagonal wall; the map draws that wall about 8 m further out than the plan and 1.74° off it",
        "blocks": ["ａ"], "spaces": [1, 20],
        "points": _E7_DIAGONAL,
    }],
    # West 1 and 2: the map draws the halls' sides beside the West Atrium
    # wider than the plan (the atrium's edge at x 976 and 2624 on the map, where
    # the halls' common fit puts it at 793 and 2807), and the atrium's north
    # side lower (y 865 against 767). Moving only the tables against the
    # atrium would set them on their neighbours, so every table between the
    # outer wall and the atrium keeps its place on the map and is scaled
    # across to fit: the outer wall and the atrium edge as drawn, fitted to
    # the plan's. The tables just north of the atrium are scaled down to fit
    # north of its side. Blocks that run along the outer wall past the atrium
    # take the region for those spaces only.
    "W1": [
        *[{"note": "Tables between the outer wall and the West Atrium, scaled across to the plan's width",
           "blocks": blocks, "spaces": spaces, "points": _W1_SIDE}
          for blocks, spaces in [
              (["ふ", "ひ", "は", "の", "ね", "む", "み", "ま", "ほ", "へ"], None),
              (["め"], [1, 37]),
              (["め"], [58, 69]),
          ]],
        {"note": "Tables north of the West Atrium, scaled down to fit north of its side",
         "blocks": ["め"], "spaces": [54, 57], "points": [
             ("W1 outer corner", (0, 0), (562.25, 346.25)),
             ("W2 partition, outer wall", (1782, 0), (617.0, 346.25)),
             ("atrium's north side at the outer wall", (0, 865), (562.25, 371.5)),
         ]},
    ],
    "W2": [
        {"note": "Tables between the outer wall and the West Atrium, scaled across to the plan's width",
         "blocks": blocks, "spaces": spaces, "points": _W2_SIDE}
        for blocks, spaces in [
            (["さ", "こ", "け", "く", "き", "か", "お", "え", "う", "い"], None),
            (["あ"], [1, 37]),
            (["あ"], [62, 69]),
        ]
    ],
}, 108: {
    "E7": [{
        "note": "Tables along the diagonal wall; the map draws that wall about 8 m further out than the plan and 1.74° off it",
        "blocks": ["Ａ"], "spaces": [1, 18],
        "points": _E7_DIAGONAL,
    }],
    # West 1 and 2 as in C104: the atrium's edge is at x 975 and 2625 on the
    # map and its north side at y 945. Every table between the outer wall and
    # the atrium is scaled across to fit; the tables north of the atrium are
    # scaled down to fit north of its side.
    "W1": _west_regions(
        ["ふ", "ひ", "は", "の", "ね", "む", "み", "ま", "ほ", "へ"], ["ぬ", "に", "な", "と", "て", "つ"], "め",
        side=[
            ("W1 outer corner", (0, 0), (562.25, 346.25)),
            ("atrium edge at the outer wall", (975, 0), (587.25, 346.25)),
            ("W1 outer end", (0, 2680), (562.25, 430.5)),
        ],
        north=[
            ("W1 outer corner", (0, 0), (562.25, 346.25)),
            ("W2 partition, outer wall", (1782, 0), (617.0, 346.25)),
            ("atrium's north side at the outer wall", (0, 945), (562.25, 371.5)),
        ],
    ),
    "W2": _west_regions(
        ["さ", "こ", "け", "く", "き", "か", "お", "え", "う", "い"], ["ち", "た", "そ", "せ", "す", "し"], "あ",
        side=[
            ("W2 outer corner", (3600, 0), (675.75, 346.25)),
            ("atrium edge at the outer wall", (2625, 0), (650.75, 346.25)),
            ("W2 outer end", (3600, 2680), (675.75, 430.5)),
        ],
        north=[
            ("W2 outer corner", (3600, 0), (675.75, 346.25)),
            ("W1 partition, outer wall", (1818, 0), (621.0, 346.25)),
            ("atrium's north side at the outer wall", (3600, 945), (675.75, 371.5)),
        ],
    ),
}}

# The maps and halls each event's points were read from: map file -> (width,
# height, rotate) and hall -> (map file, x, y, width, height), in the catalog's
# high-resolution units (`ComiketMapWC` and `ComiketAreaWC`, the `*2` columns).
# A catalog with the same layout draws its halls where these points expect them.
MAP_LAYOUTS = {
    104: {
        "maps": {"E123": (4680, 1680, 0), "E456": (4680, 1680, 1), "E7": (2440, 2640, 0), "W12": (3600, 2560, 0)},
        "halls": {
            "E1": ("E123", 3080, 0, 1600, 1680), "E2": ("E123", 1560, 0, 1640, 1680),
            "E3": ("E123", 0, 0, 1560, 1680), "E4": ("E456", 0, 0, 1560, 1680),
            "E5": ("E456", 1560, 0, 1640, 1680), "E6": ("E456", 3080, 0, 1600, 1680),
            "E7": ("E7", 0, 0, 2440, 2640), "W1": ("W12", 0, 0, 1800, 2560), "W2": ("W12", 900, 0, 1800, 2560),
        },
    },
    108: {
        "maps": {"E123": (4680, 1760, 0), "E7": (2440, 2640, 0), "W12": (3600, 2680, 0), "S12": (2480, 1360, 0)},
        "halls": {
            "E1": ("E123", 3080, 0, 1600, 1760), "E2": ("E123", 1560, 0, 1640, 1760),
            "E3": ("E123", 0, 0, 1560, 1760), "E7": ("E7", 0, 0, 2440, 2560),
            "W1": ("W12", 0, 0, 1800, 2680), "W2": ("W12", 900, 0, 1800, 2680),
            "S1": ("S12", 0, 0, 1260, 1360), "S2": ("S12", 1260, 0, 1220, 1360),
        },
    },
}


def layout_differences(con, event, like):
    """How the catalog's maps and halls differ from those `like`'s points were read from."""
    expected = MAP_LAYOUTS[like]
    maps = {name: (w, h, rotate) for name, w, h, rotate in con.execute(
        "select filename, w2, h2, rotate from ComiketMapWC where comiketNo = ?", (event,))}
    halls = {hall_code(name): (map_name, x, y, w, h) for name, map_name, x, y, w, h in con.execute(
        """select a.name, m.filename, a.x2, a.y2, a.w2, a.h2 from ComiketAreaWC a
           join ComiketMapWC m on m.id = a.mapId and m.comiketNo = a.comiketNo
           where a.comiketNo = ? and a.allFilename != ''""", (event,))}
    differences = []
    for name, size in sorted(maps.items()):
        if name in expected["maps"] and expected["maps"][name] != size:
            differences.append(f"map {name} is {size}, C{like}'s was {expected['maps'][name]} (width, height, rotate)")
    for code, place in sorted(halls.items()):
        if code not in expected["halls"]:
            differences.append(f"hall {code} has no C{like} points")
        elif expected["halls"][code] != place:
            differences.append(f"hall {code} is at {place}, C{like}'s was at {expected['halls'][code]} (map, x, y, width, height)")
    return differences


def missing_region_tables(con, event, code, regions):
    """The blocks and spaces that a region names and this catalog's hall lacks."""
    spaces = {}
    for block, space in con.execute(
        """select b.name, l.spaceNo from ComiketLayoutWC l
           join ComiketBlockWC b on b.id = l.blockId and b.comiketNo = l.comiketNo
           join ComiketAreaWC a on a.id = l.hallId and a.comiketNo = l.comiketNo
           where l.comiketNo = ? and a.allFilename != ''""", (event,)):
        spaces.setdefault(block, set()).add(space)
    missing = []
    for region in regions:
        for block in region["blocks"]:
            low, high = region.get("spaces") or (None, None)
            present = spaces.get(block, set())
            if not present:
                missing.append(f"{code}: block {block}")
            elif low is not None and not {low, high} <= present:
                missing.append(f"{code}: {block}{low:02d}-{high:02d}")
    return missing


HALL_BUILDING = {code: (building, inset4f) for code, _, building, inset4f, _ in build_basemap.HALLS}

# Catalog area names use full-width digits: 東１ -> E1.
FULLWIDTH = str.maketrans("０１２３４５６７８", "012345678")
DIRECTION = {"東": "E", "西": "W", "南": "S"}


def hall_code(area_name):
    name = area_name.translate(FULLWIDTH)
    return DIRECTION.get(name[0], "?") + name[1:]


def fitted(points, building, inset4f):
    """Control points (label, map point, plan point) -> the registration fields."""
    map_points = [p[1] for p in points]
    lng_lats = [build_basemap.plan_to_lnglat(x, y, building, inset4f=inset4f) for _, _, (x, y) in points]
    lng_lats = [(round(lng, 7), round(lat, 7)) for lng, lat in lng_lats]
    fit = mapdata.fit_orthogonal(map_points, lng_lats)
    return {
        "controlPoints": [
            {"label": label, "map": list(mp), "lngLat": list(ll), "residualMeters": round(r, 3)}
            for (label, mp, _), ll, r in zip(points, lng_lats, fit["residualsMeters"])
        ],
        "transform": fit["transform"],
        "rmsMeters": round(fit["rmsMeters"], 3),
    }


def build(event, catalog_path, like=None):
    con = sqlite3.connect(f"file:{catalog_path}?mode=ro", uri=True)
    catalog_events = {row[0] for row in con.execute("select comiketNo from ComiketInfoWC")}
    if catalog_events != {event}:
        raise SystemExit(f"{catalog_path} is for C{sorted(catalog_events)}, not C{event}")
    corners, regions_by_hall = OFFICIAL_CORNERS.get(event), REGIONS.get(event, {})
    checked_on = CHECKED_ON
    if corners is None and like is not None:
        if like not in OFFICIAL_CORNERS:
            raise SystemExit(f"no control points for C{like} ({sorted(OFFICIAL_CORNERS)})")
        differences = layout_differences(con, event, like)
        if differences:
            raise SystemExit(f"C{event}'s maps are not drawn as C{like}'s, so its points do not apply: "
                             + "; ".join(differences)
                             + f". Read the corners from the C{event} maps (OFFICIAL_CORNERS[{event}]).")
        corners, regions_by_hall = OFFICIAL_CORNERS[like], REGIONS.get(like, {})
        checked_on = datetime.date.today().isoformat()
        missing = [m for code, regions in regions_by_hall.items() for m in missing_region_tables(con, event, code, regions)]
        if missing:
            raise SystemExit(f"C{like}'s regions name tables that C{event}'s catalog does not have: "
                             + ", ".join(missing) + f". Read the regions from the C{event} maps (REGIONS[{event}]).")
    if corners is None:
        raise SystemExit(f"no control points for C{event}: read them from its maps first, or take an earlier "
                         f"event's with --like ({sorted(OFFICIAL_CORNERS)})")
    areas = con.execute(
        "select id, name, mapId from ComiketAreaWC where comiketNo = ? and allFilename != '' order by id", (event,)
    ).fetchall()
    halls, missing = [], []
    for area_id, name, map_id in areas:
        code = hall_code(name)
        points = corners.get(code)
        if not points:
            missing.append(name)
            continue
        building, inset4f = HALL_BUILDING[code]
        entry = {"area": name, "areaId": area_id, "mapId": map_id, "hall": f"hall.{code.lower()}",
                 **fitted(points, building, inset4f), "checkedOn": checked_on}
        regions = [
            {"note": r["note"], "blocks": r["blocks"],
             **({"spaces": r["spaces"]} if r.get("spaces") else {}),
             **fitted(r["points"], building, inset4f)}
            for r in regions_by_hall.get(code, [])
        ]
        if regions:
            entry["regions"] = regions
        halls.append(entry)
    if not halls:
        raise SystemExit(f"no hall of {catalog_path} has control points")
    return {
        "schema": "cominavi.registration",
        "schemaVersion": 1,
        "comiketNo": event,
        "catalogSha256": mapdata.sha256_file(mapdata.Path(catalog_path)),
        "halls": halls,
    }, missing


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--event", type=int, required=True)
    ap.add_argument("--catalog", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--like", type=int, help="take this earlier event's control points and regions when the "
                                             "catalog draws its maps the same way")
    args = ap.parse_args()
    data, missing = build(args.event, args.catalog, like=args.like)
    with open(args.out, "w") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)
        f.write("\n")
    for hall in data["halls"]:
        regions = f", {len(hall['regions'])} region(s)" if hall.get("regions") else ""
        print(f"{hall['area']} -> {hall['hall']}: {len(hall['controlPoints'])} points, RMS {hall['rmsMeters']:.2f} m{regions}")
    if missing:
        print("not registered:", ", ".join(missing))


if __name__ == "__main__":
    main()
