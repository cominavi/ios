#!/usr/bin/env python3
"""Build ComiNavi/Resources/MapData/BigSight/base.geojson.

Every shape comes from one of two sources, and the source is written on the
feature:

- Building footprints are OpenStreetMap ways, checked against the GSI aerial
  photo (`measure_outlines.py` prints the offset of each edge).
- Halls and walkways are traced on Tokyo Big Sight's official campus plan
  (`Facility_all_df.pdf`, page 1 = 1F, page 2 = 2F, with the 4F insets on
  page 1) in PDF points of the rotated page. Each building has its own
  transform from plan points to the aerial photo, with no shear (a turn and
  one scale per plan axis; see `PLAN_TRANSFORMS`). The transforms map plan points to Web
  Mercator pixels at zoom 18, the GSI tile grid.

Usage:
  python3 build_basemap.py --osm osm.json --out ../../../ComiNavi/Resources/MapData/BigSight/base.geojson

`osm.json` is an Overpass API answer (`out body; >; out skel qt;`) that holds
the ways listed in `OSM_BUILDINGS`.
"""

import argparse
import json
import os
import math
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from name_translations import translated  # noqa: E402

CHECKED_ON = "2026-12-06"
PARTITIONS_CHECKED_ON = "2026-12-11"

PLAN_URL = "https://www.bigsight.jp/organizer/facilities/pdf/Facility_all_df.pdf"
AERIAL_URL = "https://maps.gsi.go.jp/development/ichiran.html#seamlessphoto"

ZOOM = 18

# Plan point (x, y) -> Web Mercator pixel at zoom 18:
#   px = a*x + b*y + c, py = d*x + e*y + f
# One transform per building, fitted by maximising the correlation of the
# plan's lines with the edges of the aerial photo. "*-4f" is the 4F inset of
# page 1, drawn on the plan displaced by (-227.63, -90.98) points (its leader
# lines).
#
# The transforms have no shear: the plan's x and y axes are at right angles on
# the ground, so the halls, drawn as rectangles on the plan, are rectangles on
# the map. Only the scales differ: the PDF is drawn about 7.5 % larger along
# its y axis than along its x axis (the photo puts the East building's long
# walls 258-263 m apart, 158.3 plan units: 1.64 m a unit, against 1.53 along
# x), while its circles are drawn round. A free affine fit took a 2.2° shear
# as well: the hall walls along the plan's x axis lay 2.2° off the walls of
# the OpenStreetMap footprints and the photo, which meet at right angles. The
# y axis of those fits agrees with both to 0.3°, so each transform keeps it,
# with both scales, and turns the x axis to a right angle with it about the
# middle of the building's features, where the fit was best held. The
# "east-new" fit (E7 and E8) also had its y axis 1.28° off its building's
# OpenStreetMap walls (123.63°, which the photo confirms to 1°), so it is
# turned by those 1.28° about the same point.
_TILE_ORIGIN = (232865 * 256, 103267 * 256)


def _orthogonal(rotation, scale_x, scale_y, plan_point, pixel):
    """Rotation (degrees, of the plan's x axis on the photo, clockwise as the
    photo's y runs down), pixels per plan unit along x and along y, and one
    plan point with its pixel on the photo (relative to `_TILE_ORIGIN`)."""
    t = math.radians(rotation)
    a, d = scale_x * math.cos(t), scale_x * math.sin(t)
    b, e = -scale_y * math.sin(t), scale_y * math.cos(t)
    (x, y), (px, py) = plan_point, pixel
    return (a, b, _TILE_ORIGIN[0] + px - a * x - b * y, d, e, _TILE_ORIGIN[1] + py - d * x - e * y)


PLAN_TRANSFORMS = {
    "east": _orthogonal(146.5844, 3.1432037, 3.3811689, (366.3, 476.45), (1156.24, 1007.36)),
    "east-new": _orthogonal(146.3755, 3.1432036, 3.3811689, (211.7, 496.12), (1529.82, 688.57)),
    "west": _orthogonal(146.3178, 3.1704621, 3.4038598, (624.37, 391.49), (622.83, 1668.15)),
    "conference": _orthogonal(146.3759, 3.1704621, 3.4038598, (610.0, 470.0), (514.50, 1421.61)),
    "south": _orthogonal(146.2980, 3.1704622, 3.4038599, (660.55, 338.1), (617.49, 1866.23)),
    # The 2F decks around the Conference Tower. The "conference" fit follows the
    # tower's roof, which the photo shows displaced from its footprint (the
    # tower is about 58 m tall); this one is fitted on page 2 to the deck
    # itself (its skylights and edges), which lies near the ground.
    # Use it for every point at or near the ground around the tower: on 1F the
    # roof fit is about 21 m off.
    "conference-2f": _orthogonal(146.2287, 3.1704620, 3.4038598, (617.4, 499.85), (462.53, 1386.81)),
}
INSET_4F_OFFSET = (227.63, 90.98)
# Page 2 (2F) is page 1 moved by (-3.4, -68.6) points (matched on the walls of
# every building); plan_to_lnglat adds this to a page 2 point to get page 1.
PAGE2_OFFSET = (3.4, 68.6)


def px_to_lnglat(px, py):
    n = 256 * 2**ZOOM
    lng = px / n * 360 - 180
    lat = math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * py / n))))
    return lng, lat


def plan_to_lnglat(x, y, building, page=1, inset4f=False):
    if page == 2:
        x, y = x + PAGE2_OFFSET[0], y + PAGE2_OFFSET[1]
    if inset4f:
        x, y = x + INSET_4F_OFFSET[0], y + INSET_4F_OFFSET[1]
    if isinstance(building, tuple):
        # Linear blend of two buildings' transforms along plan x, for a
        # feature that spans the gap between them (the bridge).
        (b0, x0), (b1, x1) = building
        w = min(1.0, max(0.0, (x - x0) / (x1 - x0)))
        t = [(1 - w) * u + w * v for u, v in zip(PLAN_TRANSFORMS[b0], PLAN_TRANSFORMS[b1])]
    else:
        t = PLAN_TRANSFORMS[building]
    a, b, c, d, e, f = t
    return px_to_lnglat(a * x + b * y + c, d * x + e * y + f)


def rect(x0, y0, x1, y1):
    return [(x0, y0), (x1, y0), (x1, y1), (x0, y1)]


def ring_area(ring):
    return sum(ring[i][0] * ring[i + 1][1] - ring[i + 1][0] * ring[i][1] for i in range(len(ring) - 1)) / 2


def close_ccw(coords):
    ring = [(round(x, 7), round(y, 7)) for x, y in coords]
    if ring[0] != ring[-1]:
        ring.append(ring[0])
    if ring_area(ring) < 0:
        ring.reverse()
    return [list(p) for p in ring]


def polygon(coords):
    return {"type": "Polygon", "coordinates": [close_ccw(coords)]}


def polygon_with_holes(outer, holes):
    rings = [close_ccw(outer)]
    for hole in holes:
        ring = close_ccw(hole)
        ring.reverse()  # RFC 7946: holes run clockwise
        rings.append(ring)
    return {"type": "Polygon", "coordinates": rings}


def point(lng, lat):
    return {"type": "Point", "coordinates": [round(lng, 7), round(lat, 7)]}


def plan_source(page, note):
    return {"kind": "official", "url": PLAN_URL, "page": page, "note": note}


def osm_source(way_id, note):
    return {"kind": "osm", "url": f"https://www.openstreetmap.org/way/{way_id}", "osm": f"way/{way_id}", "note": note}


def feature(geometry, **props):
    return {"type": "Feature", "geometry": geometry, "properties": props}


def centroid(ring):
    """Area centroid, computed in local metres: in raw degrees the shoelace
    terms nearly cancel and the result drifts by metres."""
    lng0, lat0 = ring[0]
    kx = math.cos(math.radians(lat0))
    pts = [((x - lng0) * kx, y - lat0) for x, y in ring]
    a = cx = cy = 0.0
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        k = x0 * y1 - x1 * y0
        a += k
        cx += (x0 + x1) * k
        cy += (y0 + y1) * k
    a /= 2
    return lng0 + cx / (6 * a) / kx, lat0 + cy / (6 * a)


# --- Buildings: OpenStreetMap ways -----------------------------------------

OSM_BUILDINGS = [
    ("building.east-new", "east", 577366022, {"ja": "東展示棟（東7・8ホール）", "en": "East Exhibition Halls (7–8)"}),
    ("building.west", "west", 154080995, {"ja": "西展示棟", "en": "West Exhibition Halls"}),
    ("building.south", "south", 740163677, {"ja": "南展示棟", "en": "South Exhibition Halls"}),
    ("building.conference", "conference", 154080988, {"ja": "会議棟", "en": "Conference Tower"}),
]

# Nodes of the footprints above that the GSI aerial photo puts elsewhere, moved
# by (east, north) metres. Only where the photo shows one clean edge along the
# whole wall, with nothing built against it (cominavi/cominavi#78, the
# per-edge review): the east side of E7/E8, along the road, lies 2.2-2.7 m
# outside OpenStreetMap's on its three segments (2.5 m, length-weighted), and
# the other sides agree within 1 m.
# Each shift keeps the node's position it was measured from: when an
# OpenStreetMap refresh moves the node, the build stops, so the edge is
# measured again rather than moved twice.
_E78_EAST = (2.499, 0.065)
OSM_NODE_SHIFTS = {
    577366022: {
        5535172612: ((139.7998895, 35.6320285), _E78_EAST),
        5535172620: ((139.7998655, 35.6327872), _E78_EAST),
        5535172609: ((139.7998568, 35.6330618), _E78_EAST),
        5535173228: ((139.7998165, 35.6343336), _E78_EAST),
    },
}


def _shifted(node, position, shift):
    measured, (east, north) = shift
    if tuple(position) != measured:
        sys.exit(f"OpenStreetMap node {node} moved from {measured} to {tuple(position)}: build with "
                 "--no-node-shifts, measure the edge against the aerial photo again (measure_outlines.py) "
                 "and update OSM_NODE_SHIFTS")
    lng, lat = position
    return lng + east / (111320.0 * math.cos(math.radians(lat))), lat + north / 110540.0


# --- Buildings: outer walls on the official plan ------------------------------
# The OpenStreetMap footprint of the East halls follows the hall roofs and
# leaves out the annexes along both long sides and at the ends, so the East
# building is traced on the plan (page 1, 1F): the outer walls of the annexes,
# without the loading-bay canopies and gas-meter boxes outside them. The
# OpenStreetMap footprint of the Conference Tower is the tower above the
# terminal; its low wing on 1F (rooms 101-104, the foyer, the Reception Hall)
# is traced on the plan too.
# (id, building, transform, levels, name, ring)
PLAN_BUILDINGS = [
    ("building.east", "east", "east", [1, 2, 4], {"ja": "東展示棟", "en": "East Exhibition Halls"},
     [(291.2, 397.3), (463.3, 397.3), (463.3, 401.3), (467.6, 401.3), (467.6, 405.2), (468.5, 405.2),
      (468.5, 458.5), (466.3, 458.5), (466.3, 480.3), (461.5, 480.3), (461.5, 489.0), (437.6, 489.0),
      (437.6, 549.2), (432.2, 549.2), (432.2, 555.6), (261.0, 555.6), (261.0, 548.7), (258.3, 548.7),
      (258.3, 465.3), (262.0, 465.3), (262.0, 459.7), (285.4, 459.7), (285.4, 406.0), (286.5, 406.0),
      (286.5, 401.0), (291.2, 401.0)]),
    ("building.conference-low-wing", "conference", "conference-2f", [1],
     {"ja": "会議棟 低層部（レセプションホール）", "en": "Conference Tower low wing (Reception Hall)"},
     [(555.0, 465.0), (612.0, 465.0), (612.0, 494.0), (591.0, 494.0), (591.0, 523.0), (557.0, 523.0),
      (557.0, 494.0), (555.0, 494.0)]),
]

# --- Halls: inner walls on the official plan --------------------------------
# (code, levels, building transform, inset4f, plan ring). The id is
# "hall.<code>"; the names come from HALL_NAMES and the code.
#
# E1-E3: the walls stand behind the columns. Between the column line (y 405.25,
# x 290.75 and 463.75) and the walls are open bays, where the official hall
# maps put the wall circles. The rooms between the bays are left out: the
# entrance blocks in the end walls, the lockers in the middle of each north
# side, and the blocks at the ends of the partitions. E4-E6 are still drawn to
# their column line.
_BAY_NORTH = 401.6
_BAY_ROOMS = {"E3": (314.95, 321.46), "E2": (373.95, 380.45), "E1": (432.92, 439.43)}


def _north_bays(x0, x1, code):
    """The north side of E1-E3, west to east: two bays, the lockers between them."""
    room0, room1 = _BAY_ROOMS[code]
    return [(x0, _BAY_NORTH), (room0, _BAY_NORTH), (room0, 405.25), (room1, 405.25), (room1, _BAY_NORTH),
            (x1, _BAY_NORTH)]


HALLS = [
    ("E1", [1], "east", False,
     [(406.68, 405.25), (409.35, 405.25), *_north_bays(409.35, 467.6, "E1"), (467.6, 406.05), (468.5, 406.05),
      (468.5, 429.9), (463.75, 429.9), (463.75, 435.54), (468.5, 435.54), (468.5, 458.5), (463.75, 458.5),
      (463.75, 460.0), (406.68, 460.0)]),
    ("E2", [1], "east", False,
     [(347.7, 405.25), (350.36, 405.25), *_north_bays(350.36, 404.03, "E2"), (404.03, 405.25), (406.68, 405.25),
      (406.68, 460.0), (347.7, 460.0)]),
    ("E3", [1], "east", False,
     [(286.62, 406.05), *_north_bays(286.62, 345.05, "E3"), (345.05, 405.25), (347.7, 405.25), (347.7, 460.0),
      (290.75, 460.0), (290.75, 459.17), (285.7, 459.17), (285.7, 435.54), (290.75, 435.54), (290.75, 429.9),
      (285.7, 429.9), (285.7, 406.05)]),
    ("E4", [1], "east", False, rect(377.2, 493.75, 434.25, 548.5)),
    ("E5", [1], "east", False, rect(318.2, 493.75, 377.2, 548.5)),
    ("E6", [1], "east", False, rect(261.25, 493.75, 318.2, 548.5)),
    ("E7", [1], "east-new", False,
     [(203.06, 484.5), (240.0, 484.5), (240.0, 563.5), (160.5, 563.5), (160.5, 552.6)]),
    ("E8", [1], "east-new", False, [(237.9, 428.75), (262.9, 428.75), (250.2, 467.0), (214.0, 467.0)]),
    ("W1", [1], "west", False,
     [(562.25, 346.25), (617.0, 346.25), (617.0, 371.5), (587.25, 371.5), (587.25, 430.5), (562.25, 430.5)]),
    ("W2", [1], "west", False,
     [(621.0, 346.25), (675.75, 346.25), (675.75, 430.5), (650.75, 430.5), (650.75, 371.5), (621.0, 371.5)]),
    ("W3", [4], "west", True, rect(330.0, 282.75, 363.5, 344.5)),
    ("W4", [4], "west", True,
     [(330.0, 251.75), (425.25, 251.75), (425.25, 285.0), (363.5, 285.0), (363.5, 282.75), (330.0, 282.75)]),
    ("S1", [1], "south", False, rect(637.0, 258.5, 677.5, 303.1)),
    ("S2", [1], "south", False, rect(637.0, 213.75, 677.5, 258.5)),
    ("S3", [4], "south", True, rect(409.5, 167.1, 450.0, 211.25)),
    ("S4", [4], "south", True, rect(409.5, 122.25, 450.0, 167.1)),
]

# Pairs of halls that a movable partition (可動間仕切り) divides: the edge the
# two rings share. Whether a Comiket opens one is in its registration
# (`openPartitions`), not here.
PARTITIONS = [("E1", "E2"), ("E2", "E3"), ("E4", "E5"), ("E5", "E6"), ("W3", "W4"), ("S1", "S2"), ("S3", "S4")]


def _partition_pillars(hall, north, south, middle, west, bar_west):
    """The fixed pieces on a partition line of E1-E6: the block at each end,
    which holds the panels, and the short wall across the middle."""
    return [
        (f"pillar.{hall}-north", [1], "east", False, rect(west, north, west + 2.62, north + 3.56), "Block at the north end"),
        (f"pillar.{hall}-middle", [1], "east", False, rect(bar_west, middle, bar_west + 4.15, middle + 0.69),
         "Short wall across the partition line"),
        (f"pillar.{hall}-south", [1], "east", False, rect(west, south, west + 2.62, south + 3.55), "Block at the south end"),
    ]


# Pieces that stay when a partition is open, read from the plan's line work.
# (id, levels, building transform, inset4f, plan ring, note)
PILLARS = [
    *_partition_pillars("e1-e2", 405.16, 456.5, 432.27, 405.37, 404.64),
    *_partition_pillars("e2-e3", 405.16, 456.5, 432.27, 346.4, 345.64),
    *_partition_pillars("e4-e5", 493.63, 544.96, 520.72, 375.9, 375.14),
    *_partition_pillars("e5-e6", 493.63, 544.96, 520.72, 316.92, 316.14),
    ("pillar.w3-w4-west", [4], "west", True, rect(330.82, 280.87, 333.39, 285.06), "Stair core at the west end"),
    ("pillar.w3-w4-east", [4], "west", True, rect(359.15, 280.87, 363.5, 285.0), "Block at the east end"),
]


def covered_on(partition, partitions):
    """The levels on which another partition lies within 2 m of this one, as
    S3|S4 over S1|S2: there the map draws that one's line only."""
    def ends(feature):
        # Metres, on a plane at the venue's latitude.
        return sorted((x * 111_320 * math.cos(math.radians(35.63)), y * 110_950)
                      for x, y in feature["geometry"]["coordinates"])

    return sorted({
        level for other in partitions
        if other is not partition and all(math.dist(a, b) < 2 for a, b in zip(ends(partition), ends(other)))
        for level in other["properties"]["levels"]})


def hall_walls(ring, shared):
    """A hall's ring without the edges in `shared`: the runs of wall between them."""
    edges = [(a, b) for a, b in zip(ring, ring[1:] + ring[:1])]
    open_at = [i for i, edge in enumerate(edges) if frozenset(edge) in shared]
    if not open_at:
        return [ring + ring[:1]]
    edges = edges[open_at[0] + 1:] + edges[:open_at[0]]
    runs, run = [], []
    for a, b in edges:
        if frozenset((a, b)) in shared:
            runs.append(run)
            run = []
        else:
            run = run or [a]
            run.append(b)
    return [r for r in [*runs, run] if r]


HALL_NAMES = {"E": ("東", "East"), "W": ("西", "West"), "S": ("南", "South")}

# --- Walkways traced on the aerial photo -----------------------------------
# Decks between buildings, where the campus plan is drawn several metres off
# the photo. Each is shown on the official plan (2F), which is named in the
# note. Rings are Web Mercator pixels at zoom 18 relative to tile
# (232865, 103267).
# --- Walkways on 4F: the 4F inset of page 1 -----------------------------------
# The inset is drawn apart from the buildings; INSET_4F_OFFSET puts it back
# over W1/W2 and S1/S2. (id, kind, levels, building transform, outer ring,
# holes, ja, en, note)
INSET_4F_WALKWAYS = [
    ("walkway.rooftop-exhibition-area", "plaza", [4], "west",
     [(425.25, 247.0), (440.0, 247.0), (440.0, 248.5), (451.0, 251.0), (451.0, 343.0), (420.0, 343.0),
      (413.0, 335.0), (405.0, 335.0), (405.0, 285.0), (425.25, 285.0)], [],
     "屋上展示場", "Rooftop Exhibition Area", "4F, open-air, east of W3/W4"),
    ("walkway.s34-corridor", "corridor", [4], "west",
     [(405.0, 224.0), (448.0, 224.0), (440.0, 233.0), (440.0, 250.0), (405.0, 250.0)], [],
     "南3・4ホール連絡通路", "Corridor to S3/S4", "4F, from the Rooftop Exhibition Area north to the South building"),
    ("walkway.south-4f-passage", "corridor", [4], "south",
     # The corridor ends at the crossed-out bay (y 220.5). The foot leaves it to the
     # west, runs above the core at the rooftop turn (its top corner is at
     # (450.5, 222.3)) and steps down to the corridor west of the core.
     [(457.2, 118.0), (461.3, 118.0), (461.3, 220.5), (457.2, 220.5), (457.2, 222.0), (448.0, 222.0),
      (448.0, 224.5), (446.0, 224.5), (446.0, 219.5), (457.2, 219.5)], [],
     "南展示棟4階通路", "South Halls 4F passage",
     "4F, outside the rooms and stair cores along the east side of S3 and S4, from the corridor to the "
     "Rooftop Exhibition Area"),
    ("walkway.s4-lobby-4f", "corridor", [4], "south",
     [(450.9, 141.0), (457.2, 141.0), (457.2, 146.1), (450.9, 146.1)], [rect(452.7, 141.9, 455.6, 145.4)],
     "南4ホール入口ロビー（4階）", "S4 entrance lobby, 4F",
     "The lobby around the stair core between the 4F passage and S4; doors on both sides"),
    ("walkway.s3-lobby-4f", "corridor", [4], "south",
     [(450.9, 188.6), (457.2, 188.6), (457.2, 193.0), (450.9, 193.0)], [rect(452.7, 189.4, 455.6, 192.4)],
     "南3ホール入口ロビー（4階）", "S3 entrance lobby, 4F",
     "The lobby around the stair core between the 4F passage and S3; doors on both sides"),
    ("walkway.west-atrium-4f", "atrium", [4], "west",
     [(363.5, 285.0), (407.0, 285.0), (407.0, 333.0), (363.5, 333.0)], [rect(377.5, 299.0, 404.0, 325.5)],
     "アトリウム（4階）", "Atrium, 4F", "4F gallery around the Atrium void, between W3, W4 and the Rooftop"),
]

# --- Toilets: the venue's per-building plans ------------------------------------
# Each building's plan (E_E_all, E_W_all, E_S_all) labels every toilet, with a
# leader line to the room. Each drawing (1F, and 4F for West and South) was
# registered to the campus plan by an affine fitted on the line drawings
# themselves (ECC); the points below are the leader ends in campus plan page 1
# coordinates (4F: the inset's). Men's and women's rooms less than 6 points
# apart are one point. The venue's wheelchair guide marks the toilet blocks
# that have a wheelchair-accessible restroom; each has an "A" point at the
# block. Ids are fixed: a new toilet takes the next free number.
# The building plans do not cover 2F or the Conference Tower. There, the
# venue's floor guide ("guide", an axonometric drawing) and the wheelchair
# guide show which toilet blocks have restrooms; the guide's marks were placed
# by an affine transform fitted on the OpenStreetMap shops of the same floor
# (residuals 5-13 m), and each point is in the toilet block that the campus
# plan draws nearest to that place (page 2 for 2F).
# (id, level, building transform, plane, point, M/W/MW or A, plan)
# plane: 1 or 2 (the page of the campus plan), or "4F" (the 4F inset of page 1)
BUILDING_PLANS = {
    "E_E_all": "https://www.bigsight.jp/organizer/facilities/pdf/E_E_all.pdf",
    "E_W_all": "https://www.bigsight.jp/organizer/facilities/pdf/E_W_all.pdf",
    "E_S_all": "https://www.bigsight.jp/organizer/facilities/pdf/E_S_all.pdf",
    "wheelchair": "https://www.bigsight.jp/english/visitor/services/pdf/wheelchair_e_facility.pdf",
    "guide": "https://www.bigsight.jp/download/pdf/bigsight_map_color_j.pdf",
}
TOILETS = [
    ("facility.toilet-east-1f-01", 1, "east", 1, (300.7, 399.8), "MW", "E_E_all"),
    ("facility.toilet-east-1f-02", 1, "east", 1, (334.4, 467.4), "M", "E_E_all"),
    ("facility.toilet-east-1f-03", 1, "east", 1, (272.3, 486.9), "M", "E_E_all"),
    ("facility.toilet-east-1f-04", 1, "east", 1, (342.7, 467.1), "W", "E_E_all"),
    ("facility.toilet-east-1f-05", 1, "east", 1, (397.7, 466.7), "MW", "E_E_all"),
    ("facility.toilet-east-1f-06", 1, "east", 1, (452.3, 466.7), "M", "E_E_all"),
    ("facility.toilet-east-1f-07", 1, "east", 1, (437.3, 481.8), "A", "E_E_all"),
    ("facility.toilet-east-1f-08", 1, "east", 1, (460.6, 466.2), "W", "E_E_all"),
    ("facility.toilet-east-1f-09", 1, "east", 1, (359.6, 399.8), "MW", "E_E_all"),
    ("facility.toilet-east-1f-10", 1, "east", 1, (418.6, 399.8), "MW", "E_E_all"),
    ("facility.toilet-east-1f-11", 1, "east", 1, (320.8, 551.8), "M", "E_E_all"),
    ("facility.toilet-east-1f-12", 1, "east", 1, (290.7, 555.2), "W", "E_E_all"),
    ("facility.toilet-east-1f-13", 1, "east", 1, (379.8, 551.8), "M", "E_E_all"),
    ("facility.toilet-east-1f-14", 1, "east", 1, (349.7, 555.2), "W", "E_E_all"),
    ("facility.toilet-east-1f-15", 1, "east", 1, (408.6, 555.3), "W", "E_E_all"),
    ("facility.toilet-east-1f-16", 1, "east", 1, (265.2, 485.7), "MW", "E_E_all"),
    ("facility.toilet-east-1f-17", 1, "east", 1, (474.6, 463.4), "MW", "E_E_all"),
    ("facility.toilet-east-1f-18", 1, "east", 1, (384.7, 485.7), "MW", "E_E_all"),
    ("facility.toilet-east-1f-19", 1, "east", 1, (325.7, 484.9), "MW", "E_E_all"),
    ("facility.toilet-east-1f-20", 1, "east", 1, (331.3, 486.2), "M", "E_E_all"),
    ("facility.toilet-east-1f-21", 1, "east", 1, (390.2, 485.9), "M", "E_E_all"),
    ("facility.toilet-east-1f-22", 1, "east-new", 1, (211.5, 470.5), "W", "E_E_all"),
    ("facility.toilet-east-1f-23", 1, "east-new", 1, (241.1, 470.0), "M", "E_E_all"),
    ("facility.toilet-east-1f-24", 1, "east-new", 1, (241.7, 541.0), "M", "E_E_all"),
    ("facility.toilet-east-1f-25", 1, "east-new", 1, (241.7, 552.4), "W", "E_E_all"),
    ("facility.toilet-east-1f-26", 1, "east-new", 1, (219.0, 460.2), "MW", "E_E_all"),
    ("facility.toilet-west-1f-01", 1, "west", 1, (584.8, 340.8), "W", "E_W_all"),
    ("facility.toilet-west-1f-02", 1, "west", 1, (593.5, 340.8), "M", "E_W_all"),
    ("facility.toilet-west-1f-03", 1, "west", 1, (652.8, 340.8), "W", "E_W_all"),
    ("facility.toilet-west-1f-04", 1, "west", 1, (644.0, 340.8), "M", "E_W_all"),
    ("facility.toilet-west-1f-05", 1, "west", 1, (679.3, 400.2), "M", "E_W_all"),
    ("facility.toilet-west-1f-06", 1, "west", 1, (679.5, 406.6), "W", "E_W_all"),
    ("facility.toilet-west-1f-07", 1, "west", 1, (557.9, 400.2), "M", "E_W_all"),
    ("facility.toilet-west-1f-08", 1, "west", 1, (558.4, 406.5), "W", "E_W_all"),
    ("facility.toilet-west-1f-09", 1, "west", 1, (598.0, 378.4), "M", "E_W_all"),
    ("facility.toilet-west-1f-10", 1, "west", 1, (594.3, 383.3), "W", "E_W_all"),
    ("facility.toilet-west-1f-11", 1, "west", 1, (639.9, 378.5), "M", "E_W_all"),
    ("facility.toilet-west-1f-12", 1, "west", 1, (643.6, 383.6), "W", "E_W_all"),
    ("facility.toilet-west-1f-13", 1, "west", 1, (604.0, 428.6), "MW", "E_W_all"),
    ("facility.toilet-west-4f-01", 4, "west", "4F", (329.9, 308.5), "M", "E_W_all"),
    ("facility.toilet-west-4f-02", 4, "west", "4F", (329.6, 316.3), "W", "E_W_all"),
    ("facility.toilet-west-4f-03", 4, "west", "4F", (361.2, 249.9), "W", "E_W_all"),
    ("facility.toilet-west-4f-04", 4, "west", "4F", (390.7, 249.9), "M", "E_W_all"),
    ("facility.toilet-south-1f-01", 1, "south", 1, (631.7, 222.8), "MW", "E_S_all"),
    ("facility.toilet-south-1f-02", 1, "south", 1, (631.7, 270.2), "MW", "E_S_all"),
    ("facility.toilet-south-4f-01", 4, "south", "4F", (404.5, 130.2), "M", "E_S_all"),
    ("facility.toilet-south-4f-02", 4, "south", "4F", (404.5, 155.9), "W", "E_S_all"),
    ("facility.toilet-south-4f-03", 4, "south", "4F", (454.9, 176.5), "MW", "E_S_all"),
    ("facility.toilet-south-4f-04", 4, "south", "4F", (454.9, 129.0), "MW", "E_S_all"),
    ("facility.toilet-south-4f-05", 4, "south", "4F", (404.4, 176.2), "M", "E_S_all"),
    ("facility.toilet-south-4f-06", 4, "south", "4F", (404.4, 203.1), "W", "E_S_all"),
    ("facility.toilet-west-4f-05", 4, "west", "4F", (368.0, 286.8), "M", "E_W_all"),
    ("facility.toilet-west-4f-06", 4, "west", "4F", (365.3, 292.4), "W", "E_W_all"),
    # East 1F: the wheelchair guide's East page marks an accessible restroom at
    # these toilet blocks too. Each point is about 2 pt (3-5 m) from the block's
    # standard toilet point. The block at the Galleria's end by E4 is -07.
    ("facility.toilet-east-1f-27", 1, "east-new", 1, (213.5, 470.5), "A", "wheelchair"),
    ("facility.toilet-east-1f-28", 1, "east-new", 1, (243.1, 470.0), "A", "wheelchair"),
    ("facility.toilet-east-1f-29", 1, "east", 1, (274.3, 486.9), "A", "wheelchair"),
    ("facility.toilet-east-1f-30", 1, "east", 1, (328.5, 485.6), "A", "wheelchair"),
    ("facility.toilet-east-1f-31", 1, "east", 1, (336.9, 467.3), "A", "wheelchair"),
    ("facility.toilet-east-1f-32", 1, "east", 1, (399.7, 466.7), "A", "wheelchair"),
    ("facility.toilet-west-1f-14", 1, "west", 1, (596.2, 380.9), "A", "wheelchair"),
    ("facility.toilet-west-4f-07", 4, "west", "4F", (366.7, 289.6), "A", "wheelchair"),
    ("facility.toilet-south-4f-07", 4, "south", "4F", (454.2, 136.0), "A", "wheelchair"),
    ("facility.toilet-south-4f-08", 4, "south", "4F", (454.2, 183.2), "A", "wheelchair"),
    ("facility.toilet-south-4f-09", 4, "south", "4F", (444.3, 220.8), "A", "wheelchair"),

    # 2F: the East Galleria. The wheelchair guide marks the blocks at both ends.
    ("facility.toilet-east-2f-01", 2, "east", 2, (267.0, 422.0), "MW", "guide"),
    ("facility.toilet-east-2f-02", 2, "east", 2, (263.5, 422.0), "A", "wheelchair"),
    ("facility.toilet-east-2f-03", 2, "east", 2, (334.0, 394.0), "MW", "guide"),
    ("facility.toilet-east-2f-04", 2, "east", 2, (326.5, 422.5), "MW", "guide"),
    ("facility.toilet-east-2f-05", 2, "east", 2, (393.0, 394.0), "MW", "guide"),
    ("facility.toilet-east-2f-06", 2, "east", 2, (386.5, 422.5), "MW", "guide"),
    ("facility.toilet-east-2f-07", 2, "east", 2, (455.5, 395.5), "MW", "guide"),
    ("facility.toilet-east-2f-08", 2, "east", 2, (449.5, 395.5), "A", "wheelchair"),
    # 2F: the Entrance Hall (north side) and the Event Plaza (by the 7-Eleven).
    ("facility.toilet-entrance-hall-2f-01", 2, "conference-2f", 2, (549.0, 394.0), "MW", "guide"),
    ("facility.toilet-entrance-hall-2f-02", 2, "conference-2f", 2, (545.0, 393.5), "A", "wheelchair"),
    ("facility.toilet-event-plaza-2f-01", 2, "conference-2f", 2, (668.5, 422.0), "MW", "guide"),
    ("facility.toilet-event-plaza-2f-02", 2, "conference-2f", 2, (665.5, 423.0), "A", "guide"),
    # 2F: the South Halls concourse, behind the Lawson, and the block on the
    # east corridor north of the S1 entrance lobby (the wheelchair guide's two
    # South 2F marks).
    ("facility.toilet-south-2f-01", 2, "south", 2, (658.5, 236.5), "MW", "guide"),
    ("facility.toilet-south-2f-02", 2, "south", 2, (662.5, 236.5), "A", "guide"),
    ("facility.toilet-south-2f-03", 2, "south", 2, (678.0, 181.5), "MW", "wheelchair"),
    ("facility.toilet-south-2f-04", 2, "south", 2, (678.0, 186.0), "A", "wheelchair"),
    # 1F: the Conference Tower, west of rooms 101-102 and by rooms 103-104.
    ("facility.toilet-conference-1f-01", 1, "conference-2f", 1, (559.5, 482.0), "MW", "guide"),
    ("facility.toilet-conference-1f-02", 1, "conference-2f", 1, (561.5, 485.5), "A", "wheelchair"),
    ("facility.toilet-conference-1f-03", 1, "conference-2f", 1, (605.5, 475.5), "MW", "guide"),
    ("facility.toilet-conference-1f-04", 1, "conference-2f", 1, (605.5, 479.5), "A", "wheelchair"),
]
TOILET_NAMES = {
    "M": ("トイレ（男性用）", "Restrooms (men)"), "W": ("トイレ（女性用）", "Restrooms (women)"),
    "MW": ("トイレ（男性用・女性用）", "Restrooms (men and women)"), "A": ("多目的トイレ", "Accessible restroom"),
}
# The rooms of a toilet point, as `toilet` (the map draws them as its icon,
# not as its name: cominavi/cominavi#104 item W1.7). A toilet whose plan does
# not say has none.
TOILET_ROOMS = {"M": "men", "W": "women", "MW": "both"}

# --- Walkways and ways up from OpenStreetMap ----------------------------------
# Both appear on the campus plan (2F) and the visitor guide; OpenStreetMap
# draws them where the photo shows them.
OSM_WALKWAYS = [
    ("walkway.yagura-bridge", "bridge", [2], 541645572, "やぐら橋", "Yagura Bridge",
     "Pedestrian bridge (layer 2) from the station side to the Entrance Plaza"),
]
# Street-level footways from OpenStreetMap (osm-paths.json): the paths between
# the stations, the parking and the halls. Each is a line walkway (kind "path")
# on 1F, outside the site envelope; paths that share a node join. The parts were
# chosen along the C109 event layer's 1F routes: the segments within 8 m of a
# route, the shortest footway path between a route's vertices where it is at
# most 1.3 times the route, and the shortest links that join the rest into one
# network. (way id, first node, last node): the part of the way between the two
# nodes, or the whole way for None.
OSM_PATHS = [
    (181086814, None, None),
    (181086819, None, None),
    (350217583, 12886280103, 1823552149),
    (350217584, 4681396350, 12886280102),
    (381682016, None, None),
    (381863117, 3850485925, 3850485873),
    (381863118, 3850485907, 3850485899),
    (381863123, 3850485931, 3850485910),
    (381863124, 10233155615, 3850485899),
    (381863127, None, None),
    (381863135, 3850485904, 4681396350),
    (381863136, 3850485896, 3850485873),
    (381863138, 10244568104, 10298621116),
    (381863140, 3848447088, 3850485917),
    (381863142, 3850485932, 6091119641),
    (381863145, None, None),
    (381863151, None, None),
    (381908099, None, None),
    (381908104, 1915336786, 1915336623),
    (381908108, 3851094748, 10223708498),
    (381908110, 3851094722, 1915336786),
    (381908114, None, None),
    (381908115, 3851094729, 1915336809),
    (381908117, None, None),
    (382148698, None, None),
    (382148699, None, None),
    (382148702, None, None),
    (438228289, None, None),
    (438228290, 4359605804, 4359605803),
    (438228295, None, None),
    (474126924, None, None),
    (474126925, None, None),
    (474126942, 1823552015, 4513586906),
    (577567023, 5536580320, 3850485897),
    (577567032, 3850485897, 5536580199),
    (671297896, None, None),
    (682459908, None, None),
    (682459909, None, None),
    (682459924, 13009129333, 3179749248),
    (682459936, 3179749235, 3179749239),
    (1119628994, 3850485902, 10240390874),
    (1119892566, None, None),
    (1120352628, 4359605802, 4359605803),
    (1120579604, 10249036326, 10249036321),
    (1120579619, 10301958194, 3851094724),
    (1123373664, 3850485899, 10233155616),
    (1126234412, None, None),
    (1126234413, None, None),
    (1126234414, None, None),
    (1126234415, None, None),
    (1126234416, None, None),
    (1126234417, None, None),
    (1126234418, 10298621112, 3179749250),
    (1126234419, 10298621113, 10298621117),
    (1126234420, 10298621119, 10298621115),
    (1126234421, None, None),
    (1126633885, None, None),
    (1126633891, None, None),
    (1126633892, None, None),
    (1126633894, 3179749246, 3179749256),
    (1126633895, None, None),
    (1126701009, None, None),
    (1265766812, 11757702249, 11757702247),
]
# On-site outdoor paths on 1F (cominavi/cominavi#104 W5.7): neutral walkways
# that say the ground is there; whether a way is open on the day is for the
# visitor to see. They run around the East halls, E7 and E8, along the East
# parking lot (the C109 East waiting lines) and to the C109 East entrance.
# The garden north of the Conference Tower has none (research R2).
# (id, points, ja, en, note, OpenStreetMap way of the source). A point is:
#   ("plan", x, y)       traced on the campus plan, page 1, "east" transform;
#   ("node", id)         an OpenStreetMap node of osm-paths.json;
#   ("way", id, a, b)    the part of an osm-paths.json way from node a to b;
#   ("aerial", lon, lat) traced on the GSI aerial photo.
# Paths join where they share a point, and join the street paths at their
# OpenStreetMap nodes, so check.py finds one network.
_APRON_E8_CORNER = ("plan", 292.0, 391.25)  # the corner of E3 by E8
_APRON_E4_CORNER = ("plan", 456.25, 537.5)  # the corner of E4 by the road
SITE_PATHS = [
    ("walkway.path-east-apron-north",
     [_APRON_E8_CORNER, ("plan", 475.0, 391.25), ("plan", 480.0, 395.0)],
     "東展示棟 北側通路", "Walk north of the East Halls",
     "1F, outdoors along the north wall of E1-E3: the apron between the halls' loading bays and the curb of the "
     "ring road, from the corner by E8 to the corner by E1", None),
    ("walkway.path-east-apron-west",
     [("plan", 480.0, 395.0), ("plan", 480.5, 445.0), ("plan", 472.5, 477.5), ("plan", 461.25, 512.5),
      _APRON_E4_CORNER, ("node", 3850485896)],
     "東展示棟 西側通路", "Walk west of the East Halls",
     "1F, outdoors along the end walls of E1 and E4, past E1's outdoor stairs, between the halls and the curb "
     "of the ring road, to the sidewalk by the walkway from the Connecting Bridge (OSM node 3850485896)", None),
    ("walkway.path-east-ring-e7-e8",
     [_APRON_E8_CORNER, ("way", 200603762, 2105732063, 5535173224)],
     "東7・東8ホール 西側通路", "Walk between the East Halls and E7-E8",
     "1F, the ring road around the East halls between E1-E6 and E7-E8: from the corner of E3 by E8, past the "
     "Galleria's end, to the road north of E7", 200603762),
    ("walkway.path-east-ring-north",
     [("way", 200603762, 5535173224, 2105732079), _APRON_E4_CORNER],
     "東4〜6ホール 外側通路", "Walk outside E4-E6",
     "1F, the ring road along the outer wall of E4-E6, beside the road, to the corner of E4", 200603762),
    ("walkway.path-east-e7-north",
     [("way", 543054547, 5535173224, 2310532828), ("node", 5765576530)],
     "東7ホール 北側通路", "Walk north of E7",
     "1F, the driveway along the outer wall of E7, beside the road, to the north end of the East parking lot",
     543054547),
    ("walkway.path-east-parking-west",
     [("node", 5536580320), ("node", 5765576530), ("way", 608585335, 5765576530, 2310532825),
      ("way", 577366023, 2310532825, 2310532823), ("node", 2406521394), _APRON_E8_CORNER],
     "東駐車場 西側通路", "Walk along the East parking lot",
     "1F, the driveway between E7-E8 and the East parking lot (the C109 East waiting lines), from the sidewalk "
     "at the road (OSM node 5536580320), past the forecourt south of E8, to the corner of E3 by E8", 577366023),
    ("walkway.path-east-entrance",
     [("node", 5765576530), ("way", 222078267, 5765576530, 2310532830), ("aerial", 139.80078, 35.63479)],
     "東駐車場 北側通路", "Walk across the north of the East parking lot",
     "1F, from the north end of the lot's west driveway along the north aisle of the lot to the C109 East "
     "entrance; the aisle is traced on the GSI aerial photo", 222078267),
]

PATH_NAMES = {
    "sidewalk": ("歩道", "Sidewalk"), "crossing": ("横断歩道", "Pedestrian crossing"), None: ("歩行者通路", "Footway"),
}
PATH_NAMES_EN = {"センタープロムナード": "Center Promenade", "イーストプロムナード": "East Promenade"}
# A way up is a point at the middle of its flight; `levels` are the floors it joins.
# --- Ways up: official plan ---------------------------------------------------
# Each point is the plan's own label: "UP" on page 1 at the foot of a flight,
# "DWON" on page 2 at its head, "EV" at an elevator. A galleria point is the
# midpoint of its two labels. At each Galleria void the plan draws broad
# treaded stairs at one end and narrow escalator lanes at the other. Points are in the coordinates of the page cited.
# (id, kind, levels, page, building transform, point, ja, en, note)
PLAN_VERTICALS = [
    ("vertical.east-galleria-stairs-01", "stairs", [1, 2], 1, "east", (283.0, 472.8),
     "ガレリア階段", "Galleria stairs", "Broad stairs between the Galleria 1F and 2F at one end of a void"),
    ("vertical.east-galleria-escalator-01", "escalator", [1, 2], 1, "east", (299.6, 472.8),
     "ガレリアエスカレーター", "Galleria escalators", "Escalators between the Galleria 1F and 2F at one end of a void, opposite the stairs"),
    ("vertical.east-galleria-stairs-02", "stairs", [1, 2], 1, "east", (308.2, 480.7),
     "ガレリア階段", "Galleria stairs", "Broad stairs between the Galleria 1F and 2F at one end of a void"),
    ("vertical.east-galleria-escalator-02", "escalator", [1, 2], 1, "east", (326.1, 480.7),
     "ガレリアエスカレーター", "Galleria escalators", "Escalators between the Galleria 1F and 2F at one end of a void, opposite the stairs"),
    ("vertical.east-galleria-stairs-03", "stairs", [1, 2], 1, "east", (339.9, 472.8),
     "ガレリア階段", "Galleria stairs", "Broad stairs between the Galleria 1F and 2F at one end of a void"),
    ("vertical.east-galleria-escalator-03", "escalator", [1, 2], 1, "east", (355.7, 472.8),
     "ガレリアエスカレーター", "Galleria escalators", "Escalators between the Galleria 1F and 2F at one end of a void, opposite the stairs"),
    ("vertical.east-galleria-stairs-04", "stairs", [1, 2], 1, "east", (369.1, 480.7),
     "ガレリア階段", "Galleria stairs", "Broad stairs between the Galleria 1F and 2F at one end of a void"),
    ("vertical.east-galleria-escalator-04", "escalator", [1, 2], 1, "east", (385.1, 480.7),
     "ガレリアエスカレーター", "Galleria escalators", "Escalators between the Galleria 1F and 2F at one end of a void, opposite the stairs"),
    ("vertical.east-galleria-stairs-05", "stairs", [1, 2], 1, "east", (398.8, 472.8),
     "ガレリア階段", "Galleria stairs", "Broad stairs between the Galleria 1F and 2F at one end of a void"),
    ("vertical.east-galleria-escalator-05", "escalator", [1, 2], 1, "east", (414.7, 472.8),
     "ガレリアエスカレーター", "Galleria escalators", "Escalators between the Galleria 1F and 2F at one end of a void, opposite the stairs"),
    ("vertical.east-galleria-escalator-06", "escalator", [1, 2], 1, "east", (433.2, 480.7),
     "ガレリアエスカレーター", "Galleria escalators", "A bank of escalators between the Galleria 1F and 2F at its east end"),
    ("vertical.east-galleria-escalator-07", "escalator", [1, 2], 1, "east", (444.4, 472.8),
     "ガレリアエスカレーター", "Galleria escalators", "A bank of escalators between the Galleria 1F and 2F at its east end"),
    # The plan's elevator symbol (a car in a shaft, its door marked) at the same
    # place on page 1 and page 2. The venue's wheelchair guide (WHEELCHAIR_GUIDE_URL,
    # page 2) marks the same four in the Galleria on both floors: by E3's west
    # end and the stair core east of it, by E4's west end, and at E4's east end
    # on the way to the East Hall underground parking.
    ("vertical.east-galleria-elevator-e3-west", "elevator", [1, 2], 1, "east", (287.8, 462.8),
     "ガレリアエレベーター（東3西側）", "Galleria elevator (by E3, west)",
     "In the room row on E3's side of the Galleria, near its west end, off a lobby between the rooms; "
     "page 2 and the wheelchair guide draw it at the same place"),
    ("vertical.east-galleria-elevator-e3", "elevator", [1, 2], 1, "east", (330.7, 468.1),
     "ガレリアエレベーター（東3）", "Galleria elevator (by E3)",
     "In the room row on E3's side of the Galleria, east of E3's stair core; page 2 draws the shaft at the same place"),
    ("vertical.east-galleria-elevator-e4", "elevator", [1, 2], 1, "east", (394.1, 485.6),
     "ガレリアエレベーター（東4）", "Galleria elevator (by E4)",
     "In the room row on E4-E6's side of the Galleria, by E4's west end; page 2 draws the shaft at the same place"),
    ("vertical.east-parking-elevator", "elevator", [1, 2], 1, "east", (437.1, 490.7),
     "東駐車場方面エレベーター", "Elevator toward the East Hall underground parking",
     "South of the Galleria at E4's east end, beside the stairs, off a lobby behind the toilet block; "
     "page 2 and the wheelchair guide draw it at the same place"),
    ("vertical.s1-entrance-escalators", "escalator", [1, 2], 2, "south", (674.6, 202.3),
     "南1ホール入口エスカレーター", "S1 entrance escalators",
     "From the South Halls 2F passage down into S1, near its corner by S2: an up and a down lane "
     "(S1's plan: 出入口（2階）, ES)"),
    ("vertical.s1-entrance-stairs", "stairs", [1, 2], 2, "south", (677.3, 202.4),
     "南1ホール入口階段", "S1 entrance stairs", "Beside the S1 entrance escalators (S1's plan: DN)"),
    ("vertical.s2-entrance-escalators", "escalator", [1, 2], 2, "south", (674.9, 155.5),
     "南2ホール入口エスカレーター", "S2 entrance escalators",
     "From the South Halls 2F passage down into S2, at its far corner: an up and a down lane "
     "(S2's plan: 出入口（2階）, ES)"),
    ("vertical.s2-entrance-stairs", "stairs", [1, 2], 2, "south", (677.3, 155.0),
     "南2ホール入口階段", "S2 entrance stairs", "Beside the S2 entrance escalators (S2's plan: DN)"),
    ("vertical.atrium-escalator", "escalator", [1, 4], 1, "west", (630.6, 406.8),
     "アトリウムエスカレーター", "Atrium escalator", "In the Atrium void, 1F to 4F"),
    ("vertical.atrium-elevator", "elevator", [1, 2, 4], 1, "west", (595.2, 422.8),
     "アトリウムエレベーター", "Atrium elevator",
     "Southwest of the Atrium, beside the Atrium south stairs; page 2 and the 4F inset draw the shaft at the same place"),
    ("vertical.atrium-south-stairs", "stairs", [1, 2], 1, "west", (603.9, 421.7),
     "アトリウム南階段", "Atrium south stairs", "Southwest corner of the Atrium, up to the South Concourse"),
    ("vertical.atrium-south-escalator", "escalator", [1, 2], 1, "west", (608.5, 421.0),
     "アトリウム南エスカレーター", "Atrium south escalator", "Beside the Atrium south stairs, up to the South Concourse"),
    ("vertical.passage-stairs-west-halls", "stairs", [1, 2], 1, "west", (684.2, 351.3),
     "2階通路階段（西展示棟）", "2F passage stairs by the West Halls",
     "From the South Halls 2F passage, along W2, down to the waterside road (1F)"),
    ("vertical.passage-stairs-event-plaza", "stairs", [1, 2], 1, "west", (680.6, 447.0),
     "2階通路階段（イベントプラザ側）", "2F passage stairs by the Event Plaza",
     "From the South Halls 2F passage, near the Event Plaza, down to the waterside road (1F)"),
    ("vertical.passage-elevator-event-plaza", "elevator", [1, 2], 1, "west", (684.1, 447.2),
     "2階通路エレベーター（イベントプラザ側）", "2F passage elevator by the Event Plaza",
     "Beside the 2F passage stairs by the Event Plaza"),
    ("vertical.entrance-plaza-escalator", "escalator", [1, 2], 1, "conference-2f", (597.5, 500.5),
     "エントランスプラザエスカレーター", "Entrance Plaza escalator", "From the Entrance Plaza down to 1F"),
    ("vertical.entrance-hall-elevators", "elevator", [1, 2], 2, "conference-2f", (598.5, 422.7),
     "会議棟エレベーター", "Conference Tower elevators", "East end of the Entrance Hall; they go on up the tower"),
    ("vertical.entrance-hall-bridge-stairs", "stairs", [1, 2], 1, "conference-2f", (530.5, 487.0),
     "エントランスホール階段", "Entrance Hall stairs", "End of the Entrance Hall where the walkway from the Connecting Bridge arrives"),
    ("vertical.entrance-hall-bridge-elevator", "elevator", [1, 2], 2, "conference-2f", (528.0, 423.7),
     "エントランスホールエレベーター", "Entrance Hall elevator", "Beside the Entrance Hall stairs"),
]

# (id, kind, levels, way, landings, ja, en, note): the point is the middle of
# the way. `landings` maps a level to the way's node at that floor: the Yagura
# Bridge north stairs are 31 m long, so the middle is 15 m from either end.
OSM_VERTICALS = [
    ("vertical.yagura-bridge-north-stairs", "stairs", [1, 2], 438228292, {1: 4359605797, 2: 4359605810},
     "やぐら橋北側階段", "Yagura Bridge north stairs",
     "Stairs from the East Promenade (1F) up to the north end of Yagura Bridge (2F); "
     "the escalator beside them is way 181086815"),
]

AERIAL_WALKWAYS = [
    ("walkway.connecting-bridge", "bridge", [2],
     [(709.0, 1113.5), (913.0, 1112.5), (913.0, 1165.5), (709.0, 1166.5)],
     "連絡ブリッジ", "Connecting Bridge",
     "Roofed deck over the road; on the official campus plan, 2F (Facility_all_df.pdf, page 2)"),
    ("walkway.bridge-to-entrance-hall", "corridor", [2],
     [(702.0, 1102.0), (719.0, 1102.0), (695.0, 1282.0), (677.5, 1282.0)],
     "連絡ブリッジ", "Connecting Bridge",
     "Covered walkway from the bridge to the Entrance Hall; on the official campus plan, 2F (page 2)"),
]

# --- Walkways: official plan --------------------------------------------------
# The East halls' doors on the Galleria (E1-E3 north, E4-E6 south): on the
# Galleria's edges. Each hall's outline is its exhibition floor; its anteroom
# lies between the floor and the doors, about 9 m deep.
_EAST_NORTH_DOORS, _EAST_SOUTH_DOORS = 465.3, 487.5
_EAST_NORTH_FLOOR, _EAST_SOUTH_FLOOR = 460.0, 493.75


# Each East hall's two anterooms, read from page 1: the plan puts a stair core
# in the middle of the hall's wall on the Galleria and an anteroom on each side
# of it, between the rooms. (x0, x1, x of the door swings in its outer wall)
EAST_ANTEROOMS = {
    "e1": ((424.0, 432.5, 426.5), (438.5, 448.0, 446.5)),
    "e2": ((360.0, 372.0, 366.7), (382.0, 390.0, 387.5)),
    "e3": ((306.3, 316.0, 308.0), (322.0, 330.8, 329.8)),
    "e4": ((395.0, 402.0, 397.0), (411.0, 418.5, 416.0)),
    "e5": ((336.0, 344.0, 337.5), (353.0, 360.0, 358.0)),
    "e6": ((274.0, 281.5, 277.0), (294.5, 300.5, 299.0)),
}


def _east_rows(doors_or_floor):
    """(hall, bank number, x0, x1, door x, y) for each East anteroom; y is the
    Galleria edge ("doors") or the floor wall ("floor") on the hall's side."""
    for hall, banks in EAST_ANTEROOMS.items():
        north = hall in ("e1", "e2", "e3")
        y = {("doors", True): _EAST_NORTH_DOORS, ("doors", False): _EAST_SOUTH_DOORS,
             ("floor", True): _EAST_NORTH_FLOOR, ("floor", False): _EAST_SOUTH_FLOOR}[(doors_or_floor, north)]
        for n, (x0, x1, door) in enumerate(banks, 1):
            yield hall, n, x0, x1, door, y


# The Galleria's 1F concourse, from the room fronts on its north side (y 470.0)
# to those on its south side (y 483.3). The rooms between (toilets, offices,
# stairs) are not the walkway: the concourse reaches the doors only through a
# bay in front of each bank of doors, 3 units wide, between the rooms. On the
# south side, the accessible toilet's room east of the E4 stair stands out to
# y 480.4.
_GALLERIA_NORTH, _GALLERIA_SOUTH = 470.0, 483.3
_GALLERIA_X = (258.0, 466.0)
_GALLERIA_BAY = 1.5
_GALLERIA_SOUTH_ROOMS = [(436.1, 439.4, 480.4)]


def _galleria_1f():
    """The 1F Galleria ring: the concourse with its bays, clockwise from its
    north-west corner (plan y grows south)."""
    x0, x1 = _GALLERIA_X
    north = sorted(door for hall, _, _, _, door, _ in _east_rows("doors") if hall in ("e1", "e2", "e3"))
    south = sorted((door for hall, _, _, _, door, _ in _east_rows("doors") if hall not in ("e1", "e2", "e3")),
                   reverse=True)
    ring = [(x0, _GALLERIA_NORTH)]
    for door in north:
        a, b = door - _GALLERIA_BAY, door + _GALLERIA_BAY
        ring += [(a, _GALLERIA_NORTH), (a, _EAST_NORTH_DOORS), (b, _EAST_NORTH_DOORS), (b, _GALLERIA_NORTH)]
    ring += [(x1, _GALLERIA_NORTH), (x1, _GALLERIA_SOUTH)]
    notches = [(door + _GALLERIA_BAY, door - _GALLERIA_BAY, _EAST_SOUTH_DOORS) for door in south]
    notches += [(b, a, y) for a, b, y in _GALLERIA_SOUTH_ROOMS]
    for b, a, y in sorted(notches, reverse=True):
        ring += [(b, _GALLERIA_SOUTH), (b, y), (a, y), (a, _GALLERIA_SOUTH)]
    ring.append((x0, _GALLERIA_SOUTH))
    return ring


# --- Other facilities ----------------------------------------------------------
# The kinds that visitors look for besides toilets. The venue's floor guide
# (FLOOR_GUIDE_URL, an axonometric drawing, not to scale) says what is where;
# a position comes from OpenStreetMap where it has the place, else from a plan.
FLOOR_GUIDE_URL = "https://www.bigsight.jp/download/pdf/bigsight_map_color_j.pdf"
SMOKING_PLAN_URL = "https://www.bigsight.jp/organizer/download/pdf/E_facilities_manual.pdf"

# (id, kind, level, OpenStreetMap element in osm-facilities.json, ja, en, note)
OSM_FACILITIES = [
    ("facility.store-lawson-entrance-hall", "convenienceStore", 2, "node/3182181561",
     "ローソン エントランス店", "Lawson (Entrance Hall)", "The floor guide's B, Entrance Hall 2F"),
    ("facility.store-familymart-galleria", "convenienceStore", 2, "node/3850713028",
     "ファミリーマート", "FamilyMart (Galleria)", "The floor guide's C, East Galleria 2F"),
    ("facility.store-lawson-south", "convenienceStore", 2, "node/13420629544",
     "ローソン 南棟店", "Lawson (South Halls)", "The floor guide's D, South Halls 2F"),
    ("facility.store-seven-eleven", "convenienceStore", 2, "node/1957897420",
     "セブン-イレブン", "7-Eleven", "The floor guide's A, by the Event Plaza (2F)"),
    ("facility.food-tullys", "food", 2, "node/3182178661",
     "タリーズコーヒー", "Tully's Coffee", "The floor guide's 2, by the Event Plaza (2F)"),
    ("facility.food-pronto", "food", 2, "node/3182185161",
     "プロント", "PRONTO", "The floor guide's 4, Entrance Hall 2F"),
    ("facility.food-eat-it", "food", 1, "way/438222275",
     "フードコート&ビアー Eat iT!", "Eat iT! (food court)",
     "The floor guide's 3, south of the Conference Tower (1F); the way's centre"),
    ("facility.food-mermaid", "food", 1, "node/3850713050",
     "カフェテリア マーメイド", "Cafeteria Mermaid", "The floor guide's 5, North Concourse restaurants (1F)"),
    ("facility.food-starbucks", "food", 1, "node/3850713037",
     "スターバックス コーヒー", "Starbucks Coffee", "The floor guide's 7, North Concourse restaurants (1F)"),
    ("facility.food-matsumotoro", "food", 1, "node/3850714281",
     "日比谷 松本楼", "Hibiya Matsumotoro", "The floor guide's 9, North Concourse restaurants (1F)"),
    ("facility.food-tokyo-bay-kitchen", "food", 2, "node/5015860117",
     "東京ベイキッチン", "Tokyo Bay Kitchen", "The floor guide's 10, East Galleria 2F"),
    ("facility.food-royal-cafeteria", "food", 2, "node/3850714260",
     "ロイヤルキャフェテリア", "Royal Cafeteria", "The floor guide's 11, East Galleria 2F"),
    ("facility.food-genchan", "food", 2, "node/5015860114",
     "築地食堂 源ちゃん", "Tsukiji Shokudo Genchan", "The floor guide's 12, East Galleria 2F"),
    ("facility.atm-entrance-hall", "atm", 2, "node/3182191663",
     "ATM", "ATM", "The floor guide's G, Entrance Hall 2F"),
    ("facility.information-entrance-hall", "information", 2, "node/5015860104",
     "総合案内所", "Information", "The floor guide's information mark, Entrance Hall 2F"),
    ("facility.station-tokyo-big-sight", "station", 2, "node/3349961080",
     "東京ビッグサイト駅（ゆりかもめ）", "Tokyo Big Sight Station (Yurikamome)",
     "Elevated; the deck from the Entrance Plaza (2F) leads to it"),
    ("facility.station-kokusai-tenjijo", "station", 1, "node/6214783969",
     "国際展示場駅（りんかい線）", "Kokusai-tenjijo Station (Rinkai Line)", "Underground; entrances at street level"),
    # The International Map's route from Ariake (U12) to the East Entry starts
    # here; without the station the route began at an unexplained point
    # (cominavi/cominavi#104 item W1.2).
    ("facility.station-ariake", "station", 1, "node/3349961077",
     "有明駅（ゆりかもめ）", "Ariake Station (Yurikamome)",
     "Elevated; its east steps and escalator lead down to the sidewalk toward the East halls (1F)"),
    # The garden south of the Reception Hall: the floor guide's and the wheelchair
    # guide's outdoor restroom. OpenStreetMap has two toilets there.
    ("facility.toilet-garden", "toilet", 1, "node/3850712996",
     "トイレ（庭園）", "Restrooms (garden)", "The floor guide's outdoor restroom in the garden (1F)"),
    ("facility.toilet-garden-accessible", "accessibleToilet", 1, "node/3850713024",
     "多目的トイレ（庭園）", "Accessible restroom (garden)",
     "The wheelchair guide's accessible restroom in the garden (1F); OpenStreetMap tags it wheelchair=yes"),
]

# Places that OpenStreetMap does not have: a point on the campus plan, read
# from where a venue document draws the place among plan features (toilets,
# lifts, stairs, hall corners). About +-10 m.
# (id, kind, level, building transform, plane, (x, y), ja, en, url of the source, note)
PLAN_FACILITIES = [
    ("facility.first-aid-east", "firstAid", 1, "east", 1, (425.0, 489.3), "救護室", "First aid room (East)",
     FLOOR_GUIDE_URL, "The floor guide's first-aid mark: East Galleria 1F at E4's end. The Comiket 107 catalog "
     "notes' East Halls map (p13) draws it in the row of rooms between the Galleria and E4, about four fifths of "
     "E4's width from E5: the plan's room at x 418-432 beside the Galleria stair"),
    # 3 m further from the toilet block than the guide's mark, which is less
    # exact: at the hall's zoom the two icons touched (cominavi/cominavi#110 g3).
    ("facility.first-aid-west", "firstAid", 1, "west", 1, (590.5, 387.5), "救護室", "First aid room (West)",
     FLOOR_GUIDE_URL, "The floor guide's first-aid mark: West Atrium 1F, by the toilet block at its corner by W1"),
    ("facility.information-galleria", "information", 2, "east", 2, (450.0, 408.0),
     "東展示棟 案内所（催事により開設）", "Information (East Halls; open for some events)",
     FLOOR_GUIDE_URL, "The floor guide's information mark and the wheelchair guide's East Information Desk: the "
     "Galleria's end by the bridge to the Entrance Hall (2F)"),
    # Diagram 13 of the venue's facilities manual (page 19, "Designated Smoking
    # Areas") is the campus plan at a smaller scale; each floor's panel is
    # registered to the plan (OpenCV ECC, correlation 0.29-0.48).
    ("facility.smoking-galleria-e3-end", "smoking", 2, "east", 2, (266.7, 395.6), "喫煙所",
     "Smoking area (Galleria, E3 end)", SMOKING_PLAN_URL, "Diagram 13, page 19, 2F: the Galleria's end by E3 and E6"),
    ("facility.smoking-galleria-bridge-end", "smoking", 2, "east", 2, (457.0, 398.1), "喫煙所",
     "Smoking area (Galleria, Connecting Bridge end)", SMOKING_PLAN_URL,
     "Diagram 13, page 19, 2F: the Galleria's end by E1 and E4, beside the Connecting Bridge"),
    ("facility.smoking-bridge", "smoking", 2, (("east", 457.0), ("conference-2f", 526.0)), 2, (494.0, 467.7),
     "喫煙所", "Smoking area (walkway to the Entrance Hall)",
     SMOKING_PLAN_URL, "Diagram 13, page 19, 2F: beside the covered walkway from the Connecting Bridge to the "
     "Entrance Hall"),
    ("facility.smoking-east-link-space", "smoking", 1, "east", 1, (264.4, 462.3), "喫煙所", "Smoking area (East, by E8)",
     SMOKING_PLAN_URL, "Diagram 13, page 19, 1F: outside, between E8 and E3, at the Galleria's end by E3"),
    ("facility.smoking-west-atrium", "smoking", 1, "west", 1, (656.1, 442.9), "喫煙所", "Smoking area (West Atrium)",
     SMOKING_PLAN_URL, "Diagram 13, page 19, 1F: outside, south-east of the Atrium"),
    ("facility.smoking-conference", "smoking", 1, "conference-2f", 1, (594.2, 498.9), "喫煙所",
     "Smoking area (Conference Tower)", SMOKING_PLAN_URL, "Diagram 13, page 19, 1F: by the Conference Tower"),
    ("facility.smoking-rooftop", "smoking", 4, "west", "4F", (421.0, 310.0), "喫煙所", "Smoking area (Rooftop)",
     SMOKING_PLAN_URL, "Diagram 13, page 19, 4F: on the Rooftop Exhibition Area, east of the Atrium void"),
]

# Places that neither OpenStreetMap nor a plan shows: the floor guide's mark,
# placed by an affine transform from the guide to longitude and latitude fitted
# on the OpenStreetMap shops drawn on the same floor (residuals 1-17 m).
# (id, kind, level, (lng, lat), ja, en, note)
GUIDE_FACILITIES = [
    ("facility.luggage-entrance-hall", "luggage", 2, (139.794775, 35.6300391),
     "ビジター&ビジネスセンター（荷物一時預かり・宅配便）", "Visitor & Business Center (luggage storage, parcel delivery)",
     "The floor guide's F, Entrance Hall 2F; fitted on its shops B, 4, G and 2"),
    ("facility.food-daikichi", "food", 1, (139.7950138, 35.6310584),
     "うどんとおむすび 大吉", "Udon & Omusubi Daikichi",
     "The floor guide's 8, North Concourse restaurants (1F); fitted on its shops 5, 7 and 9"),
    ("facility.food-cc-curry", "food", 2, (139.7981695, 35.6322301),
     "カレーショップ C&C ダイニング", "C&C Curry Shop Dining",
     "The floor guide's 13, East Galleria 2F; fitted on its shops C, 10, 11 and 12"),
]

# The Galleria's 2F voids over the 1F concourse, from the crossed boxes on page 2
# (each box's diagonals span the void): five pairs, one each side of the 2F
# walk along the middle, and one void of the pair at E2's stair core. The
# stairs and escalators go down through a void's end. Not walkable.
GALLERIA_2F_VOIDS = [
    rect(273.9, 400.8, 297.3, 406.0), rect(273.9, 410.6, 297.3, 418.4),
    rect(303.3, 398.1, 326.7, 406.1), rect(303.3, 410.5, 326.7, 414.7),
    rect(332.7, 410.5, 356.2, 418.4),
    rect(362.2, 398.1, 385.6, 406.1), rect(362.2, 410.5, 385.6, 414.7),
    rect(391.7, 401.8, 415.1, 406.1), rect(391.7, 410.4, 415.1, 418.4),
    rect(421.1, 398.2, 444.4, 406.1), rect(421.1, 410.4, 434.2, 418.3),
]
WALKWAY_HOLES = {"walkway.east-galleria-2f": GALLERIA_2F_VOIDS}
WHEELCHAIR_GUIDE_URL = "https://www.bigsight.jp/english/visitor/services/pdf/wheelchair_e_facility.pdf"

# (id, kind, levels, page, building transform, ring, ja, en, note)
WALKWAYS = [
    ("walkway.east-galleria-1f", "galleria", [1], 1, "east",
     _galleria_1f(), "ガレリア", "Galleria",
     "East Galleria, 1F concourse between the room rows, with a bay to each bank of hall doors"),
    ("walkway.east-galleria-2f", "galleria", [2], 2, "east",
     # At the east end the walk takes in the lobby west of the doors to the
     # Entrance Hall, in front of the parking elevator (x 435-441).
     [(262.0, 396.5), (456.0, 396.5), (457.0, 410.0), (450.0, 423.5), (441.0, 423.5), (441.0, 422.4),
      (435.0, 422.4), (435.0, 418.5), (262.0, 418.5)],
     "ガレリア", "Galleria", "East Galleria, 2F walkway, without the voids over the 1F concourse"),
    ("walkway.east-e3-west-lift-lobby-1f", "corridor", [1], 1, "east",
     rect(283.0, 465.3, 291.3, 470.0), "ガレリアエレベーターホール（東3西側）", "Galleria elevator lobby (by E3, west)",
     "1F, between the rooms on E3's side of the Galleria, from the concourse to the elevator's door"),
    ("walkway.east-parking-lift-lobby-1f", "corridor", [1], 1, "east",
     # The corridor between the toilet block and E4's wall, then the lobby in
     # front of the elevator's door; the room west of the toilets (the refuse
     # room) and the escalators stay out.
     [(439.4, 483.3), (441.1, 483.3), (441.1, 489.6), (434.7, 489.6), (434.7, 487.0), (439.4, 487.0)],
     "東駐車場方面エレベーターホール", "Lobby to the East Hall underground parking",
     "1F, from the Galleria along the east side of the toilet block to the parking elevator and the stairs "
     "beside it"),
    ("walkway.entrance-hall", "corridor", [2], 2, "conference-2f",
     rect(526.0, 392.0, 597.0, 424.5), "エントランスホール", "Entrance Hall", "2F"),
    ("walkway.entrance-plaza", "plaza", [2], 2, "conference-2f",
     rect(584.0, 421.0, 647.0, 483.0), "エントランスプラザ", "Entrance Plaza",
     "2F deck with the four skylights; the bus terminal east of it is 1F"),
    ("walkway.event-plaza", "plaza", [2], 2, "conference-2f",
     rect(630.0, 396.5, 672.0, 423.0), "イベントプラザ", "Event Plaza",
     "2F, east of the Entrance Plaza; the passage from South 2F ends here"),
    ("walkway.south-concourse", "corridor", [2], 2, "conference-2f",
     [(564.0, 394.0), (600.0, 357.0), (612.0, 357.0), (586.0, 394.0)], "南コンコース", "South Concourse",
     "2F, from the Entrance Hall north-east to the West Atrium's south side"),
    ("walkway.s1-entrance-lobby-2f", "corridor", [2], 2, "south",
     [(674.3, 192.6), (680.9, 192.6), (680.9, 199.5), (676.4, 199.5), (676.4, 200.2), (674.3, 200.2)],
     "南1ホール入口ロビー（2階）", "S1 entrance lobby, 2F",
     "Between the South Halls 2F passage and the top of the S1 entrance escalators and stairs"),
    ("walkway.s2-entrance-lobby-2f", "corridor", [2], 2, "south",
     [(673.5, 146.3), (680.8, 146.3), (680.8, 152.7), (673.5, 152.7)],
     "南2ホール入口ロビー（2階）", "S2 entrance lobby, 2F",
     "Between the South Halls 2F passage and the top of the S2 entrance escalators and stairs"),
    ("walkway.south-2f-passage", "corridor", [2], 2, "south",
     # West edge: the wall of the South building (x 681) as far as its corner (y 246.5).
     [(681.0, 137.0), (686.0, 137.0), (686.0, 255.0), (683.5, 262.0), (683.0, 402.0), (669.0, 402.0),
      (669.0, 396.5), (675.5, 396.5), (675.5, 262.0), (678.0, 255.0), (678.0, 246.5), (681.0, 246.5)],
     "南展示棟2階連絡通路", "South Halls 2F passage",
     "2F, from the Event Plaza north along the east side of the South building to its far end"),
    ("walkway.u11-deck", "deck", [2], 2, "conference-2f",
     [(643.5, 470.5), (648.5, 466.0), (681.0, 499.5), (702.0, 499.5), (702.0, 505.0), (676.0, 505.5)],
     "東京ビッグサイト駅連絡デッキ", "Deck to Tokyo Big Sight Station (U11)",
     "2F, from the Entrance Plaza south-east to the U11 gates"),
    ("walkway.west-atrium-1f", "atrium", [1], 1, "west",
     rect(587.25, 371.5, 650.75, 430.5), "アトリウム", "Atrium", "West Atrium, 1F"),
    ("walkway.conference-east-forecourt-1f", "plaza", [1], 1, "conference-2f",
     [(591.5, 493.5), (600.0, 493.5), (600.0, 502.0), (597.0, 504.5), (594.5, 507.0), (593.5, 510.0),
      (593.5, 525.0), (591.5, 525.0)],
     "会議棟1階 東側前庭", "Conference Tower 1F east forecourt",
     "1F, outdoors between the Reception Hall's east wall and the curb of the bus lane (x 593.5 south of "
     "y 510): the foot of the Entrance "
     "Plaza escalator; the door in the south wall of the elevator lobby opens on it"),
    ("walkway.entrance-hall-bridge-lobby-1f", "corridor", [1], 1, "conference-2f",
     [(530.0, 484.5), (536.5, 484.5), (536.5, 487.5), (539.5, 487.5), (539.5, 476.0), (554.5, 476.0),
      (554.5, 491.3), (536.5, 491.3), (536.5, 488.5), (530.0, 488.5)],
     "エントランスホール連絡橋 1階ロビー", "Entrance Hall bridge 1F lobby",
     "1F, the open part of the building west of the Conference Tower's low wing: the lobby where the "
     "Entrance Hall bridge stairs and elevator come down, and the hall east of it up to the wall at "
     "y 491.3; the rooms beside the lobby and the covered walk along the row of columns are left out"),
    ("walkway.entrance-hall-bridge-corridor-1f", "corridor", [1], 1, "conference-2f",
     [(532.5, 491.3), (554.5, 491.3), (554.5, 493.2), (532.5, 493.2)],
     "エントランスホール連絡橋 1階 通路", "Entrance Hall bridge 1F corridor",
     "1F, the corridor between the walls at y 491.3 and y 493.2: the bridge elevator's doors open on its "
     "west end, and it runs to the low wing's west wall; a doorway near x 546 leads out to the walk along "
     "the row of columns, which is not drawn"),
    ("walkway.west-halls-waterside-1f", "plaza", [1], 1, "west", rect(680.5, 335.0, 691.5, 468.0),
     "西展示棟 東側歩道（1階）", "Waterside walk by the West Halls, 1F",
     "1F, between the east wall of W1/W2 and the road, under the South Halls 2F passage: the feet of the "
     "passage stairs and elevator; the sidewalk along the road (OSM 381863142) meets it at the Event Plaza end"),
    ("walkway.conference-foyer-1f", "corridor", [1], 1, "conference-2f",
     [(564.0, 477.0), (598.0, 477.0), (598.0, 482.5), (608.0, 482.5), (608.0, 488.0), (601.0, 488.0),
      (601.0, 493.5), (592.5, 493.5), (592.5, 483.5), (586.0, 483.5), (586.0, 489.3), (564.0, 489.3)],
     "会議棟1階ホワイエ", "Conference Tower 1F foyer",
     "1F, between rooms 101-104 and the Reception Hall, from the west toilet block to the lobby in front "
     "of the tower's elevator doors (they open west, at x 601); the stairwell in the foyer and the toilet block north of the lobby "
     "are left out; under the Entrance Hall"),
    ("walkway.link-space", "plaza", [1], 1, "east-new",
     [(210.0, 467.0), (244.0, 467.0), (244.0, 469.0), (260.0, 469.0), (260.0, 484.0), (244.0, 484.0),
      (244.0, 484.5), (210.0, 484.5)],
     "リンクスペース", "Link Space", "1F, between E7 and E8, with the passage east to the Galleria"),
    # Each East hall's two anterooms: from a bank of doors on the Galleria to
    # the exhibition floor.
    *[(f"walkway.{hall}-anteroom-{n}", "corridor", [1], 1, "east",
       rect(x0, min(y, y_floor), x1, max(y, y_floor)),
       f"{HALL_NAMES['E'][0]}{hall[1]}ホール前室", f"E{hall[1]} anteroom",
       f"1F, between E{hall[1]}'s doors on the Galleria and its floor, bank {n} of 2")
      for (hall, n, x0, x1, _, y), (*_, y_floor) in zip(_east_rows("doors"), _east_rows("floor"))],
]

# --- Doorways: official plan ---------------------------------------------------
# A point where a hall opens on a walkway. On E1-E6 it is each bank of doors,
# on the Galleria's edge; elsewhere the middle of the shared wall, which stands
# for the doors along it. (id, kind, connects, levels, building transform, plane: 1 or 2 for the page or "4F" for the 4F inset, point, note)
PLAN_DOORWAYS = [
    *[(f"doorway.{hall}-galleria-{n}", "door", (f"walkway.{hall}-anteroom-{n}", "walkway.east-galleria-1f"), [1],
       "east", 1, (door, y), f"{hall.upper()}'s doors on the Galleria, bank {n} of 2")
      for hall, n, _, _, door, y in _east_rows("doors")],
    *[(f"doorway.{hall}-anteroom-{n}", "opening", (f"hall.{hall}", f"walkway.{hall}-anteroom-{n}"), [1],
       "east", 1, ((x0 + x1) / 2, y), f"From {hall.upper()}'s anteroom {n} onto its floor")
      for hall, n, x0, x1, _, y in _east_rows("floor")],
    ("doorway.e7-link-space", "opening", ("hall.e7", "walkway.link-space"), [1], "east-new", 1,
     (225.0, 484.5), "E7's wall on the Link Space"),
    ("doorway.e8-link-space", "opening", ("hall.e8", "walkway.link-space"), [1], "east-new", 1,
     (230.0, 467.0), "E8's wall on the Link Space"),
    ("doorway.w1-atrium", "door", ("hall.w1", "walkway.west-atrium-1f"), [1], "west", 1,
     (587.25, 401.0), "W1's wall on the Atrium"),
    ("doorway.w2-atrium", "door", ("hall.w2", "walkway.west-atrium-1f"), [1], "west", 1,
     (650.75, 401.0), "W2's wall on the Atrium"),
    ("doorway.w3-atrium-4f", "door", ("hall.w3", "walkway.west-atrium-4f"), [4], "west", "4F",
     (363.5, 309.0), "W3's wall on the 4F Atrium gallery"),
    ("doorway.w4-atrium-4f", "door", ("hall.w4", "walkway.west-atrium-4f"), [4], "west", "4F",
     (385.0, 285.0), "W4's wall on the 4F Atrium gallery"),
    ("doorway.s1-entrance-2f", "door", ("walkway.s1-entrance-lobby-2f", "walkway.south-2f-passage"), [2], "south", 2,
     (680.9, 193.6), "The door from the 2F passage into the S1 entrance lobby"),
    ("doorway.s2-entrance-2f", "door", ("walkway.s2-entrance-lobby-2f", "walkway.south-2f-passage"), [2], "south", 2,
     (680.8, 147.2), "The door from the 2F passage into the S2 entrance lobby"),
    ("doorway.s3-lobby-4f", "door", ("hall.s3", "walkway.s3-lobby-4f"), [4], "south", "4F",
     (450.6, 190.9), "S3's entrance from its 4F lobby (the wheelchair guide, South 4F, marks it)"),
    ("doorway.s3-lobby-passage-4f", "door", ("walkway.s3-lobby-4f", "walkway.south-4f-passage"), [4], "south", "4F",
     (457.2, 190.9), "The door between the S3 lobby and the 4F passage"),
    ("doorway.s4-lobby-4f", "door", ("hall.s4", "walkway.s4-lobby-4f"), [4], "south", "4F",
     (450.6, 143.4), "S4's entrance from its 4F lobby (the wheelchair guide, South 4F, marks it)"),
    ("doorway.s4-lobby-passage-4f", "door", ("walkway.s4-lobby-4f", "walkway.south-4f-passage"), [4], "south", "4F",
     (457.2, 143.4), "The door between the S4 lobby and the 4F passage"),
    ("doorway.w4-rooftop", "shutter", ("hall.w4", "walkway.rooftop-exhibition-area"), [4], "west", "4F",
     (425.25, 268.0), "W4's wall on the Rooftop Exhibition Area"),
]


def load_osm(path):
    data = json.load(open(path))
    nodes = {e["id"]: (e["lon"], e["lat"]) for e in data["elements"] if e["type"] == "node"}
    ways = {e["id"]: e for e in data["elements"] if e["type"] == "way"}
    return nodes, ways


def build(osm_path, paths_path, node_shifts=True):
    nodes, ways = load_osm(osm_path)
    path_nodes, path_ways = load_osm(paths_path)
    features = []

    building_rings = []
    walkway_rings = []
    hall_rings = []
    for fid, kind, way_id, name in OSM_BUILDINGS:
        way = ways[way_id]
        shifts = OSM_NODE_SHIFTS.get(way_id, {}) if node_shifts else {}
        ring = [_shifted(n, nodes[n], shifts[n]) if n in shifts else nodes[n] for n in way["nodes"]]
        building_rings.append(ring)
        features.append(feature(
            polygon(ring), id=fid, **{"class": "building"}, building=kind, levels=[1, 2, 4], name=name,
            source=osm_source(way_id, "Footprint checked against the GSI aerial photo"),
            checkedOn=CHECKED_ON))

    for fid, kind, transform, levels, name, ring in PLAN_BUILDINGS:
        lnglat = [plan_to_lnglat(x, y, transform) for x, y in ring]
        building_rings.append(lnglat)
        features.append(feature(
            polygon(lnglat), id=fid, **{"class": "building"}, building=kind, levels=levels, name=name,
            source=plan_source(1, f"Outer walls on 1F; placed on the aerial photo by the {transform} transform"),
            checkedOn=CHECKED_ON))

    labels = []
    for code, levels, building, inset4f, ring in HALLS:
        ja, en = HALL_NAMES[code[0]]
        name = {"ja": f"{ja}{code[1:]}ホール", "en": f"{en} Hall {code[1:]}"}
        page_note = "4F inset of page 1" if inset4f else "1F"
        lnglat = [plan_to_lnglat(x, y, building, inset4f=inset4f) for x, y in ring]
        hid = f"hall.{code.lower()}"
        hall_rings.append(lnglat)
        features.append(feature(
            polygon(lnglat), id=hid, **{"class": "hall"}, hall=code, levels=levels, name=name,
            source=plan_source(1, f"Inner walls, {page_note}; placed on the aerial photo by the {building} transform"),
            checkedOn=CHECKED_ON))
        cx, cy = centroid(close_ccw(lnglat))
        labels.append(feature(
            point(cx, cy), id=f"label.hall-{code.lower()}", **{"class": "label"}, labelFor=hid, levels=levels,
            name=name, source=plan_source(1, "Centre of the hall"), checkedOn=CHECKED_ON))

    halls = {code: (levels, building, inset4f, ring) for code, levels, building, inset4f, ring in HALLS}
    to_line = lambda points, building, inset4f: {  # noqa: E731
        "type": "LineString",
        "coordinates": [[round(c, 7) for c in plan_to_lnglat(x, y, building, inset4f=inset4f)] for x, y in points]}
    shared = {}
    for first, second in PARTITIONS:
        levels, building, inset4f, ring = halls[first]
        edges = [frozenset(e) for e in zip(ring, ring[1:] + ring[:1])]
        other = halls[second][3]
        common = [e for e in edges if e in {frozenset(o) for o in zip(other, other[1:] + other[:1])}]
        assert len(common) == 1 and halls[second][:3] == halls[first][:3], (first, second)
        shared[first, second] = common[0]
        pair = f"{first.lower()}-{second.lower()}"
        features.append(feature(
            to_line(sorted(common[0]), building, inset4f), id=f"partition.{pair}", **{"class": "partition"},
            halls=[f"hall.{first.lower()}", f"hall.{second.lower()}"], levels=levels,
            source=plan_source(1, "Movable partition" + ("; 4F inset of page 1" if inset4f else "")),
            checkedOn=PARTITIONS_CHECKED_ON))
    partitions = [f for f in features if f["properties"]["class"] == "partition"]
    for partition in partitions:
        partition["properties"]["coveredOn"] = covered_on(partition, partitions)
    for code, (levels, building, inset4f, ring) in halls.items():
        runs = hall_walls(ring, {edge for pair, edge in shared.items() if code in pair})
        for index, run in enumerate(runs, 1):
            features.append(feature(
                to_line(run, building, inset4f), id=f"wall.{code.lower()}-{index}", **{"class": "wall"},
                hall=f"hall.{code.lower()}", levels=levels,
                source=plan_source(1, "The hall's walls, without its movable partitions"
                                   + ("; 4F inset of page 1" if inset4f else "")),
                checkedOn=PARTITIONS_CHECKED_ON))
    for fid, levels, building, inset4f, ring, note in PILLARS:
        features.append(feature(
            polygon([plan_to_lnglat(x, y, building, inset4f=inset4f) for x, y in ring]), id=fid,
            **{"class": "pillar"}, levels=levels,
            source=plan_source(1, note + " of the partition" + ("; 4F inset of page 1" if inset4f else "")),
            checkedOn=PARTITIONS_CHECKED_ON))

    for fid, kind, levels, page, building, ring, ja, en, note in WALKWAYS:
        lnglat = [plan_to_lnglat(x, y, building, page=page) for x, y in ring]
        walkway_rings.append(lnglat)
        holes = [[plan_to_lnglat(x, y, building, page=page) for x, y in hole] for hole in WALKWAY_HOLES.get(fid, [])]
        features.append(feature(
            polygon_with_holes(lnglat, holes), id=fid, **{"class": "walkway"}, kind=kind, levels=levels,
            name={"ja": ja, "en": en}, source=plan_source(page, note), checkedOn=CHECKED_ON))

    for fid, kind, levels, ring, ja, en, note in AERIAL_WALKWAYS:
        lnglat = [px_to_lnglat(x + _TILE_ORIGIN[0], y + _TILE_ORIGIN[1]) for x, y in ring]
        walkway_rings.append(lnglat)
        features.append(feature(
            polygon(lnglat), id=fid, **{"class": "walkway"}, kind=kind, levels=levels,
            name={"ja": ja, "en": en}, source={"kind": "aerial", "url": AERIAL_URL, "note": note},
            checkedOn=CHECKED_ON))

    for fid, kind, connects, levels, building, plane, (x, y), note in PLAN_DOORWAYS:
        # plane: 1 or 2 (the page), or "4F" (the 4F inset of page 1)
        inset4f, page = plane == "4F", 1 if plane == "4F" else plane
        page_note = f"{note}; 4F inset of page 1" if inset4f else note
        features.append(feature(
            point(*plan_to_lnglat(x, y, building, page=page, inset4f=inset4f)), id=fid, **{"class": "doorway"},
            kind=kind, connects=list(connects), levels=levels, source=plan_source(page, page_note),
            checkedOn=CHECKED_ON))

    for fid, kind, levels, building, outer, holes, ja, en, note in INSET_4F_WALKWAYS:
        to_ll = lambda ring: [plan_to_lnglat(x, y, building, inset4f=True) for x, y in ring]  # noqa: E731
        walkway_rings.append(to_ll(outer))
        features.append(feature(
            polygon_with_holes(to_ll(outer), [to_ll(h) for h in holes]), id=fid, **{"class": "walkway"},
            kind=kind, levels=levels, name={"ja": ja, "en": en},
            source=plan_source(1, f"{note}; 4F inset of page 1, placed by the {building} transform"),
            checkedOn=CHECKED_ON))

    for fid, kind, levels, way_id, ja, en, note in OSM_WALKWAYS:
        lnglat = [nodes[n] for n in ways[way_id]["nodes"]]
        walkway_rings.append(lnglat)
        features.append(feature(
            polygon(lnglat), id=fid, **{"class": "walkway"}, kind=kind, levels=levels,
            name={"ja": ja, "en": en}, source=osm_source(way_id, note), checkedOn=CHECKED_ON))

    for way_id, first, last in OSM_PATHS:
        way = path_ways[way_id]
        run = way["nodes"]
        if first is not None:
            i, j = run.index(first), run.index(last)
            run = run[i:j + 1] if i < j else run[j:i + 1][::-1]
        tags = way["tags"]
        footway = tags.get("footway")
        if "name" in tags:
            ja, en = tags["name"], tags.get("name:en") or PATH_NAMES_EN.get(tags["name"], tags["name"])
        else:
            ja, en = PATH_NAMES[footway if footway in PATH_NAMES else None]
        features.append(feature(
            {"type": "LineString", "coordinates": [[round(c, 7) for c in path_nodes[n]] for n in run]},
            id=f"walkway.path-{way_id}", **{"class": "walkway"}, kind="path", levels=[1],
            name={"ja": ja, "en": en},
            source=osm_source(way_id, f"Street-level {footway or tags['highway']}"
                                      + ("" if first is None else f", from node {first} to node {last}")),
            checkedOn=CHECKED_ON))

    def site_path_points(points):
        out = []
        for point in points:
            kind = point[0]
            if kind == "plan":
                coordinates = [plan_to_lnglat(point[1], point[2], "east")]
            elif kind == "node":
                coordinates = [path_nodes[point[1]]]
            elif kind == "way":
                run = path_ways[point[1]]["nodes"]
                i, j = run.index(point[2]), run.index(point[3])
                coordinates = [path_nodes[n] for n in (run[i:j + 1] if i < j else run[j:i + 1][::-1])]
            else:
                assert kind == "aerial", point
                coordinates = [(point[1], point[2])]
            for c in coordinates:
                c = [round(v, 7) for v in c]
                if not out or out[-1] != c:
                    out.append(c)
        return out

    for fid, points, ja, en, note, way_id in SITE_PATHS:
        source = osm_source(way_id, note) if way_id else plan_source(1, note)
        features.append(feature(
            {"type": "LineString", "coordinates": site_path_points(points)},
            id=fid, **{"class": "walkway"}, kind="path", levels=[1], name={"ja": ja, "en": en},
            source=source, checkedOn=CHECKED_ON))

    for fid, level, building, plane, (x, y), who, plan in TOILETS:
        inset4f, page = plane == "4F", 1 if plane == "4F" else plane
        note = {
            "wheelchair": "The venue's wheelchair guide shows a wheelchair-accessible restroom in this toilet block. "
                          "The point is in the block; the campus plan does not label the room",
            "guide": "The venue's floor guide shows a restroom here (about +-10 m). The point is in the toilet "
                     f"block that the campus plan draws there (page {page}); the plan does not label the room",
        }.get(plan, "Leader end of the toilet label, registered to the campus plan")
        features.append(feature(
            point(*plan_to_lnglat(x, y, building, page=page, inset4f=inset4f)), id=fid, **{"class": "facility"},
            kind="accessibleToilet" if who == "A" else "toilet",
            name=dict(zip(("ja", "en"), TOILET_NAMES[who])), levels=[level],
            **({"toilet": TOILET_ROOMS[who]} if who in TOILET_ROOMS else {}),
            source={"kind": "official", "url": BUILDING_PLANS[plan], "note": note}, checkedOn=CHECKED_ON))

    osm_facilities = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "osm-facilities.json")))
    osm_points = {f"{e['type']}/{e['id']}": (e["lon"], e["lat"]) for e in osm_facilities["elements"]}
    for fid, kind, level, element, ja, en, note in OSM_FACILITIES:
        features.append(feature(
            point(*osm_points[element]), id=fid, **{"class": "facility"}, kind=kind,
            name={"ja": ja, "en": en}, levels=[level],
            source={"kind": "osm", "url": f"https://www.openstreetmap.org/{element}", "osm": element, "note": note},
            checkedOn=CHECKED_ON))
    for fid, kind, level, building, plane, (x, y), ja, en, url, note in PLAN_FACILITIES:
        # plane: 1 or 2 (the page of the campus plan), or "4F" (the 4F inset of page 1)
        inset4f, page = plane == "4F", 1 if plane == "4F" else plane
        where = "the 4F inset of page 1" if inset4f else f"page {page}"
        features.append(feature(
            point(*plan_to_lnglat(x, y, building, page=page, inset4f=inset4f)), id=fid, **{"class": "facility"},
            kind=kind, name={"ja": ja, "en": en}, levels=[level],
            source={"kind": "official", "url": url,
                    "note": f"{note}; the point is on the campus plan ({PLAN_URL}), {where}"},
            checkedOn=CHECKED_ON))
    for fid, kind, level, (lng, lat), ja, en, note in GUIDE_FACILITIES:
        features.append(feature(
            point(lng, lat), id=fid, **{"class": "facility"}, kind=kind, name={"ja": ja, "en": en}, levels=[level],
            source={"kind": "official", "url": FLOOR_GUIDE_URL, "note": note}, checkedOn=CHECKED_ON))

    for fid, kind, levels, page, building, (x, y), ja, en, note in PLAN_VERTICALS:
        features.append(feature(
            point(*plan_to_lnglat(x, y, building, page)), id=fid, **{"class": "vertical"}, kind=kind,
            levels=levels, name={"ja": ja, "en": en}, source=plan_source(page, note), checkedOn=CHECKED_ON))

    for fid, kind, levels, way_id, landings, ja, en, note in OSM_VERTICALS:
        ends = [nodes[n] for n in ways[way_id]["nodes"]]
        mid = (sum(p[0] for p in ends) / len(ends), sum(p[1] for p in ends) / len(ends))
        assert set(landings) <= set(levels) and set(landings.values()) <= set(ways[way_id]["nodes"]), fid
        extra = {"landings": {str(level): point(*nodes[n])["coordinates"] for level, n in sorted(landings.items())}} \
            if landings else {}
        features.append(feature(
            point(*mid), id=fid, **{"class": "vertical"}, kind=kind, levels=levels, **extra,
            name={"ja": ja, "en": en}, source=osm_source(way_id, note), checkedOn=CHECKED_ON))

    features.insert(0, feature(
        site_polygon(building_rings + hall_rings + walkway_rings + SITE_GROUND),
        id="site.bigsight", **{"class": "site"}, levels=[1, 2, 4],
        name={"ja": "東京ビッグサイト", "en": "Tokyo Big Sight"},
        source={"kind": "aerial", "url": AERIAL_URL,
                "note": "Envelope of the exhibition buildings and their decks, and the ground north of "
                        "the Conference Tower up to the sidewalk of 豊洲有明線 (OpenStreetMap way 381863136)"},
        checkedOn=CHECKED_ON))

    features.extend(labels)
    add_wall_bearings(features)
    for f in features:
        if "name" in f["properties"]:
            f["properties"]["name"] = translated(f["properties"]["name"])
    return {"type": "FeatureCollection", "schema": "cominavi.basemap", "schemaVersion": 1, "features": features}


def add_wall_bearings(features):
    """Each doorway's `wallBearing`: the direction, in whole degrees clockwise
    from north and below 180, of the outline edge of the features it
    `connects` nearest to its point. The map draws a doorway as a gap in
    that wall (cominavi/cominavi#104 item W1.8)."""
    by_id = {f["properties"].get("id"): f for f in features}
    for f in features:
        props = f["properties"]
        if props.get("class") != "doorway":
            continue
        lng0, lat0 = f["geometry"]["coordinates"]
        kx, ky = 111320.0 * math.cos(math.radians(lat0)), 110540.0
        best = None
        for fid in props["connects"]:
            geometry = by_id[fid]["geometry"]
            polygons = geometry["coordinates"] if geometry["type"] == "MultiPolygon" else [geometry["coordinates"]]
            for ring in (r for poly in polygons for r in poly):
                pts = [((x - lng0) * kx, (y - lat0) * ky) for x, y in ring]
                for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
                    dx, dy = x1 - x0, y1 - y0
                    length2 = dx * dx + dy * dy
                    if length2 == 0:
                        continue
                    t = max(0.0, min(1.0, -(x0 * dx + y0 * dy) / length2))
                    distance = math.hypot(x0 + t * dx, y0 + t * dy)
                    if best is None or distance < best[0]:
                        best = (distance, dx, dy)
        props["wallBearing"] = round(math.degrees(math.atan2(best[1], best[2]))) % 180


# The venue's ground north of the Conference Tower: from the Entrance Plaza
# and the Conference Tower up to the sidewalk of 豊洲有明線 (OpenStreetMap way
# 381863136), between Yagura Bridge and the walkway from the Connecting
# Bridge. No building or deck reaches into it, so without it the site has a
# notch there, and the street map's garden, footpaths and a second, offset
# outline of the walkway showed through on every floor
# (cominavi/cominavi#104 W4.4, W4.5). The map covers it as plain site ground:
# no source says which way across the garden is open (research R2).
SITE_GROUND = [
    [
        (139.79518, 35.63129),  # the walkway from the Connecting Bridge, north end
        (139.79506, 35.63056),  # its west side, down to the Entrance Hall
        (139.79451, 35.63080),  # the Conference Tower, north side
        (139.79379, 35.63092),
        (139.79345, 35.63073),  # Yagura Bridge, east side
        (139.79321, 35.63104),  # where the sidewalk passes under Yagura Bridge
        (139.79353, 35.63120),  # the sidewalk (way 381863136), eastward
        (139.79376, 35.63132),
        (139.79413, 35.63152),
        (139.79431, 35.63161),
        (139.79446, 35.63170),
        (139.79465, 35.63180),
    ],
]


def site_polygon(rings):
    """The envelope of the exhibition buildings, their halls and the decks
    between them: their union, closed over gaps narrower than 50 m. The map
    covers OpenStreetMap inside it, so every hall must lie inside it too."""
    from shapely.geometry import Polygon
    from shapely.ops import unary_union

    lat0 = sum(p[1] for r in rings for p in r) / sum(len(r) for r in rings)
    kx = 111320.0 * math.cos(math.radians(lat0))
    ky = 110540.0
    shapes = [Polygon([(x * kx, y * ky) for x, y in r]) for r in rings]
    hull = unary_union(shapes).buffer(25, join_style="mitre").buffer(-25, join_style="mitre")
    if hull.geom_type != "Polygon":
        hull = max(hull.geoms, key=lambda g: g.area)
    # Simplifying can cut up to 0.5 m into an input; add the inputs back.
    hull = unary_union([hull.simplify(0.5)] + shapes)
    if hull.geom_type != "Polygon":
        hull = max(hull.geoms, key=lambda g: g.area)
    missing = sum(s.difference(hull).area for s in shapes)
    if missing > 1.0:
        raise SystemExit(f"site boundary leaves {missing:.0f} m² of its inputs outside")
    return polygon([(x / kx, y / ky) for x, y in hull.exterior.coords[:-1]])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--osm", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "osm-ways.json"),
                    help="OpenStreetMap ways and nodes (default: the snapshot next to this script)")
    ap.add_argument("--paths", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "osm-paths.json"),
                    help="OpenStreetMap street-level footways and their nodes (default: the snapshot next to this script)")
    ap.add_argument("--out", required=True)
    ap.add_argument("--no-node-shifts", action="store_true",
                    help="leave the OpenStreetMap nodes where they are (OSM_NODE_SHIFTS off), to measure them "
                         "again after a refresh moved one")
    args = ap.parse_args()
    data = build(args.osm, args.paths, node_shifts=not args.no_node_shifts)
    with open(args.out, "w") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)
        f.write("\n")
    print(f"{len(data['features'])} features -> {args.out}")


if __name__ == "__main__":
    main()
