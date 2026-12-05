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
"""

import argparse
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
def _east123(x0, x1, plan):
    px0, py0, px1, py1 = plan
    return [
        ("outer-side corner toward E3", (x0, 24), (px0, py0)),
        ("outer-side corner toward E1", (x1, 24), (px1, py0)),
        ("galleria-side corner toward E1", (x1, 1712), (px1, py1)),
        ("galleria-side corner toward E3", (x0, 1712), (px0, py1)),
    ]


def _west12():
    return [
        ("W1 outer corner", (0, 0), (562.25, 346.25)),
        ("W2 outer corner", (3600, 0), (675.75, 346.25)),
        ("W2 outer end", (3600, 2680), (675.75, 430.5)),
        ("W1 outer end", (0, 2680), (562.25, 430.5)),
    ]


# Read for C108 only: every event draws its own maps, so a new event needs its
# corners read again from its own images.
OFFICIAL_CORNERS = {108: {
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
    "E7": [
        ("square corner by the Link Space", (83.5, 39), (240.0, 563.5)),
        ("corner by the cut", (2415.5, 39), (160.5, 563.5)),
        ("corner at the Link Space", (83.5, 2595.5), (240.0, 484.5)),
        ("where the outer walls would meet beyond the cut", (2415.5, 2595.5), (160.5, 484.5)),
    ],
}}


# Halls whose official map is not to scale where tables meet a wall: no single
# affine puts every table inside the plan's walls (see the README). They stay
# out of the file until the owner decides how to register them;
# `--include-pending` writes them anyway, for a look in the map tool.
PENDING = {"E7", "W1", "W2"}

HALL_BUILDING = {code: (building, inset4f) for code, _, building, inset4f, _ in build_basemap.HALLS}

# Catalog area names use full-width digits: 東１ -> E1.
FULLWIDTH = str.maketrans("０１２３４５６７８", "012345678")
DIRECTION = {"東": "E", "西": "W", "南": "S"}


def hall_code(area_name):
    name = area_name.translate(FULLWIDTH)
    return DIRECTION.get(name[0], "?") + name[1:]


def build(event, catalog_path, include_pending=False):
    corners = OFFICIAL_CORNERS.get(event)
    if corners is None:
        raise SystemExit(f"no control points for C{event}: read them from its maps first ({sorted(OFFICIAL_CORNERS)})")
    con = sqlite3.connect(f"file:{catalog_path}?mode=ro", uri=True)
    catalog_events = {row[0] for row in con.execute("select comiketNo from ComiketInfoWC")}
    if catalog_events != {event}:
        raise SystemExit(f"{catalog_path} is for C{sorted(catalog_events)}, not C{event}")
    areas = con.execute(
        "select id, name, mapId from ComiketAreaWC where comiketNo = ? and allFilename != '' order by id", (event,)
    ).fetchall()
    halls, missing = [], []
    for area_id, name, map_id in areas:
        code = hall_code(name)
        points = corners.get(code)
        if not points or (code in PENDING and not include_pending):
            missing.append(name)
            continue
        building, inset4f = HALL_BUILDING[code]
        map_points = [p[1] for p in points]
        lng_lats = [build_basemap.plan_to_lnglat(x, y, building, inset4f=inset4f) for _, _, (x, y) in points]
        lng_lats = [(round(lng, 7), round(lat, 7)) for lng, lat in lng_lats]
        fit = mapdata.fit_affine(map_points, lng_lats)
        halls.append({
            "area": name,
            "areaId": area_id,
            "mapId": map_id,
            "hall": f"hall.{code.lower()}",
            "controlPoints": [
                {"label": label, "map": list(mp), "lngLat": list(ll), "residualMeters": round(r, 3)}
                for (label, mp, _), ll, r in zip(points, lng_lats, fit["residualsMeters"])
            ],
            "transform": fit["transform"],
            "rmsMeters": round(fit["rmsMeters"], 3),
            "checkedOn": CHECKED_ON,
        })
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
    ap.add_argument("--include-pending", action="store_true", help="also write the halls in PENDING")
    args = ap.parse_args()
    data, missing = build(args.event, args.catalog, args.include_pending)
    with open(args.out, "w") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)
        f.write("\n")
    for hall in data["halls"]:
        print(f"{hall['area']} -> {hall['hall']}: {len(hall['controlPoints'])} points, RMS {hall['rmsMeters']:.2f} m")
    if missing:
        print("not registered:", ", ".join(missing))


if __name__ == "__main__":
    main()
