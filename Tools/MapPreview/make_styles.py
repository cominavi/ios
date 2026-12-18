#!/usr/bin/env python3
"""Write the venue overlay styles, `VenueLight.json` and `VenueDark.json`, and the
street map under them, `StreetsLight.json` and `StreetsDark.json` (`streets.py`).

    python3 Tools/MapPreview/make_styles.py          # write the files
    python3 Tools/MapPreview/make_styles.py --check  # fail if they differ

Both venue files come from the one layer list below with two palettes, so they have
the same sources and layer ids (docs/design/map-vector.md, "Style"). The iOS
app bundles them from `ComiNavi/Resources/MapStyles/`; the preview tool loads
the same files. Edit this script, not the JSON.

Filters. Each venue layer's `metadata` holds what the runtime needs to set the
level, the day and the time:

- `cominavi:filter`: the layer's own filter (class, geometry type).
- `cominavi:level`: `"on"` draws features whose `levels` has the current level;
  `"off"` draws the others (the faint outline of a hall on another floor).
- `cominavi:day`: `true` on event layers: they also take the selected day and
  time.
- `cominavi:partition`: `"open"` draws the movable partitions that the Comiket
  opens (`openPartitions` of its registration), `"closed"` the others.

The runtime sets each layer's filter to `venue_filter(...)` below (the same
function is in `web/app.js`, and #79 ports it to Swift). The files hold the
filter for level 1 with no day: 1F is the default level.

Text. Symbol layers draw `["get", "label"]`: the runtime copies the display
language's `name` (falling back to `en`, then `ja`) into a flat `label`
property, because nested GeoJSON objects do not reach style expressions.
Tables take an optional `color` property, the genre colour.
"""

from __future__ import annotations

import argparse
import json
import math
import sys
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))

import mapdata  # noqa: E402
import streets  # noqa: E402

GLYPHS = "https://font.americanamap.org/{fontstack}/{range}.pbf"
REGULAR = ["Americana-Regular"]
BOLD = ["Americana-Bold"]
SOURCES = ("venue-base", "venue-event", "venue-tables", "venue-space-numbers", "venue-block-labels", "venue-hall-use")
# Tiled two zooms deeper than the GeoJSON default (18): a map tile that is
# scaled up lays out all its numbers, also the many off screen.
# A tile repeats what lies within `buffer` of its edge (128 by default, a
# quarter of a tile). A table is 14 units long at the tables' deepest tile, so
# 16 holds it whole, and the tiles repeat far fewer tables.
SOURCE_OPTIONS = {"venue-tables": {"buffer": 16}, "venue-space-numbers": {"maxzoom": 20, "buffer": 16}}

PALETTES: dict[str, dict[str, str]] = {
    "light": {
        "site": "hsl(32, 24%, 91%)",
        "siteLine": "hsl(30, 12%, 70%)",
        "walkway": "hsl(36, 30%, 96%)",
        "walkwayLine": "hsl(30, 12%, 76%)",
        "path": "hsl(30, 10%, 46%)",
        "building": "hsl(30, 10%, 84%)",
        "buildingLine": "hsl(30, 8%, 60%)",
        "hall": "hsl(0, 0%, 100%)",
        "hallLine": "hsl(220, 12%, 34%)",
        "openPartition": "hsl(220, 12%, 62%)",
        "otherLevel": "hsl(220, 8%, 55%)",
        "table": "hsl(220, 14%, 95%)",
        "tableLine": "hsl(220, 8%, 52%)",
        "circles": "hsl(212, 75%, 55%)",
        "corporate": "hsl(28, 90%, 52%)",
        "cosplay": "hsl(300, 50%, 55%)",
        "changingRoom": "hsl(178, 55%, 38%)",
        "ticketExchange": "hsl(48, 90%, 45%)",
        "closed": "hsl(0, 0%, 45%)",
        "other": "hsl(250, 20%, 55%)",
        "queue": "hsl(42, 95%, 50%)",
        "arrival": "hsl(145, 63%, 32%)",
        "exit": "hsl(0, 72%, 48%)",
        "transfer": "hsl(265, 50%, 50%)",
        "vertical": "hsl(220, 62%, 42%)",
        "facility": "hsl(200, 72%, 36%)",
        "station": "hsl(214, 80%, 32%)",
        "entrance": "hsl(145, 63%, 32%)",
        "text": "hsl(220, 18%, 18%)",
        "textFaint": "hsl(220, 8%, 44%)",
        "hallCode": "hsl(220, 45%, 36%)",
        "halo": "hsl(0, 0%, 100%)",
    },
    "dark": {
        "site": "hsl(30, 14%, 14%)",
        "siteLine": "hsl(30, 8%, 34%)",
        "walkway": "hsl(30, 10%, 18%)",
        "walkwayLine": "hsl(30, 8%, 30%)",
        "path": "hsl(30, 10%, 62%)",
        "building": "hsl(30, 6%, 21%)",
        "buildingLine": "hsl(30, 6%, 40%)",
        "hall": "hsl(220, 10%, 25%)",
        "hallLine": "hsl(220, 14%, 72%)",
        "openPartition": "hsl(220, 10%, 50%)",
        "otherLevel": "hsl(220, 8%, 52%)",
        "table": "hsl(220, 10%, 33%)",
        "tableLine": "hsl(220, 8%, 58%)",
        "circles": "hsl(212, 75%, 62%)",
        "corporate": "hsl(28, 90%, 58%)",
        "cosplay": "hsl(300, 50%, 66%)",
        "changingRoom": "hsl(178, 50%, 50%)",
        "ticketExchange": "hsl(48, 90%, 55%)",
        "closed": "hsl(0, 0%, 60%)",
        "other": "hsl(250, 25%, 68%)",
        "queue": "hsl(42, 95%, 55%)",
        "arrival": "hsl(145, 55%, 52%)",
        "exit": "hsl(0, 75%, 66%)",
        "transfer": "hsl(265, 55%, 70%)",
        "vertical": "hsl(220, 62%, 62%)",
        "facility": "hsl(200, 65%, 55%)",
        "station": "hsl(214, 70%, 60%)",
        "entrance": "hsl(145, 55%, 52%)",
        "text": "hsl(30, 12%, 90%)",
        "textFaint": "hsl(30, 6%, 62%)",
        "hallCode": "hsl(215, 60%, 78%)",
        "halo": "hsl(30, 20%, 10%)",
    },
}


def is_class(*classes: str) -> list[Any]:
    if len(classes) == 1:
        return ["==", ["get", "class"], classes[0]]
    return ["match", ["get", "class"], list(classes), True, False]


def is_geometry(kind: str) -> list[Any]:
    return ["==", ["geometry-type"], kind]


def venue_filter(metadata: dict[str, Any], level: int, day: int | None = None, time: str | None = None,
                 open_partitions: tuple[str, ...] = ()) -> list[Any]:
    """The filter a venue layer takes for a level, a day and a local time.

    `day` None draws every day (outside the event); `time` `"HH:MM"` draws only
    features whose `from`/`until` window holds it. `open_partitions` are the
    ids of the partitions the Comiket opens.
    """
    on_level: list[Any] = ["in", level, ["get", "levels"]]
    parts: list[Any] = ["all", metadata["cominavi:filter"]]
    parts.append(on_level if metadata.get("cominavi:level", "on") == "on" else ["!", on_level])
    if metadata.get("cominavi:day"):
        if day is not None:
            parts.append(["in", day, ["get", "days"]])
        if time is not None:
            parts.append(["any", ["!", ["has", "from"]], ["<=", ["get", "from"], time]])
            parts.append(["any", ["!", ["has", "until"]], [">", ["get", "until"], time]])
    if "cominavi:partition" in metadata:
        is_open: list[Any] = ["in", ["get", "id"], ["literal", sorted(open_partitions)]]
        parts.append(is_open if metadata["cominavi:partition"] == "open" else ["!", is_open])
        if metadata.get("cominavi:level") == "off":
            parts.append(["!", ["in", level, ["get", "coveredOn"]]])
    return parts


def by_kind(colors: dict[str, str], key: str, kinds: list[str], fallback: str) -> list[Any]:
    expression: list[Any] = ["match", ["get", key]]
    for kind in kinds:
        expression += [kind, colors[kind]]
    return expression + [colors[fallback]]


# Screen points per metre at zoom 0 at the venue's latitude: MapLibre draws the
# world 512 points wide at zoom 0. `VenueLabelSize` in the app is the same.
POINTS_PER_METER_Z0 = 512 / (40_075_016.686 * math.cos(math.radians(35.6304)))
# Such a label follows the map's scale up to the first zoom, and one zoom
# later stops at the size it would have at the second.
GEO_TEXT_FULL_ZOOM = 19
GEO_TEXT_CAP_ZOOM = 19.5
# A block letter smaller than its hall's letters (1.0-1.3 m) appears from
# this zoom, where it is at least 11.6 points (`VenueTableFeatures.blockMinimumEm`).
SMALL_BLOCK_ZOOM = 19.5
# Tables, block letters and hall codes appear from this zoom; hall names at
# the hall's middle give way to them.
TABLE_ZOOM = 16
# The space numbers appear at 8 points (West 1 and 2's narrow tables) to 11
# points (East), large enough to read. A map tile then holds a quarter of the tables that it holds half a zoom
# earlier, where the numbers cost dropped frames in a fast pan or pinch.
NUMBER_ZOOM = 19
# The largest table edge in the registrations (C104 and C108: 1.9-2.4 m).
TABLE_METERS = 2.4
# A blocker's em, in table edges: the glyph's collision box is about 0.8 em
# wide and 1.2 em high, and must hold the table at any camera bearing
# (its diagonal, 1.42 table edges, up to the width).
TABLE_BLOCKER_EM = 1.8
HALL_CODE_CAP_POINTS = 22
# A route line is 2.5 points wide at zoom 15.5 and 6 at 19. Each route keeps
# to the left of its direction of travel by half its width and half a point,
# so two routes in opposite directions on one street sit side by side and
# one route alone stays on its street. MapLibre puts a positive offset on
# the right; the arrows take the same offset (the app's
# `VectorVenueStyle.withArrowheads`).
ROUTE_WIDTH = ["interpolate", ["linear"], ["zoom"], 15.5, 2.5, 19, 6]
ROUTE_OFFSET = ["interpolate", ["linear"], ["zoom"], 15.5, -1.75, 19, -3.5]
# A conditional route (`conditional: true`: a detour that staff open when the
# waiting line is long) and its arrows are dashed and dimmer.
IS_CONDITIONAL = ["==", ["get", "conditional"], True]
CONDITIONAL_OPACITY = 0.6


def geo_text_size(zoom_from: int = 15, cap_points: float | None = None) -> list[Any]:
    """`text-size` for a label whose `size` property is its em in metres.

    The label covers the same ground at every zoom up to GEO_TEXT_FULL_ZOOM
    (exponential base 2 between two stops whose values differ by 2^Δzoom is
    exactly the map's own scale), grows more slowly for one zoom, and then
    stops at the size of GEO_TEXT_CAP_ZOOM. The runtime places such labels so
    that they never overlap a table at that size. With `cap_points`, the text
    also stops at that many points: smaller still covers less ground, so it
    stays clear of the tables.
    """
    def at(zoom: float) -> list[Any]:
        size = ["*", ["get", "size"], round(POINTS_PER_METER_Z0 * 2**zoom, 6)]
        return size if cap_points is None else ["min", size, cap_points]

    # MapLibre drops a stop between two whole zooms when the size depends on
    # the feature (`checks.style_size_problems`), so the bend at the cap sits
    # on whole zooms. The zoom must be the input of the top-level interpolate,
    # so `cap_points` goes into each stop, and the curve bends to it early;
    # a stop at every whole zoom keeps that bend short. Both bends only make
    # the text smaller, never larger than the ground it covers.
    zooms = [zoom_from, GEO_TEXT_FULL_ZOOM]
    if cap_points is not None:
        zooms = list(range(zoom_from, GEO_TEXT_FULL_ZOOM + 1))
    stops: list[Any] = []
    for zoom in zooms:
        stops += [zoom, at(zoom)]
    cap = at(GEO_TEXT_CAP_ZOOM)
    return ["interpolate", ["exponential", 2], ["zoom"], *stops, GEO_TEXT_FULL_ZOOM + 1, cap, 24, cap]


# The base map's facility kinds and their icons: the app's marker glyphs
# (`ComiNavi/Assets.xcassets/<image>.imageset`) in the colour of the raster
# map's markers (`BigSightMapIcon.accent`) on a light plate. The style names
# each image `facility-<kind>`; a kind without an icon gets `facility-other`.
# The app (`FacilityIcons`) and the web preview draw the images from this
# table, which the styles carry as `cominavi:facilityIcons`.
FACILITY_ICON_SIZE = 22
INK = "#211714"
ACCESSIBLE_BLUE = "#0057A1"
MEN_BLUE = "#0057A1"
WOMEN_RED = "#C8102E"
# A toilet block draws its rooms as its icon, not as its name, which took
# two lines on the map (cominavi/cominavi#104 item W1.7): the men's or the
# women's figure, both figures for both rooms (or a toilet whose plan does
# not say), and the wheelchair beside them on a wider plate when the block
# has an accessible toilet. The app and the web preview give each toilet a
# `facilityIcon` (`toilet`, `toilet-men`, `toilet-women`, each optionally
# `-accessible`), the group leader the one of its whole group; the icon
# layer reads it before the kind. Full names stay in the callout and for
# VoiceOver.
ACCESSIBLE_SECOND = {"secondImage": "BigSightAccessibleFacilities", "secondColor": ACCESSIBLE_BLUE}
FACILITY_ICONS: dict[str, dict[str, str]] = {
    "toilet": {"image": "BigSightRestroom", "color": INK},
    "toilet-men": {"image": "BigSightRestroomMen", "color": MEN_BLUE},
    "toilet-women": {"image": "BigSightRestroomWomen", "color": WOMEN_RED},
    "toilet-accessible": {"image": "BigSightRestroom", "color": INK, **ACCESSIBLE_SECOND},
    "toilet-men-accessible": {"image": "BigSightRestroomMen", "color": MEN_BLUE, **ACCESSIBLE_SECOND},
    "toilet-women-accessible": {"image": "BigSightRestroomWomen", "color": WOMEN_RED, **ACCESSIBLE_SECOND},
    "accessibleToilet": {"image": "BigSightAccessibleFacilities", "color": ACCESSIBLE_BLUE},
    "food": {"image": "BigSightFood", "color": INK},
    "convenienceStore": {"image": "BigSightConvenienceStore", "color": INK},
    "smoking": {"image": "BigSightSmokingArea", "color": INK},
    "information": {"image": "BigSightInformation", "color": ACCESSIBLE_BLUE},
    "firstAid": {"image": "BigSightFirstAidRoom", "color": "#00993D"},
    "atm": {"image": "BigSightATM", "color": INK},
    "luggage": {"image": "BigSightCoinLockers", "color": INK},
}
# A toilet block's men's, women's and accessible toilets are one place for
# the attendee: facilities of one group (`FACILITY_GROUPS`, else the kind)
# on the same levels within `FACILITY_GROUP_METERS` of another of them draw
# one icon and one label. The app (`VenueBaseMap.withFacilityGroups`) and the
# web preview mark the others `facilityGroup: "member"`, and the leader's
# `groupLabel` lists the group's names. The leader is the facility with the
# lowest `FACILITY_PRIORITY` (then the lowest id): the accessible toilet of a
# toilet block. The icons draw in this order too, the leader's on top.
FACILITY_GROUP_METERS = 15
FACILITY_GROUPS = {"accessibleToilet": "toilet"}
FACILITY_PRIORITY = {"accessibleToilet": 0, "firstAid": 1, "information": 1, "toilet": 2}
FACILITY_PRIORITY_OTHER = 3

# Stairs, escalators and elevators (`class: vertical`): one pictogram image
# per kind, the app's marker glyph (a rounded square with the pictogram cut
# out) in the theme's `vertical` colour on a plate of its `halo` colour, so
# the cut-out shows the halo. One image is centred by construction, which a
# letter on a circle was not (the font's line box sat it high), and a
# pictogram needs no guess at what "S" means (cominavi/cominavi#104, W1.5
# and W4.9). Each style names its own images, `vertical-<theme>-<kind>`; the
# app (`VerticalIcons`) and the web preview draw them from the style's
# `cominavi:verticalIcons`.
VERTICAL_ICON_SIZE = 18
VERTICAL_ICONS = {"stairs": "BigSightStairs", "escalator": "BigSightEscalator", "elevator": "BigSightElevator"}


def vertical_icon_prefix(theme: str) -> str:
    return f"vertical-{theme}-"


def hex_color(value: str) -> str:
    """`#RRGGBB` of an `hsl(...)` palette colour."""
    return "#" + "".join(f"{round(channel * 255):02X}" for channel in _hsl_to_rgb(value))


# A doorway (`class: doorway`) is a gap in the wall it opens, with a jamb
# mark at each end, in the wall colour, turned along the wall
# (`wallBearing`): an orange dot meant nothing to the attendee and did
# nothing on a tap (cominavi/cominavi#104 item W1.8). The gap's fill is the
# walkway colour, which covers the wall line under it. One image per style,
# `doorway-<theme>`; the app (`DoorwayIcon`) and the web preview draw it from
# the style's `cominavi:doorwayIcon`.
DOORWAY_ZOOM = 18
DOORWAY_ICON = {"width": 12, "height": 7, "gap": 4, "jamb": 1.5}


def doorway_icon(theme: str) -> dict[str, Any]:
    c = PALETTES[theme]
    return {"name": f"doorway-{theme}", **DOORWAY_ICON, "gapColor": hex_color(c["walkway"]), "wallColor": hex_color(c["hallLine"])}


def vertical_icons(theme: str) -> dict[str, Any]:
    c = PALETTES[theme]
    return {
        "size": VERTICAL_ICON_SIZE,
        "prefix": vertical_icon_prefix(theme),
        "color": hex_color(c["vertical"]),
        "plate": hex_color(c["halo"]),
        "kinds": VERTICAL_ICONS,
    }


def facility_icon_layout() -> dict[str, Any]:
    """Every group's icon, always drawn: a group is one icon already, and
    an icon that gave way would leave its label without it."""
    image: list[Any] = ["match", ["coalesce", ["get", "facilityIcon"], ["get", "kind"]]]
    for kind in FACILITY_ICONS:
        image += [kind, f"facility-{kind}"]
    # MapLibre draws a higher key on top: the leaders' order, reversed, so an
    # accessible toilet draws over a shop it overlaps.
    priority: list[Any] = ["match", ["get", "kind"]]
    for kind, key in FACILITY_PRIORITY.items():
        priority += [kind, FACILITY_PRIORITY_OTHER - key]
    return {
        "icon-image": [*image, "facility-other"],
        "icon-size": ["interpolate", ["linear"], ["zoom"], 16.5, 0.75, 18, 1],
        "icon-allow-overlap": True,
        "icon-ignore-placement": False,
        "icon-rotation-alignment": "viewport",
        "icon-pitch-alignment": "viewport",
        "symbol-sort-key": [*priority, 0],
    }


def blockers(c: dict[str, str], layer: Any, facility_station: Any) -> list[dict[str, Any]]:
    def box(size: Any) -> dict[str, Any]:
        return {
            "text-field": "M", "text-font": REGULAR, "text-size": size, "text-padding": 0,
            "text-rotation-alignment": "viewport", "text-pitch-alignment": "viewport",
            "text-allow-overlap": True, "text-ignore-placement": False,
        }

    # MapLibre skips the drawing of a symbol layer only when its icons are
    # invisible too, also in a layer that has no icons. The collision boxes
    # stay.
    hidden = {"text-opacity": 0, "icon-opacity": 0}
    table_size = [
        "interpolate", ["exponential", 2], ["zoom"],
        0, round(TABLE_METERS * TABLE_BLOCKER_EM * POINTS_PER_METER_Z0, 9),
        24, round(TABLE_METERS * TABLE_BLOCKER_EM * POINTS_PER_METER_Z0 * 2**24, 3),
    ]
    # A text box is 1.2 em high (the line height) and about 0.8 em wide, so
    # an em of a station's or an entrance's dot over 1.2 covers it from top
    # to bottom and its middle across. Facility icons and the stairs
    # pictograms are symbols and hold their own boxes. A doorway has none: it
    # is a gap in a wall line, which no label keeps off either.
    return [
        layer("venue-table-blocker", "symbol", "venue-tables", TABLE_ZOOM, ["==", ["get", "kind"], "table"],
              layout=box(table_size), paint=hidden),
        layer("venue-station-blocker", "symbol", "venue-base", 14, facility_station, layout=box(12), paint=hidden),
        layer("venue-event-entrance-blocker", "symbol", "venue-event", 15, is_class("entrance"), layout=box(12), paint=hidden),
    ]


def layers(theme: str) -> list[dict[str, Any]]:
    c = PALETTES[theme]
    halo = {"text-halo-color": c["halo"], "text-halo-width": 1.4}
    upright = {
        "text-rotation-alignment": "viewport",
        "text-pitch-alignment": "viewport",
        "text-allow-overlap": False,
        "text-ignore-placement": False,
    }
    purposes = ["circles", "corporate", "cosplay", "changingRoom", "closed", "other"]
    area_kinds = ["cosplay", "changingRoom", "ticketExchange", "corporate", "closed", "other"]
    vertical_image: list[Any] = ["match", ["get", "kind"]]
    for kind in VERTICAL_ICONS:
        vertical_image += [kind, vertical_icon_prefix(theme) + kind]
    vertical_image.append(vertical_icon_prefix(theme) + "stairs")

    def layer(layer_id: str, kind: str, source: str, minzoom: float, cls_filter: Any, *, level: str = "on", partition: str | None = None, **rest: Any) -> dict[str, Any]:
        metadata = {"cominavi:filter": cls_filter, "cominavi:level": level}
        if partition:
            metadata["cominavi:partition"] = partition
        if source == "venue-event":
            metadata["cominavi:day"] = True
        result = {
            "id": layer_id,
            "type": kind,
            "source": source,
            "minzoom": minzoom,
            "metadata": metadata,
            "filter": venue_filter(metadata, 1),
        }
        result.update(rest)
        return result

    wall_paint = {"line-color": c["hallLine"], "line-width": ["interpolate", ["linear"], ["zoom"], 14, 0.8, 18, 2]}
    other_level_paint = {"line-color": c["otherLevel"], "line-width": 1, "line-dasharray": [3, 2], "line-opacity": 0.7}
    walkway_polygon = ["all", is_class("walkway"), is_geometry("Polygon")]
    facility_station = ["all", is_class("facility"), ["match", ["get", "kind"], ["station", "stationExit"], True, False]]
    facility_other = ["all", is_class("facility"), ["match", ["get", "kind"], ["station", "stationExit"], False, True]]
    facility_icon_filter = [*facility_other, ["!=", ["get", "facilityGroup"], "member"]]
    route_color = by_kind(c, "kind", ["arrival", "exit", "transfer"], "arrival")
    # A toilet's icon says what its name says (`FACILITY_ICONS`).
    facility_label_filter = [*facility_icon_filter, ["match", ["get", "kind"], ["toilet", "accessibleToilet"], False, True]]
    return [
        # 14: the venue boundary covers OpenStreetMap; buildings and halls.
        layer("venue-site-fill", "fill", "venue-base", 14, is_class("site"), paint={"fill-color": c["site"]}),
        layer("venue-site-outline", "line", "venue-base", 14, is_class("site"), paint={"line-color": c["siteLine"], "line-width": 1}),
        layer("venue-building-fill", "fill", "venue-base", 14, is_class("building"), paint={"fill-color": c["building"]}),
        layer("venue-building-outline", "line", "venue-base", 14, is_class("building"), paint={"line-color": c["buildingLine"], "line-width": 1}),
        # 15.5: walkways, above the buildings: many run inside one (the Entrance
        # Hall, the Galleria, the South Halls 2F passage).
        layer("venue-walkway-fill", "fill", "venue-base", 15.5, walkway_polygon, paint={"fill-color": c["walkway"]}),
        layer("venue-walkway-outline", "line", "venue-base", 15.5, walkway_polygon, paint={"line-color": c["walkwayLine"], "line-width": 0.8}),
        layer(
            "venue-walkway-path",
            "line",
            "venue-base",
            15.5,
            ["all", is_class("walkway"), is_geometry("LineString")],
            layout={"line-cap": "round", "line-join": "round"},
            paint={"line-color": c["path"], "line-width": PATH_WIDTH, "line-dasharray": [2, 1.5]},
        ),
        layer("venue-hall-fill", "fill", "venue-base", 14, is_class("hall"), paint={"fill-color": c["hall"]}),
        # 15.5: the purpose of each hall on the selected day.
        layer(
            "venue-hall-use-fill",
            "fill",
            "venue-hall-use",
            15.5,
            is_class("hall"),
            paint={"fill-color": by_kind(c, "purpose", purposes, "other"), "fill-opacity": 0.16},
        ),
        layer(
            "venue-hall-outline",
            "line",
            "venue-base",
            14,
            is_class("wall"),
            layout={"line-join": "round"},
            paint=wall_paint,
        ),
        # A closed partition is a wall. An open one only divides the hall
        # names: people and tables cross it, so it is a light dashed line.
        layer("venue-hall-partition-closed", "line", "venue-base", 14, is_class("partition"), partition="closed", paint=wall_paint),
        layer(
            "venue-hall-partition-open",
            "line",
            "venue-base",
            14,
            is_class("partition"),
            partition="open",
            paint={"line-color": c["openPartition"], "line-width": ["interpolate", ["linear"], ["zoom"], 14, 0.6, 18, 1.2], "line-dasharray": [5, 4]},
        ),
        # 15.5: the fixed pieces on a partition line, walls even when it is open.
        layer("venue-hall-pillar-fill", "fill", "venue-base", 15.5, is_class("pillar"), paint={"fill-color": c["building"]}),
        layer("venue-hall-pillar-outline", "line", "venue-base", 15.5, is_class("pillar"), paint={"line-color": c["hallLine"], "line-width": ["interpolate", ["linear"], ["zoom"], 15.5, 0.6, 18, 1.4]}),
        # Of another level's partitions only the closed ones: an open one's
        # dashes would run beside those of the level shown. Nor a closed one
        # where the level shown has a partition in the same place (`coveredOn`).
        layer(
            "venue-hall-other-level-outline",
            "line",
            "venue-base",
            14,
            is_class("wall"),
            level="off",
            paint=other_level_paint,
        ),
        layer("venue-hall-other-level-partition", "line", "venue-base", 14, is_class("partition"), level="off", partition="closed", paint=other_level_paint),
        # 18: doorways, gaps in the walls above, under the routes that pass them.
        layer(
            "venue-doorway",
            "symbol",
            "venue-base",
            DOORWAY_ZOOM,
            is_class("doorway"),
            layout={
                "icon-image": doorway_icon(theme)["name"],
                "icon-rotate": ["-", ["coalesce", ["get", "wallBearing"], 90], 90],
                "icon-rotation-alignment": "map",
                "icon-pitch-alignment": "map",
                "icon-allow-overlap": True,
                "icon-ignore-placement": True,
            },
        ),
        # 16.5: event areas; 15.5: queue areas.
        layer(
            "venue-event-area-fill",
            "fill",
            "venue-event",
            16.5,
            is_class("area"),
            paint={"fill-color": by_kind(c, "kind", area_kinds, "other"), "fill-opacity": 0.22},
        ),
        layer(
            "venue-event-area-outline",
            "line",
            "venue-event",
            16.5,
            is_class("area"),
            paint={"line-color": by_kind(c, "kind", area_kinds, "other"), "line-width": 1.2},
        ),
        layer("venue-event-queue-fill", "fill", "venue-event", 15.5, is_class("queueArea"), paint={"fill-color": c["queue"], "fill-opacity": 0.22}),
        layer(
            "venue-event-queue-outline",
            "line",
            "venue-event",
            15.5,
            is_class("queueArea"),
            paint={"line-color": c["queue"], "line-width": 1.2, "line-dasharray": [2, 1]},
        ),
        # 16: tables, from the zoom at which a whole hall (East 1-3) fills a
        # phone, so an opened hall shows its tables.
        layer("venue-table-fill", "fill", "venue-tables", TABLE_ZOOM, True, paint={"fill-color": ["coalesce", ["get", "color"], c["table"]]}),
        layer("venue-table-outline", "line", "venue-tables", TABLE_ZOOM, True, paint={"line-color": c["tableLine"], "line-width": 0.5}),
        # Each table's space number, sized in metres to stay inside its table.
        # The halo has the table's colour and opens the line between the two
        # spaces behind the digits. It starts thin: at zoom 19 the narrowest
        # table has 0.4 points of room around its digits when the map turns. The numbers take no part in the collision
        # (a table holds its own box), so thousands of them cost no placement,
        # and `source` order needs no sort when the map turns.
        layer(
            "venue-space-number",
            "symbol",
            "venue-space-numbers",
            NUMBER_ZOOM,
            True,
            layout={
                "text-field": ["get", "label"], "text-font": BOLD, "text-size": geo_text_size(), "text-padding": 0,
                **upright, "text-allow-overlap": True, "text-ignore-placement": True, "symbol-z-order": "source",
            },
            paint={"text-color": c["text"], "text-halo-color": c["table"], "text-halo-width": ["interpolate", ["linear"], ["zoom"], 19, 0.4, 19.5, 1.5]},
        ),
        # 15.5: routes; the coordinate order is the direction of travel.
        # A route on another level is faint and dashed, without arrows, so a
        # floor that has no routes still shows where they are.
        layer(
            "venue-event-route-other-level",
            "line",
            "venue-event",
            15.5,
            is_class("route"),
            level="off",
            layout={"line-join": "round"},
            paint={
                "line-color": route_color,
                "line-width": ["interpolate", ["linear"], ["zoom"], 15.5, 1.5, 19, 3],
                "line-dasharray": [2, 2],
                "line-opacity": 0.45,
                "line-offset": ROUTE_OFFSET,
            },
        ),
        layer(
            "venue-event-route-line",
            "line",
            "venue-event",
            15.5,
            ["all", is_class("route"), ["!", IS_CONDITIONAL]],
            layout={"line-cap": "round", "line-join": "round"},
            paint={"line-color": route_color, "line-width": ROUTE_WIDTH, "line-offset": ROUTE_OFFSET},
        ),
        layer(
            "venue-event-route-conditional",
            "line",
            "venue-event",
            15.5,
            ["all", is_class("route"), IS_CONDITIONAL],
            layout={"line-join": "round"},
            paint={
                "line-color": route_color,
                "line-width": ROUTE_WIDTH,
                "line-dasharray": [1.5, 1],
                "line-opacity": CONDITIONAL_OPACITY,
                "line-offset": ROUTE_OFFSET,
            },
        ),
        layer(
            "venue-event-route-arrow",
            "symbol",
            "venue-event",
            15.5,
            is_class("route"),
            layout={
                "symbol-placement": "line",
                "symbol-spacing": 60,
                "text-field": ">",  # ASCII: the Americana glyph server has no arrow glyphs
                "text-font": BOLD,
                "text-size": ["interpolate", ["linear"], ["zoom"], 15.5, 11, 19, 18],
                # ROUTE_OFFSET in ems of the text size.
                "text-offset": [0, -0.18],
                "text-keep-upright": False,
                "text-rotation-alignment": "map",
                "text-allow-overlap": True,
                "text-ignore-placement": True,
            },
            paint={"text-color": route_color, "text-opacity": ["case", IS_CONDITIONAL, CONDITIONAL_OPACITY, 1], **halo},
        ),
        # A route's short name (`shortLabel`, from the file's `shortName`)
        # along its line, beside it on the left.
        layer(
            "venue-event-route-label",
            "symbol",
            "venue-event",
            16,
            ["all", is_class("route"), ["has", "shortLabel"]],
            layout={
                "symbol-placement": "line",
                "symbol-spacing": 400,
                "text-field": ["get", "shortLabel"],
                "text-font": BOLD,
                "text-size": 12,
                "text-offset": [0, -1.1],
                "text-max-angle": 30,
                "text-rotation-alignment": "map",
                "text-pitch-alignment": "viewport",
            },
            paint={"text-color": route_color, **halo},
        ),
        # 14: stations.
        layer(
            "venue-station",
            "circle",
            "venue-base",
            14,
            facility_station,
            paint={"circle-color": c["station"], "circle-radius": 6, "circle-stroke-color": c["halo"], "circle-stroke-width": 1.5},
        ),
        # 15: entrances.
        layer(
            "venue-event-entrance",
            "circle",
            "venue-event",
            15,
            is_class("entrance"),
            paint={"circle-color": c["entrance"], "circle-radius": 6, "circle-stroke-color": c["halo"], "circle-stroke-width": 1.5},
        ),
        # Labels, lowest priority first: a symbol layer higher up is placed first.
        layer(
            "venue-facility-label",
            "symbol",
            "venue-base",
            18,
            facility_label_filter,
            # The group's names below its icon, else beside or above it: the
            # first anchor whose box is free of icons, tables, dots and other
            # labels.
            layout={
                "text-field": ["coalesce", ["get", "groupLabel"], ["get", "label"]], "text-font": REGULAR, "text-size": 11,
                "text-variable-anchor": ["top", "bottom", "left", "right"], "text-radial-offset": 1.2, **upright,
            },
            paint={"text-color": c["facility"], **halo},
        ),
        # A small event area's short name (`shortLabel`) at one point inside
        # it (the app's `areaLabel` points), from the zoom where its fill
        # appears.
        layer(
            "venue-event-area-label",
            "symbol",
            "venue-event",
            16.5,
            is_class("areaLabel"),
            layout={"text-field": ["get", "shortLabel"], "text-font": BOLD, "text-size": 11, **upright},
            paint={"text-color": c["text"], **halo},
        ),
        # A station's or an entrance's name below its dot, else above it or
        # beside it: two stations close together both keep their names.
        layer(
            "venue-station-label",
            "symbol",
            "venue-base",
            14,
            facility_station,
            layout={
                "text-field": ["get", "label"], "text-font": BOLD, "text-size": 12,
                "text-variable-anchor": ["top", "bottom", "right", "left"], "text-radial-offset": 1.2, **upright,
            },
            paint={"text-color": c["station"], **halo},
        ),
        layer(
            "venue-event-entrance-label",
            "symbol",
            "venue-event",
            15,
            is_class("entrance"),
            layout={
                "text-field": ["get", "label"], "text-font": BOLD, "text-size": 12,
                "text-variable-anchor": ["top", "bottom", "right", "left"], "text-radial-offset": 1.2, **upright,
            },
            paint={"text-color": c["entrance"], **halo},
        ),
        # Hall names give way to the tables; the runtime source
        # then names each hall in its own free spot (below).
        layer(
            "venue-hall-other-level-label",
            "symbol",
            "venue-base",
            15,
            is_class("label"),
            level="off",
            maxzoom=TABLE_ZOOM,
            layout={"text-field": ["get", "label"], "text-font": REGULAR, "text-size": 12, **upright},
            paint={"text-color": c["textFaint"], **halo},
        ),
        layer(
            "venue-hall-label",
            "symbol",
            "venue-base",
            15,
            is_class("label"),
            maxzoom=TABLE_ZOOM,
            layout={"text-field": ["get", "label"], "text-font": BOLD, "text-size": ["interpolate", ["linear"], ["zoom"], 15, 12, 18, 16], **upright},
            paint={"text-color": c["text"], **halo},
        ),
        # Collision blockers, invisible: a box on every table and every dot,
        # placed before the labels below them (MapLibre places the higher
        # symbol layer first). A blocker is always drawn
        # (`text-allow-overlap`) and keeps its box (`text-ignore-placement`
        # false), so no label of a lower layer covers a table or a dot; a
        # label with no free place is dropped. Circle layers take no part in
        # the collision, so the dots need their own boxes. The runtime's
        # hall codes and block letters, above, already stand clear of the
        # tables. "M" is a glyph every font has.
        *blockers(c, layer, facility_station),
        # From the runtime source: the name of a hall without tables, the
        # hall's code ("E1") in its largest free spot, and the block letters
        # beside their runs of tables, placed before every other label. Codes
        # and letters are sized in metres (`geo_text_size`).
        layer(
            "venue-hall-name-detail",
            "symbol",
            "venue-block-labels",
            TABLE_ZOOM,
            ["==", ["get", "kind"], "hallName"],
            layout={"text-field": ["get", "label"], "text-font": BOLD, "text-size": ["interpolate", ["linear"], ["zoom"], 17, 16, 20, 20], **upright},
            paint={"text-color": c["text"], **halo},
        ),
        layer(
            "venue-hall-code",
            "symbol",
            "venue-block-labels",
            TABLE_ZOOM,
            ["==", ["get", "kind"], "hallCode"],
            # A hall code takes the largest free spot of its hall, so it can
            # be read when the whole hall fills the screen; capped so it does
            # not grow huge close up.
            layout={"text-field": ["get", "label"], "text-font": BOLD, "text-size": geo_text_size(cap_points=HALL_CODE_CAP_POINTS), "text-padding": 0, **upright},
            paint={"text-color": c["hallCode"], **halo},
        ),
        layer(
            "venue-block-label",
            "symbol",
            "venue-block-labels",
            17,
            ["==", ["get", "kind"], "block"],
            layout={"text-field": ["get", "label"], "text-font": BOLD, "text-size": geo_text_size(), "text-padding": 0, **upright},
            paint={"text-color": c["text"], **halo},
        ),
        # A letter smaller than its hall's (a run with no room for the hall's
        # size, whose block has a letter at that size elsewhere): from the
        # zoom where 1 m of text is about 11.6 points.
        layer(
            "venue-block-label-small",
            "symbol",
            "venue-block-labels",
            SMALL_BLOCK_ZOOM,
            ["==", ["get", "kind"], "blockSmall"],
            layout={"text-field": ["get", "label"], "text-font": BOLD, "text-size": geo_text_size(), "text-padding": 0, **upright},
            paint={"text-color": c["text"], **halo},
        ),
        # Stairs, escalators and elevators: a pictogram per kind
        # (`VERTICAL_ICONS`), placed after the facility icons and before every
        # label. A badge that would touch another badge or an icon drops out
        # until the map is closer (cominavi/cominavi#104 review of W1.5): an
        # elevator first, then an escalator, then stairs. The app adds the
        # "to 2F" text under each badge to this layer, in
        # `cominavi:textColor`, so a badge and its text drop together.
        {
            **layer(
                "venue-vertical",
                "symbol",
                "venue-base",
                16.5,
                is_class("vertical"),
                layout={
                    "icon-image": vertical_image,
                    "icon-allow-overlap": False,
                    "icon-ignore-placement": False,
                    "icon-padding": 0,
                    "icon-rotation-alignment": "viewport",
                    "icon-pitch-alignment": "viewport",
                    "symbol-sort-key": ["match", ["get", "kind"], "elevator", 0, "escalator", 1, 2],
                },
            ),
            "metadata": {"cominavi:filter": is_class("vertical"), "cominavi:level": "on", "cominavi:textColor": c["vertical"]},
        },
        # Facility icons, one per group (`FACILITY_GROUPS`), placed before
        # every other symbol (the top layer) and always drawn: a toilet, a
        # shop or first aid always shows, and its box keeps the labels off.
        layer("venue-facility", "symbol", "venue-base", 16.5, facility_icon_filter, layout=facility_icon_layout()),
    ]


def style(theme: str) -> dict[str, Any]:
    return {
        "version": 8,
        "name": f"ComiNavi Venue {theme.capitalize()}",
        "metadata": {
            "cominavi:generatedBy": "Tools/MapPreview/make_styles.py",
            "cominavi:design": "docs/design/map-vector.md",
            "cominavi:levels": list(mapdata.LEVELS),
            "cominavi:defaultLevel": 1,
            "cominavi:facilityIcons": {
                "size": FACILITY_ICON_SIZE,
                "kinds": FACILITY_ICONS,
                "groupMeters": FACILITY_GROUP_METERS,
                "groups": FACILITY_GROUPS,
                "priority": FACILITY_PRIORITY,
                "priorityOther": FACILITY_PRIORITY_OTHER,
            },
            "cominavi:verticalIcons": vertical_icons(theme),
            "cominavi:doorwayIcon": doorway_icon(theme),
        },
        "glyphs": GLYPHS,
        "sources": {name: {"type": "geojson", "data": {"type": "FeatureCollection", "features": []}, **SOURCE_OPTIONS.get(name, {})} for name in SOURCES},
        "layers": layers(theme),
    }


def render(theme: str) -> str:
    return _json(style(theme))


def render_streets(theme: str) -> str:
    return _json(streets.style(theme, GLYPHS))


def _json(value: dict[str, Any]) -> str:
    return json.dumps(value, ensure_ascii=False, indent=2) + "\n"


def files() -> list[tuple[Path, str]]:
    """Every style file and what this script writes in it."""
    return [
        *((path, render(theme)) for theme, path in mapdata.STYLE_FILES.items()),
        *((path, render_streets(theme)) for theme, path in mapdata.STREET_STYLE_FILES.items()),
    ]


# Label contrast (WCAG 2.x relative luminance). Each text colour must reach
# 4.5:1 against its halo, which is the colour right around every glyph, and
# 3:1 against each fill the label can sit on, so a glyph whose halo thins out at
# small sizes still reads. Graphical marks (route arrows, the stairs pictograms
# on their badge) need 3:1 and 4.5:1 respectively against their backing.
TEXT_ON_HALO = 4.5
# A neutral path: dashed and thinner than a route (ROUTE_WIDTH, solid, arrows),
# so it never reads as one, but wide enough to find on a phone at zoom 17.
PATH_WIDTH = ["interpolate", ["linear"], ["zoom"], 15.5, 1.5, 17, 2.2, 19, 3.5]
TEXT_ON_FILL = 3.0
GRAPHIC = 3.0
LABEL_FILLS = ("site", "building", "walkway", "hall")
LABEL_COLORS = {
    "venue-hall-label": "text",
    "venue-hall-name-detail": "text",
    "venue-hall-code": "hallCode",
    "venue-block-label": "text",
    "venue-block-label-small": "text",
    "venue-hall-other-level-label": "textFaint",
    "venue-facility-label": "facility",
    "venue-station-label": "station",
    "venue-event-entrance-label": "entrance",
    "venue-event-area-label": "text",
    "venue-event-route-label": "arrival",
}
ROUTE_COLORS = ("arrival", "exit", "transfer")


def _hsl_to_rgb(value: str) -> tuple[float, float, float]:
    import colorsys
    import re

    numbers = [float(n) for n in re.findall(r"[\d.]+", value)]
    hue, saturation, lightness = numbers[0] / 360, numbers[1] / 100, numbers[2] / 100
    return colorsys.hls_to_rgb(hue, lightness, saturation)


def luminance(value: str) -> float:
    def linear(channel: float) -> float:
        return channel / 12.92 if channel <= 0.04045 else ((channel + 0.055) / 1.055) ** 2.4

    red, green, blue = (linear(c) for c in _hsl_to_rgb(value))
    return 0.2126 * red + 0.7152 * green + 0.0722 * blue


def contrast(first: str, second: str) -> float:
    high, low = sorted((luminance(first), luminance(second)), reverse=True)
    return (high + 0.05) / (low + 0.05)


def contrast_report() -> list[tuple[str, str, str, float, float]]:
    """(theme, what, against, ratio, minimum) for every label pair checked."""
    rows = []
    for theme, c in PALETTES.items():
        for layer_id, key in LABEL_COLORS.items():
            rows.append((theme, f"{layer_id} ({key})", "halo", contrast(c[key], c["halo"]), TEXT_ON_HALO))
            for fill in LABEL_FILLS:
                rows.append((theme, f"{layer_id} ({key})", fill, contrast(c[key], c[fill]), TEXT_ON_FILL))
        rows.append((theme, "venue-space-number (text)", "table", contrast(c["text"], c["table"]), TEXT_ON_HALO))
        rows.append((theme, "venue-vertical pictogram (halo)", "vertical", contrast(c["halo"], c["vertical"]), TEXT_ON_HALO))
        # A neutral path (cominavi/cominavi#104 W5.7): a visitor sees that a
        # way is there, on the ground and on the walkways.
        for against in ("site", "walkway", "building"):
            rows.append((theme, "venue-walkway-path (path)", against, contrast(c["path"], c[against]), GRAPHIC))
        # Around the East halls and the East parking lot the paths lie
        # outside the site, on the street map's ground.
        for against in ("land", "plaza", "building"):
            ground = streets.PALETTES[theme][against]
            rows.append((theme, "venue-walkway-path (path)", f"street {against}", contrast(c["path"], ground), GRAPHIC))
        for key in ROUTE_COLORS:
            for against in ("halo", *LABEL_FILLS):
                rows.append((theme, f"venue-event-route-arrow ({key})", against, contrast(c[key], c[against]), GRAPHIC))
    return rows


def contrast_problems() -> list[Any]:
    from checks import Problem

    return [
        Problem("make_styles.py", f"{theme} {what}", f"contrast {ratio:.2f}:1 against {against}; needs {minimum}:1")
        for theme, what, against, ratio, minimum in contrast_report()
        if ratio < minimum
    ]


def check_committed() -> list[Any]:
    """Problems when the committed style files are not what this script writes."""
    from checks import Problem, display

    problems = []
    for path, text in files():
        if not path.exists():
            problems.append(Problem(display(path), "file", "is missing; run python3 Tools/MapPreview/make_styles.py"))
        elif path.read_text(encoding="utf-8") != text:
            problems.append(Problem(display(path), "file", "differs from make_styles.py; edit the script and run it"))
    return problems + contrast_problems()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--contrast", action="store_true", help="Print every label contrast ratio.")
    args = parser.parse_args()
    if args.contrast:
        for theme, what, against, ratio, minimum in contrast_report():
            print(f"{theme:5} {what:52} on {against:8} {ratio:5.2f}:1 {'ok' if ratio >= minimum else f'FAIL (needs {minimum})'}")
        return 0
    if args.check:
        problems = check_committed()
        for problem in problems:
            print(problem)
        return 1 if problems else 0
    for path, text in files():
        path.write_text(text, encoding="utf-8")
        print(f"wrote {path.relative_to(mapdata.PROJECT_ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
