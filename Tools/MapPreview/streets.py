"""The street map under the venue: `StreetsLight.json` and `StreetsDark.json`.

`make_styles.py` writes both files from the one layer list below.

The streets have one job: to show an attendee where they are and where a queue
stands relative to the water, the roads, the station and the buildings. They
take a dozen layers for it, because every street layer costs time in every
frame, also inside the venue, where the opaque site fill hides them all
(cominavi/cominavi#100). Each layer draws a whole class of features and picks
the colour and the width from the feature. Before adding a layer, try a `match`
in one of these.

There are no labels: the venue's own symbol layers name what the map shows.
Tunnels are left out: nobody in the street sees them.
"""

from __future__ import annotations

import math
from typing import Any

SOURCE = "openmaptiles"
TILES = "https://tiles.openstreetmap.us/vector/openmaptiles.json"

PALETTES: dict[str, dict[str, str]] = {
    "light": {
        "land": "hsl(30, 44%, 96%)",
        "green": "hsl(136, 35%, 88%)",
        "water": "hsl(211, 50%, 85%)",
        "plaza": "hsl(36, 24%, 90%)",
        "building": "hsl(30, 8%, 86%)",
        "buildingLine": "hsl(30, 8%, 76%)",
        "road": "hsl(0, 0%, 100%)",
        "roadLine": "hsl(30, 8%, 64%)",
        "expressway": "hsl(42, 70%, 82%)",
        "rail": "hsl(220, 8%, 55%)",
        "path": "hsl(30, 10%, 62%)",
    },
    "dark": {
        "land": "hsl(30, 18%, 10%)",
        "green": "hsl(136, 20%, 15%)",
        "water": "hsl(211, 41%, 20%)",
        "plaza": "hsl(30, 10%, 17%)",
        "building": "hsl(30, 5%, 19%)",
        "buildingLine": "hsl(30, 5%, 29%)",
        "road": "hsl(30, 5%, 38%)",
        "roadLine": "hsl(30, 8%, 7%)",
        "expressway": "hsl(38, 34%, 42%)",
        "rail": "hsl(220, 8%, 52%)",
        "path": "hsl(30, 8%, 44%)",
    },
}

ROADS = ["motorway", "trunk", "primary", "secondary", "tertiary", "busway", "minor", "service"]
# The road's width on the ground in metres, and in points at zoom 13, where the
# ground width would be a hairline.
ROAD_WIDTHS: dict[str, tuple[float, float]] = {
    "motorway": (10, 2.4),
    "trunk": (10, 2.4),
    "primary": (10, 2.2),
    "secondary": (9, 1.8),
    "tertiary": (7.5, 1.3),
    "service": (4, 0.4),
}
ROAD_WIDTH_OTHER = (5.5, 0.7)
RAMP_WIDTH = (5.5, 1.2)
CASING_POINTS = 1.5


def points_per_meter(zoom: float) -> float:
    """Screen points per metre at the venue (make_styles.POINTS_PER_METER_Z0)."""
    return 512 * 2**zoom / (40_075_016.686 * math.cos(math.radians(35.6304)))


def road_width(extra: float = 0) -> list[Any]:
    """`line-width`: the road's ground width from zoom 16 on.

    The stops are whole zooms, because MapLibre drops a stop between two when
    the width also depends on the feature.
    """

    def at(value: Any) -> list[Any]:
        match: list[Any] = ["match", ["get", "class"]]
        for name, width in ROAD_WIDTHS.items():
            match += [name, round(value(width) + extra, 2)]
        match.append(round(value(ROAD_WIDTH_OTHER) + extra, 2))
        return ["case", ["==", ["get", "ramp"], 1], round(value(RAMP_WIDTH) + extra, 2), match]

    return [
        "interpolate", ["exponential", 2], ["zoom"],
        13, at(lambda width: width[1]),
        16, at(lambda width: width[0] * points_per_meter(16)),
        21, at(lambda width: width[0] * points_per_meter(21)),
    ]  # fmt: skip


def layers(c: dict[str, str]) -> list[dict[str, Any]]:
    def layer(layer_id: str, kind: str, source_layer: str, filter_: Any = None, **rest: Any) -> dict[str, Any]:
        result = {"id": f"street-{layer_id}", "type": kind, "source": SOURCE, "source-layer": source_layer}
        if filter_ is not None:
            result["filter"] = filter_
        result.update(rest)
        return result

    def is_class(*classes: str) -> list[Any]:
        return ["match", ["get", "class"], list(classes), True, False]

    polygon = ["match", ["geometry-type"], ["Polygon", "MultiPolygon"], True, False]
    line = ["match", ["geometry-type"], ["LineString", "MultiLineString"], True, False]
    bridge = ["==", ["get", "brunnel"], "bridge"]
    surface = ["match", ["get", "brunnel"], ["bridge", "tunnel"], False, True]
    above_ground = ["!=", ["get", "brunnel"], "tunnel"]
    road_color = ["match", ["get", "class"], "motorway", c["expressway"], c["road"]]
    round_line = {"line-cap": "round", "line-join": "round"}
    # Wide roads over narrow ones, and an upper bridge over a lower one.
    rank = ["match", ["get", "class"], "motorway", 0.5, ["trunk", "primary"], 0.4, "secondary", 0.3, "tertiary", 0.2, 0]
    above = ["+", ["coalesce", ["get", "layer"], 0], rank]

    def road(suffix: str, where: Any, cap: str) -> list[dict[str, Any]]:
        filter_ = ["all", is_class(*ROADS), line, where]
        return [
            layer(
                f"{suffix}-casing", "line", "transportation", filter_,
                layout={"line-cap": cap, "line-join": "round"},
                paint={"line-color": c["roadLine"], "line-width": road_width(CASING_POINTS)},
            ),
            layer(
                suffix, "line", "transportation", filter_,
                layout={**round_line, "line-sort-key": above},
                paint={"line-color": road_color, "line-width": road_width()},
            ),
        ]  # fmt: skip

    return [
        {"id": "street-land", "type": "background", "paint": {"background-color": c["land"]}},
        layer("green", "fill", "landcover", is_class("grass", "wood"), paint={"fill-color": c["green"]}),
        layer("water", "fill", "water", above_ground, paint={"fill-color": c["water"]}),
        layer(
            "plaza", "fill", "transportation", ["all", is_class("pier", "path"), polygon, surface],
            paint={"fill-color": c["plaza"]},
        ),
        layer("building", "fill", "building", paint={"fill-color": c["building"], "fill-outline-color": c["buildingLine"]}),
        *road("road", surface, "round"),
        layer(
            "deck", "fill", "transportation", ["all", is_class("bridge", "pier", "path"), polygon, bridge],
            paint={"fill-color": c["plaza"]},
        ),
        *road("bridge", bridge, "butt"),
        # `service`: the sidings of the depot beside the venue, a dark patch.
        layer(
            "rail", "line", "transportation", ["all", is_class("rail", "transit"), line, above_ground, ["!", ["has", "service"]]],
            layout={"line-join": "round"},
            paint={"line-color": c["rail"], "line-width": ["interpolate", ["linear"], ["zoom"], 13, 1, 17, 2.5]},
        ),
        # Where people walk and queue: the same dashes as the venue's paths.
        layer(
            "path", "line", "transportation", ["all", is_class("path"), line, above_ground],
            minzoom=15,
            layout=round_line,
            paint={
                "line-color": c["path"],
                "line-width": ["interpolate", ["linear"], ["zoom"], 15, 0.8, 19, 2.4],
                "line-dasharray": [2, 1.5],
            },
        ),
    ]  # fmt: skip


def style(theme: str, glyphs: str) -> dict[str, Any]:
    return {
        "version": 8,
        "name": f"ComiNavi Streets {theme.capitalize()}",
        "metadata": {"cominavi:generatedBy": "Tools/MapPreview/make_styles.py"},
        "glyphs": glyphs,
        "sources": {SOURCE: {"type": "vector", "url": TILES}},
        "layers": layers(PALETTES[theme]),
    }
