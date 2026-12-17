"""Checks for the base map, the event layer, the registration and the tables.

Each check returns a list of `Problem`. `check.py` runs them from the command
line and `Scripts/check` runs that in CI; `serve.py` shows the same list in the
preview page.
"""

from __future__ import annotations

import math
from collections import Counter
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Sequence

import mapdata
from schema_lite import Registry, Validator, format_path

SCHEMA_IDS = {
    "basemap": "https://cominavi.net/schema/map/basemap.v1.schema.json",
    "event-layer": "https://cominavi.net/schema/map/event-layer.v1.schema.json",
    "registration": "https://cominavi.net/schema/map/registration.v1.schema.json",
}

# A table edge may touch the hall wall: the fit and the drawing round to the
# centimetre, so allow that much before a corner counts as outside.
INSIDE_TOLERANCE_METERS = 0.05
# Tables in a row share an edge. Two tables overlap when one reaches more
# than this far into the other, measured on the map in metres.
TABLE_OVERLAP_TOLERANCE_METERS = 0.05
# The stored residuals and RMS must agree with a refit of the stored points.
RESIDUAL_TOLERANCE_METERS = 0.05
MAX_DECIMALS = 7


@dataclass(frozen=True)
class Problem:
    file: str
    where: str
    message: str
    severity: str = "error"  # or "warning"

    def __str__(self) -> str:
        return f"{self.severity}: {self.file}: {self.where}: {self.message}"


_registry: Registry | None = None


def registry() -> Registry:
    global _registry
    if _registry is None:
        _registry = Registry.from_directory(mapdata.SCHEMA_DIR)
    return _registry


def display(path: Path | str) -> str:
    path = Path(path)
    try:
        return str(path.resolve().relative_to(mapdata.PROJECT_ROOT))
    except ValueError:
        return str(path)


def _where(document: Any, path: tuple[Any, ...]) -> str:
    """Name a feature by its id rather than its index, when it has one."""
    if len(path) >= 2 and path[0] == "features" and isinstance(path[1], int):
        try:
            feature_id = document["features"][path[1]]["properties"]["id"]
        except (KeyError, IndexError, TypeError):
            feature_id = None
        if isinstance(feature_id, str):
            rest = format_path(path[2:]) if len(path) > 2 else ""
            return f"{feature_id}" + (f" ({rest})" if rest else "")
    return format_path(path)


def schema_problems(kind: str, document: Any, file: str) -> list[Problem]:
    validator = Validator(registry(), SCHEMA_IDS[kind])
    seen: set[tuple[str, str]] = set()
    problems = []
    for path, message in validator.errors(document):
        key = (_where(document, path), message)
        if key not in seen:
            seen.add(key)
            problems.append(Problem(file, key[0], message))
    return problems


def _features(document: Any) -> list[dict[str, Any]]:
    features = document.get("features") if isinstance(document, dict) else None
    return [f for f in features if isinstance(f, dict)] if isinstance(features, list) else []


def _props(feature: dict[str, Any]) -> dict[str, Any]:
    props = feature.get("properties")
    return props if isinstance(props, dict) else {}


def _positions(geometry: Any) -> list[Sequence[float]]:
    if not isinstance(geometry, dict):
        return []
    coordinates = geometry.get("coordinates")
    kind = geometry.get("type")
    if kind == "Point":
        return [coordinates]
    if kind == "LineString":
        return list(coordinates or [])
    if kind == "Polygon":
        return [p for ring in coordinates or [] for p in ring]
    return []


def _decimals(value: float) -> int:
    text = repr(float(value))
    if "e" in text or "E" in text:
        return 0 if float(value) == 0 else 99
    return len(text.split(".")[1].rstrip("0")) if "." in text else 0


def geometry_problems(document: Any, file: str) -> list[Problem]:
    """Closed rings, counter-clockwise outer rings, at most 7 decimals."""
    problems = []
    for feature in _features(document):
        where = str(_props(feature).get("id", "?"))
        geometry = feature.get("geometry")
        landings = _props(feature).get("landings")
        extra = list(landings.values()) if isinstance(landings, dict) else []
        for position in _positions(geometry) + extra:
            if isinstance(position, list) and any(
                isinstance(v, (int, float)) and _decimals(v) > MAX_DECIMALS for v in position
            ):
                problems.append(Problem(file, where, f"position {position} has more than {MAX_DECIMALS} decimals"))
                break
        if isinstance(geometry, dict) and geometry.get("type") == "Polygon":
            rings = geometry.get("coordinates") or []
            for index, ring in enumerate(rings):
                if len(ring) >= 2 and ring[0] != ring[-1]:
                    problems.append(Problem(file, where, f"ring {index} is not closed"))
            if rings and len(rings[0]) >= 4 and mapdata.signed_area(rings[0]) < 0:
                problems.append(Problem(file, where, "outer ring is clockwise; RFC 7946 wants counter-clockwise"))
    return problems


def _ids(document: Any, cls: str | None = None) -> dict[str, dict[str, Any]]:
    """Features by string id; anything else is the schema's problem to report."""
    result: dict[str, dict[str, Any]] = {}
    for feature in _features(document):
        feature_id = _props(feature).get("id")
        if isinstance(feature_id, str) and (cls is None or _props(feature).get("class") == cls):
            result.setdefault(feature_id, feature)
    return result


def _unique_ids(document: Any, file: str) -> tuple[dict[str, dict[str, Any]], list[Problem]]:
    ids = Counter(i for i in (_props(f).get("id") for f in _features(document)) if isinstance(i, str))
    problems = [
        Problem(file, str(feature_id), f"id is used {count} times")
        for feature_id, count in ids.items()
        if feature_id is not None and count > 1
    ]
    return _ids(document), problems


# A hall's walls meet at right angles, to this many degrees (7 decimals of a
# coordinate move a corner by about 1 cm, about 0.01° over a hall's wall).
HALL_CORNER_TOLERANCE_DEGREES = 0.3
# Halls that are not drawn with right angles only, and why.
HALL_CORNER_EXCEPTIONS = {
    "hall.e7": "its outer side has a diagonal wall along the cut at the road",
    "hall.e8": "a trapezoid: two of its walls are diagonal",
}
# A registration transform keeps the official map's axes at right angles.
SHEAR_TOLERANCE_DEGREES = 0.2


def corner_angles(ring: Sequence[Sequence[float]]) -> list[float]:
    """The angle at each corner of a closed lng/lat ring, in degrees, measured
    in local metres (so a degree of longitude counts cos(latitude) of a degree
    of latitude)."""
    points = list(ring[:-1]) if len(ring) > 1 and list(ring[0]) == list(ring[-1]) else list(ring)
    frame = mapdata.LocalFrame(points[0][0], points[0][1])
    metres = [frame.to_meters(p[0], p[1]) for p in points]
    angles = []
    for i, here in enumerate(metres):
        before, after = metres[i - 1], metres[(i + 1) % len(metres)]
        u = (before[0] - here[0], before[1] - here[1])
        v = (after[0] - here[0], after[1] - here[1])
        angles.append(math.degrees(math.atan2(u[0] * v[1] - u[1] * v[0], u[0] * v[0] + u[1] * v[1])) % 360)
    return angles


def _hall_corner_problems(document: Any, file: str) -> list[Problem]:
    problems = []
    for feature in _features(document):
        props = _props(feature)
        geometry = feature.get("geometry")
        if props.get("class") != "hall" or props.get("id") in HALL_CORNER_EXCEPTIONS:
            continue
        if not isinstance(geometry, dict) or geometry.get("type") != "Polygon":
            continue
        for index, angle in enumerate(corner_angles(geometry["coordinates"][0])):
            off = min(abs(angle - 90), abs(angle - 270))
            if off > HALL_CORNER_TOLERANCE_DEGREES:
                problems.append(Problem(file, str(props.get("id")), f"corner {index} is {angle:.2f}°, {off:.2f}° from a right "
                                        f"angle: the walls are not square (more than {HALL_CORNER_TOLERANCE_DEGREES}°)"))
                break
    return problems


def _line_edges(line: Sequence[Sequence[float]]) -> Counter:
    return Counter(frozenset((tuple(a), tuple(b))) for a, b in zip(line, line[1:]))


def _hall_wall_problems(document: Any, file: str) -> list[Problem]:
    """The map draws a hall's `wall` lines and partitions, not its polygon:
    together they must be the polygon's ring, each edge once."""
    problems = []
    halls = _ids(document, "hall")
    drawn: dict[str, Counter] = {hall: Counter() for hall in halls}
    for feature in _features(document):
        props = _props(feature)
        if props.get("class") not in ("wall", "partition"):
            continue
        owners = [props.get("hall")] if props["class"] == "wall" else props.get("halls") or []
        for owner in owners:
            if owner not in halls:
                problems.append(Problem(file, str(props.get("id")), f"{owner!r} is not a hall in the base map"))
                continue
            if sorted(props.get("levels") or []) != sorted(_props(halls[owner]).get("levels") or []):
                problems.append(Problem(file, str(props.get("id")), f"is not on the levels of {owner!r}"))
            drawn[owner] += _line_edges(feature["geometry"]["coordinates"])
    for hall, edges in drawn.items():
        if edges != _line_edges(halls[hall]["geometry"]["coordinates"][0]):
            problems.append(Problem(file, hall, "its walls and partitions are not its outline"))
    return problems


def check_basemap(document: Any, file: str = "base map") -> list[Problem]:
    """Schema, unique ids, closed rings, and references that resolve."""
    problems = schema_problems("basemap", document, file)
    if problems:
        # The checks below read the fields the schema guards; report those first.
        return problems
    by_id, id_problems = _unique_ids(document, file)
    problems += id_problems
    problems += geometry_problems(document, file)
    problems += _hall_corner_problems(document, file)
    problems += _hall_wall_problems(document, file)

    for feature in _features(document):
        props = _props(feature)
        where = str(props.get("id", "?"))
        cls = props.get("class")
        levels = props.get("levels") if isinstance(props.get("levels"), list) else []
        if cls == "vertical" and isinstance(props.get("landings"), dict):
            extra = sorted(set(props["landings"]) - {_level_key(level) for level in levels})
            if extra:
                problems.append(Problem(file, where, f"has landings on level {extra}, which are not in its levels"))
        if cls == "doorway":
            connects = props.get("connects") or []
            for target in connects:
                other = by_id.get(target)
                if other is None:
                    problems.append(Problem(file, where, f"connects {target!r}, which is not in the base map"))
                elif _props(other).get("class") not in ("hall", "walkway"):
                    problems.append(
                        Problem(file, where, f"connects {target!r}, a {_props(other).get('class')}; expected a hall or walkway")
                    )
                else:
                    missing = sorted(set(levels) - set(_props(other).get("levels") or []))
                    if missing:
                        problems.append(Problem(file, where, f"is on level {missing}, but {target!r} is not"))
            if len(connects) == 2 and connects[0] == connects[1]:
                problems.append(Problem(file, where, "connects a feature to itself"))
        if cls == "label":
            target = props.get("labelFor")
            if isinstance(target, str) and target not in by_id:
                problems.append(Problem(file, where, f"labelFor {target!r} is not in the base map"))
        if cls == "site":
            sites = [f for f in _features(document) if _props(f).get("class") == "site"]
            if len(sites) > 1:
                problems.append(Problem(file, where, "the base map has more than one site"))
    halls = Counter(_props(f).get("hall") for f in _features(document) if _props(f).get("class") == "hall")
    for code, count in halls.items():
        if count > 1:
            problems.append(Problem(file, f"hall {code}", f"{count} hall features have this code"))
    problems += connectivity_problems(document, file)
    return _dedupe(problems)


# Connectivity ---------------------------------------------------------------
# Walkways join where their outlines come this close. A doorway must lie this
# close to each feature it connects, and a way up this close to a walkway or
# hall on each level it lists.
JOIN_TOLERANCE_METERS = 0.5
DOORWAY_TOLERANCE_METERS = 1.0
# A way up is a point at the middle of its flight, and a flight runs up to
# about 10 m, so each landing can be 5 m from the point.
VERTICAL_TOLERANCE_METERS = 5.0


def _space_lines(geometry: dict[str, Any]) -> tuple[list[Any], list[Any]]:
    """(polygon rings, open lines) of a walkway or hall geometry."""
    if geometry.get("type") == "Polygon":
        return geometry["coordinates"], []
    if geometry.get("type") == "LineString":
        return [], [geometry["coordinates"]]
    return [], []


def _point_to_space(point: Sequence[float], geometry: dict[str, Any]) -> float:
    rings, lines = _space_lines(geometry)
    if rings and mapdata.point_in_polygon(point, rings):
        return 0.0
    return mapdata.distance_to_rings_meters(point, rings + lines)


def _cross(p: Sequence[float], q: Sequence[float], r: Sequence[float]) -> float:
    return (q[0] - p[0]) * (r[1] - p[1]) - (q[1] - p[1]) * (r[0] - p[0])


def _edges(rings_and_lines: list[Any]) -> list[tuple[Sequence[float], Sequence[float]]]:
    return [(a, b) for line in rings_and_lines for a, b in zip(line, line[1:])]


def _space_distance(a: dict[str, Any], b: dict[str, Any]) -> float:
    """Shortest distance in metres between two walkway or hall geometries: 0 when
    they overlap or their edges cross."""
    a_rings, a_lines = _space_lines(a)
    b_rings, b_lines = _space_lines(b)
    for e1, e2 in _edges(a_rings + a_lines):
        for f1, f2 in _edges(b_rings + b_lines):
            if (_cross(e1, e2, f1) > 0) != (_cross(e1, e2, f2) > 0) and \
                    (_cross(f1, f2, e1) > 0) != (_cross(f1, f2, e2) > 0):
                return 0.0
    best = math.inf
    for point in (p for line in a_rings + a_lines for p in line):
        best = min(best, _point_to_space(point, b))
    for point in (p for line in b_rings + b_lines for p in line):
        best = min(best, _point_to_space(point, a))
    return best


def _level_key(level: Any) -> str:
    """The `landings` key for a level: 2 and 2.0 are both "2"."""
    return str(int(level)) if isinstance(level, (int, float)) and float(level).is_integer() else str(level)


def connectivity_problems(document: Any, file: str = "base map") -> list[Problem]:
    """Join the walkways and halls of each level into one network.

    On a level, two walkways join where they overlap or touch, and a doorway
    joins the two features it connects. A way up joins the walkway or hall it
    stands on at each of its levels (the nearest to its landing on that level,
    or to its point; a walkway wins a tie). A doorway away from a feature it connects
    is an error. A hall or walkway that the main network (the one with the most
    spaces other than street paths) does not reach, and a way up with nothing to stand on at one of its
    levels, are warnings: the map is still being drawn.
    """
    spaces = {
        _props(f)["id"]: f for f in _features(document)
        if _props(f).get("class") in ("walkway", "hall") and isinstance(f.get("geometry"), dict)
    }
    parent: dict[tuple[str, int], tuple[str, int]] = {}

    def find(node: tuple[str, int]) -> tuple[str, int]:
        parent.setdefault(node, node)
        while parent[node] != node:
            parent[node] = parent[parent[node]]
            node = parent[node]
        return node

    def union(a: tuple[str, int], b: tuple[str, int]) -> None:
        parent[find(a)] = find(b)

    for fid, feature in spaces.items():
        for level in _props(feature).get("levels") or []:
            find((fid, level))
    problems: list[Problem] = []

    walkways = [fid for fid, f in spaces.items() if _props(f).get("class") == "walkway"]
    for i, a in enumerate(walkways):
        for b in walkways[i + 1:]:
            shared = set(_props(spaces[a]).get("levels") or []) & set(_props(spaces[b]).get("levels") or [])
            if shared and _space_distance(spaces[a]["geometry"], spaces[b]["geometry"]) <= JOIN_TOLERANCE_METERS:
                for level in shared:
                    union((a, level), (b, level))

    for feature in _features(document):
        props = _props(feature)
        where = str(props.get("id", "?"))
        geometry = feature.get("geometry") or {}
        if geometry.get("type") != "Point":
            continue
        point = geometry["coordinates"]
        levels = props.get("levels") or []
        if props.get("class") == "doorway":
            targets = [t for t in props.get("connects") or [] if t in spaces]
            for target in targets:
                distance = _point_to_space(point, spaces[target]["geometry"])
                if distance > DOORWAY_TOLERANCE_METERS:
                    problems.append(Problem(file, where, f"is {distance:.1f} m from {target!r}, which it connects"))
            if len(targets) == 2:
                for level in set(levels) & set(_props(spaces[targets[0]]).get("levels") or []) & \
                        set(_props(spaces[targets[1]]).get("levels") or []):
                    union((targets[0], level), (targets[1], level))
        elif props.get("class") == "vertical":
            # One landing per level: the nearest walkway or hall within reach (a
            # walkway wins a tie). A way up joins floors, never two spaces on one floor.
            ends = []
            landings = props.get("landings") if isinstance(props.get("landings"), dict) else {}
            for level in levels:
                # A landing, where the feature has one for this level, stands in for the point.
                at = landings.get(_level_key(level), point)
                near = sorted(
                    (_point_to_space(at, f["geometry"]), _props(f).get("class") != "walkway", fid)
                    for fid, f in spaces.items() if level in (_props(f).get("levels") or [])
                )
                near = [n for n in near if n[0] <= VERTICAL_TOLERANCE_METERS]
                if near:
                    ends.append((near[0][2], level))
                else:
                    problems.append(Problem(file, where, f"has no walkway or hall within "
                                            f"{VERTICAL_TOLERANCE_METERS:g} m on level {level}", "warning"))
            for a, b in zip(ends, ends[1:]):
                union(a, b)

    groups: dict[tuple[str, int], list[tuple[str, int]]] = {}
    for node in list(parent):
        groups.setdefault(find(node), []).append(node)
    if len(groups) > 1:
        # Street paths (kind "path") do not count: they can outnumber the venue's spaces.
        main = max(groups.values(), key=lambda members: (
            sum(_props(spaces[fid]).get("kind") != "path" for fid, _ in members), len(members)))
        for members in sorted(groups.values(), key=lambda m: sorted(m)):
            if members is main:
                continue
            names = ", ".join(f"{fid} ({level}F)" for fid, level in sorted(members))
            problems.append(Problem(file, f"level {sorted({level for _, level in members})}",
                                    f"not reached from the main network ({len(main)} spaces): {names}", "warning"))
    return problems


def check_event_layer(document: Any, file: str = "event layer", basemap: Any = None,
                      surroundings: "Surroundings | None" = None) -> list[Problem]:
    """Schema, a source with url or document+page and a checkedOn on every
    feature and ticket, references to the base map and other routes, and the
    shape of each route (`route_shape_problems`). With `surroundings`
    (OpenStreetMap around the venue), also the queue and outdoor areas against
    the roads, buildings and street bearings (`surroundings_problems`)."""
    schema = schema_problems("event-layer", document, file)
    problems = list(schema)
    # Every feature and ticket needs a source and a date: say so plainly, even
    # when the schema has other complaints.
    tickets_list = document.get("tickets") if isinstance(document, dict) else None
    for index, ticket in enumerate(tickets_list if isinstance(tickets_list, list) else []):
        if isinstance(ticket, dict):
            problems += _source_problems(ticket, file, f"tickets[{index}] ({ticket.get('id', '?')})")
    for feature in _features(document):
        problems += _source_problems(_props(feature), file, str(_props(feature).get("id", "?")))
    if schema:
        return _dedupe(problems)

    by_id, id_problems = _unique_ids(document, file)
    problems += id_problems
    problems += geometry_problems(document, file)
    base_ids = _ids(basemap) if basemap is not None else {}
    tickets = {t["id"] for t in document["tickets"]}
    days = {d["day"] for d in document["days"]}

    for feature in _features(document):
        props = _props(feature)
        where = str(props.get("id", "?"))
        for ticket in props.get("tickets") or []:
            if ticket not in tickets:
                problems.append(Problem(file, where, f"ticket {ticket!r} is not in tickets"))
        for day in props.get("days") or []:
            if days and day not in days:
                problems.append(Problem(file, where, f"day {day} is not in days"))
        if props.get("from") and props.get("until") and props["from"] >= props["until"]:
            problems.append(Problem(file, where, f"from {props['from']} is not before until {props['until']}"))
        cls = props.get("class")
        if cls == "hallUse" and basemap is not None:
            hall = base_ids.get(props.get("hall"))
            if hall is None or _props(hall).get("class") != "hall":
                problems.append(Problem(file, where, f"hall {props.get('hall')!r} is not a hall in the base map"))
        if cls == "route":
            target = props.get("continuesTo")
            if target is not None:
                nxt = by_id.get(target)
                if nxt is None or _props(nxt).get("class") != "route":
                    problems.append(Problem(file, where, f"continuesTo {target!r} is not a route in this file"))
                elif _props(nxt).get("levels") == props.get("levels"):
                    problems.append(Problem(file, where, f"continuesTo {target!r} is on the same level"))
                if "via" not in props:
                    problems.append(Problem(file, where, "has continuesTo but no via"))
            via = props.get("via")
            if via is not None and basemap is not None:
                vertical = base_ids.get(via)
                if vertical is None or _props(vertical).get("class") != "vertical":
                    problems.append(Problem(file, where, f"via {via!r} is not a vertical in the base map"))
                else:
                    joined = set(_props(vertical).get("levels") or [])
                    needed = set(props.get("levels") or [])
                    if target in by_id:
                        needed |= set(_props(by_id[target]).get("levels") or [])
                    if not needed <= joined:
                        problems.append(Problem(file, where, f"via {via!r} does not join levels {sorted(needed)}"))
                    problems += _landing_problems(feature, by_id.get(target), _props(vertical), file)
    base_ok = basemap is not None and not schema_problems("basemap", basemap, file)
    problems += route_shape_problems(document, file, basemap if base_ok else None)
    if base_ok:
        problems += event_fit_problems(document, basemap, file)
    if surroundings is not None:
        problems += surroundings_problems(document, file, basemap if base_ok else None, surroundings)
    return _dedupe(problems)


# The app draws a route's "Stairs to 2F" mark at the landing of its `via` on
# each level (EventLayerFeatures.routeLinks): the route must run into it.
LANDING_TOLERANCE_METERS = 1.0


def _landing_problems(feature: dict[str, Any], nxt: dict[str, Any] | None, vertical: dict[str, Any],
                      file: str) -> list[Problem]:
    """A segment with a `via` ends at the via's landing on its level, and the
    segment it continues to starts at the landing on that one's level."""
    landings = vertical.get("landings")
    if not isinstance(landings, dict):
        return []
    via = _props(feature).get("via")
    problems: list[Problem] = []
    ends = [(feature, -1, "ends")]
    if nxt is not None:
        ends.append((nxt, 0, "starts"))
    for segment, index, verb in ends:
        levels = _props(segment).get("levels") or []
        landing = landings.get(_level_key(levels[0])) if levels else None
        geometry = segment.get("geometry")
        if landing is None or not isinstance(geometry, dict) or geometry.get("type") != "LineString":
            continue
        gap = mapdata.distance_meters(geometry["coordinates"][index], landing)
        if gap > LANDING_TOLERANCE_METERS:
            problems.append(Problem(
                file, str(_props(segment).get("id", "?")),
                f"{verb} {gap:.1f} m from the landing of {via!r} on level {levels[0]}, where the map "
                f"draws its floor-change mark"))
    return problems


# Event layer on the base map ---------------------------------------------------
# An entrance sits on a walkway, or this close to a doorway or a walkway's edge.
ENTRANCE_TOLERANCE_METERS = 3.0
# A queue area or a route may reach this far into a hall, or past the walkways
# into a building, before it counts: the two files are traced separately.
OVERLAP_TOLERANCE_METERS = 1.0
SAMPLE_STEP_METERS = 2.0
EDGE_STEP_METERS = 0.5
# Area kinds that are rooms or parts of the venue's buildings: they lie inside
# the base map's halls, buildings and walkways. The other kinds may be outdoors.
INDOOR_AREA_KINDS = ("changingRoom", "closed", "corporate", "firstAid")
# An indoor area farther than this from every building of the base map is in a
# building that the base map does not draw (the TFT building): a warning.
OTHER_BUILDING_METERS = 100.0


def _along(a: Sequence[float], b: Sequence[float], step: float) -> list[Sequence[float]]:
    """a, then points every `step` metres towards b (b itself not included)."""
    n = max(1, math.ceil(mapdata.distance_meters(a, b) / step))
    return [(a[0] + (b[0] - a[0]) * i / n, a[1] + (b[1] - a[1]) * i / n) for i in range(n)]


def _polygons(basemap: Any, cls: str, level: int) -> list[tuple[str, Any]]:
    """(id, rings) of the polygons of a class on a level; for walkways (id,
    geometry), lines too."""
    return [
        (_props(f).get("id", "?"), f["geometry"] if cls == "walkway" else f["geometry"]["coordinates"])
        for f in _features(basemap)
        if _props(f).get("class") == cls and level in (_props(f).get("levels") or [])
        and isinstance(f.get("geometry"), dict)
        and f["geometry"].get("type") in (("Polygon", "LineString") if cls == "walkway" else ("Polygon",))
    ]


def _interior_samples(rings: Any) -> list[Sequence[float]]:
    """Points every 0.5 m along a polygon's outline and a grid inside it."""
    outer = rings[0]
    frame = mapdata.LocalFrame(*outer[0])
    meters = [frame.to_meters(*p) for p in outer]
    xs, ys = [m[0] for m in meters], [m[1] for m in meters]
    points = []
    for a, b in zip(outer, outer[1:]):
        points += _along(a, b, EDGE_STEP_METERS)
    y = min(ys) + SAMPLE_STEP_METERS / 2
    while y < max(ys):
        x = min(xs) + SAMPLE_STEP_METERS / 2
        while x < max(xs):
            point = frame.to_degrees(x, y)
            if mapdata.point_in_polygon(point, rings):
                points.append(point)
            x += SAMPLE_STEP_METERS
        y += SAMPLE_STEP_METERS
    return points


def _outside(point: Sequence[float], spaces: dict[str, list[tuple[str, Any]]]) -> float:
    """Metres from a point to the nearest hall, building or walkway; 0 inside one."""
    return min([0.0 if mapdata.point_in_polygon(point, rings) else mapdata.distance_to_rings_meters(point, rings)
                for _, rings in spaces["hall"] + spaces["building"]]
               + [_point_to_space(point, w) for _, w in spaces["walkway"]], default=math.inf)


def _blocked(point: Sequence[float], level: int, spaces: dict[str, list[tuple[str, Any]]]) -> tuple[str, float] | None:
    """(hall or building id, metres) when a point is inside a hall, or inside a
    building and off its walkways, by more than OVERLAP_TOLERANCE_METERS."""
    for hid, rings in spaces["hall"]:
        if mapdata.point_in_polygon(point, rings):
            depth = mapdata.distance_to_rings_meters(point, rings)
            if depth > OVERLAP_TOLERANCE_METERS:
                return hid, depth
    for bid, rings in spaces["building"]:
        if mapdata.point_in_polygon(point, rings):
            # How far in: to the building's wall or to the nearest walkway.
            off = min([mapdata.distance_to_rings_meters(point, rings)]
                      + [_point_to_space(point, w) for _, w in spaces["walkway"]])
            if off > OVERLAP_TOLERANCE_METERS:
                return bid, off
    return None


def event_fit_problems(document: Any, basemap: Any, file: str = "event layer") -> list[Problem]:
    """Whether the event layer sits on the base map, level by level.

    - An entrance is on a walkway, or within 3 m of a doorway or a walkway's
      edge. In open ground (outside every building) it is a warning: the base
      map does not draw the ground outside the buildings yet.
    - A queue area, and an area of an outdoor kind (cosplay, ticket exchange,
      other), does not reach into a hall, or into a building off its walkways,
      by more than 1 m.
    - An area of an indoor kind (changing room, closed, corporate, first aid)
      lies inside the halls, buildings and walkways, to within 1 m. When all of it is more
      than 100 m from them, it is in a building that the base map does not
      draw: a warning.
    - A route, every 0.5 m along it, is on a walkway or in open ground, in the
      same way; one problem per vertex and the segment after it, at its
      deepest point.
    (A route's `via` is checked with the other references.)
    """
    problems: list[Problem] = []
    doorways = [f for f in _features(basemap) if _props(f).get("class") == "doorway"]
    cache: dict[int, dict[str, list[tuple[str, Any]]]] = {}

    def spaces(level: int) -> dict[str, list[tuple[str, Any]]]:
        if level not in cache:
            cache[level] = {cls: _polygons(basemap, cls, level) for cls in ("hall", "building", "walkway")}
        return cache[level]

    for feature in _features(document):
        props = _props(feature)
        where = str(props.get("id", "?"))
        geometry = feature.get("geometry")
        if not isinstance(geometry, dict):
            continue
        for level in props.get("levels") or []:
            here = spaces(level)
            if props.get("class") == "entrance" and geometry.get("type") == "Point":
                point = geometry["coordinates"]
                near = min(
                    [mapdata.distance_meters(point, d["geometry"]["coordinates"]) for d in doorways
                     if level in (_props(d).get("levels") or [])]
                    + [_point_to_space(point, w) for _, w in here["walkway"]],
                    default=math.inf)
                if near <= ENTRANCE_TOLERANCE_METERS:
                    continue
                inside = [i for i, rings in here["hall"] + here["building"] if mapdata.point_in_polygon(point, rings)]
                if inside:
                    problems.append(Problem(file, where, f"is inside {inside[0]!r} on level {level}, {near:.1f} m from "
                                            "the nearest doorway or walkway"))
                else:
                    problems.append(Problem(file, where, f"is in open ground on level {level}, {near:.1f} m from the "
                                            "nearest doorway or walkway", "warning"))
            elif (props.get("class") == "area" and props.get("kind") in INDOOR_AREA_KINDS
                  and geometry.get("type") == "Polygon"):
                distances = [_outside(point, here) for point in _interior_samples(geometry["coordinates"])]
                if distances and min(distances) > OTHER_BUILDING_METERS:
                    problems.append(Problem(file, where, f"is {min(distances):.0f} m from the base map's buildings on "
                                            f"level {level}: a building that the base map does not draw?", "warning"))
                elif distances and max(distances) > OVERLAP_TOLERANCE_METERS:
                    problems.append(Problem(file, where, f"reaches {max(distances):.1f} m outside the halls, "
                                            f"buildings and walkways on level {level}"))
            elif props.get("class") in ("queueArea", "area") and geometry.get("type") == "Polygon":
                worst: dict[str, float] = {}
                for point in _interior_samples(geometry["coordinates"]):
                    hit = _blocked(point, level, here)
                    if hit:
                        worst[hit[0]] = max(worst.get(hit[0], 0.0), hit[1])
                for target, depth in sorted(worst.items()):
                    problems.append(Problem(file, where, f"reaches {depth:.1f} m into {target!r} on level {level}"))
            elif props.get("class") == "route" and geometry.get("type") == "LineString":
                line = geometry["coordinates"]
                for index, (a, b) in enumerate(zip(line, line[1:] + [None])):
                    # The deepest point of the vertex and the segment after it.
                    worst = None
                    for step, point in enumerate([a] if b is None else _along(a, b, EDGE_STEP_METERS)):
                        hit = _blocked(point, level, here)
                        if hit and (worst is None or hit[1] > worst[1][1]):
                            worst = (step, hit)
                    if worst:
                        at = f"vertex {index}" if worst[0] == 0 else f"the segment after vertex {index}"
                        problems.append(Problem(file, where, f"{at} is {worst[1][1]:.1f} m inside {worst[1][0]!r} "
                                                f"on level {level}, off the walkways"))
    return problems


# Route and area shapes -----------------------------------------------------------
# Two vertices of a route closer than this are one: a duplicate.
DUPLICATE_VERTEX_METERS = 0.5
# A route that turns by more than this, with a leg shorter than the next
# value on either side, doubles back: a spike, not a corner.
REVERSAL_DEGREES = 100.0
REVERSAL_LEG_METERS = 12.0
# A turn sharper than this goes back the way it came, whatever its legs.
U_TURN_DEGREES = 150.0
# Three or more turns in a row, each sharper than this, each the other way,
# with legs shorter than the next value between them, are a zigzag. A street
# crossing (a turn, the crossing, a turn back) has only two.
ZIGZAG_DEGREES = 30.0
ZIGZAG_LEG_METERS = 25.0
ZIGZAG_TURNS = 3
# An area edge at least this long should run along a street, a wall or a
# parking lot edge within the next distance, to within the next angle.
AREA_EDGE_METERS = 5.0
AREA_EDGE_NEIGHBOUR_METERS = 30.0
AREA_EDGE_DEGREES = 10.0
# An edge this close to north-south or east-west is drawn along the axes.
AXIS_DEGREES = 1.0
# Half the width of a road whose `width` and `lanes` OpenStreetMap does not
# give, in metres, by `highway`.
ROAD_HALF_WIDTHS = {
    "motorway": 7.0, "trunk": 7.0, "primary": 6.0, "secondary": 5.0, "tertiary": 4.0,
    "unclassified": 3.0, "residential": 3.0, "living_street": 2.5, "service": 2.5,
}
LANE_METERS = 3.25
# Service roads that are part of a parking lot or the way into one: a queue on
# a parking lot stands on its aisles.
IGNORED_SERVICE_ROADS = ("parking_aisle", "driveway")
# Area kinds that stand in the open, as a queue does.
OUTDOOR_AREA_KINDS = ("cosplay", "ticketExchange", "other")


def _bearing(frame: mapdata.LocalFrame, a: Sequence[float], b: Sequence[float]) -> float:
    ax, ay = frame.to_meters(a[0], a[1])
    bx, by = frame.to_meters(b[0], b[1])
    return math.degrees(math.atan2(bx - ax, by - ay)) % 360


def _turn(first: float, second: float) -> float:
    """Signed turn in degrees from bearing `first` to bearing `second`, -180 to 180."""
    return (second - first + 180) % 360 - 180


def route_shape_problems(document: Any, file: str = "event layer", basemap: Any = None) -> list[Problem]:
    """A route draws as a clean line: no duplicate vertex, no spike where it
    doubles back within a few metres, no U-turn, no zigzag. With the base map, also no
    spike where a segment meets the stairs, escalator or elevator in its `via`:
    the direction from one landing to the other is the leg between the two
    segments."""
    problems: list[Problem] = []
    routes = {_props(f).get("id"): f for f in _features(document)
              if _props(f).get("class") == "route" and isinstance(f.get("geometry"), dict)
              and f["geometry"].get("type") == "LineString"}
    verticals = {_props(f).get("id"): _props(f) for f in _features(basemap) if _props(f).get("class") == "vertical"} \
        if basemap is not None else {}
    for rid, feature in routes.items():
        line = feature["geometry"]["coordinates"]
        where = str(rid)
        if len(line) < 2:
            continue
        frame = mapdata.LocalFrame(*line[0][:2])
        for index, (a, b) in enumerate(zip(line, line[1:])):
            if mapdata.distance_meters(a, b) < DUPLICATE_VERTEX_METERS:
                problems.append(Problem(file, where, f"vertex {index + 1} repeats vertex {index} "
                                        f"({mapdata.distance_meters(a, b):.2f} m apart)"))
        # Legs without the duplicates, so a repeat does not hide a turn.
        points = [line[0]]
        indices = [0]
        for index, point in enumerate(line[1:], start=1):
            if mapdata.distance_meters(points[-1], point) >= DUPLICATE_VERTEX_METERS:
                points.append(point)
                indices.append(index)
        legs = [(_bearing(frame, a, b), mapdata.distance_meters(a, b)) for a, b in zip(points, points[1:])]
        turns = []
        for k in range(1, len(legs)):
            turn = _turn(legs[k - 1][0], legs[k][0])
            turns.append((indices[k], turn, legs[k - 1][1], legs[k][1]))
            if abs(turn) > U_TURN_DEGREES or (abs(turn) > REVERSAL_DEGREES
                                              and min(legs[k - 1][1], legs[k][1]) < REVERSAL_LEG_METERS):
                problems.append(Problem(file, where, f"doubles back at vertex {indices[k]}: it turns {abs(turn):.0f}° "
                                        f"after {legs[k - 1][1]:.1f} m and goes on for {legs[k][1]:.1f} m"))
        run: list[tuple[int, float, float, float]] = []
        for item in turns + [None]:
            joined = (item is not None and abs(item[1]) > ZIGZAG_DEGREES and run
                      and (item[1] > 0) != (run[-1][1] > 0) and item[2] < ZIGZAG_LEG_METERS)
            if joined:
                run.append(item)
                continue
            if len(run) >= ZIGZAG_TURNS:
                problems.append(Problem(file, where, f"zigzags from vertex {run[0][0]} to vertex {run[-1][0]}: "
                                        f"{len(run)} turns of more than {ZIGZAG_DEGREES:.0f}°, each the other way"))
            run = [item] if item is not None and abs(item[1]) > ZIGZAG_DEGREES else []
        # Where a segment meets its stairs and the next segment.
        props = _props(feature)
        vertical = verticals.get(props.get("via"))
        following = routes.get(props.get("continuesTo"))
        landings = (vertical or {}).get("landings") or {}
        if following is None or not props.get("levels") or not _props(following).get("levels"):
            continue
        here, there = landings.get(str(props["levels"][0])), landings.get(str(_props(following)["levels"][0]))
        if here is None or there is None:
            continue
        stairs = (_bearing(frame, here, there), mapdata.distance_meters(here, there))
        next_line = following["geometry"]["coordinates"]
        checks_at = [((legs[-1] if legs else None), stairs, f"where it meets {props['via']!r}"),
                     (stairs, (_bearing(frame, next_line[0], next_line[1]), mapdata.distance_meters(next_line[0], next_line[1]))
                      if len(next_line) > 1 else None, f"where {props['via']!r} meets {props['continuesTo']!r}")]
        for before, after, at in checks_at:
            if before is None or after is None:
                continue
            turn = _turn(before[0], after[0])
            if abs(turn) > U_TURN_DEGREES or (abs(turn) > REVERSAL_DEGREES
                                              and min(before[1], after[1]) < REVERSAL_LEG_METERS):
                problems.append(Problem(file, where, f"doubles back {at}: it turns {abs(turn):.0f}° between legs of "
                                        f"{before[1]:.1f} m and {after[1]:.1f} m"))
    return problems


@dataclass
class Surroundings:
    """OpenStreetMap ways around the venue in local metres
    (`mapdata.OSM_CONTEXT`): ground-level roads with half their width, building
    rings, and every edge of roads, buildings, parking lots and the coastline
    with its bearing."""

    frame: mapdata.LocalFrame
    roads: list[tuple[str, float, list[tuple[float, float]]]]
    buildings: list[tuple[str, list[tuple[float, float]]]]
    edges: list[tuple[tuple[float, float], tuple[float, float], float]]

    @staticmethod
    def load(path: Path | None = None) -> "Surroundings":
        data = mapdata.load_json(path or mapdata.OSM_CONTEXT)
        ways = data["ways"]
        first = ways[0]["coordinates"][0]
        frame = mapdata.LocalFrame(first[0], first[1])
        roads, buildings, edges = [], [], []
        for way in ways:
            local = [frame.to_meters(p[0], p[1]) for p in way["coordinates"]]
            name = f"{way.get('highway') or way['kind']} (OSM way {way['id']})"
            ground = way.get("layer") in (None, "0") and "bridge" not in way and "tunnel" not in way
            if way["kind"] == "road" and ground and way.get("highway") != "pedestrian" \
                    and way.get("service") not in IGNORED_SERVICE_ROADS:
                roads.append((name, _road_half_width(way), local))
            if way["kind"] == "building" and len(local) >= 4 and local[0] == local[-1] \
                    and way.get("building") != "roof":
                buildings.append((f"building (OSM way {way['id']})", local))
            for a, b in zip(local, local[1:]):
                if math.hypot(b[0] - a[0], b[1] - a[1]) > 0.5:
                    edges.append((a, b, math.degrees(math.atan2(b[0] - a[0], b[1] - a[1])) % 180))
        return Surroundings(frame, roads, buildings, edges)


def _road_half_width(way: dict[str, Any]) -> float:
    try:
        return float(str(way["width"]).split()[0]) / 2
    except (KeyError, ValueError):
        pass
    try:
        return int(way["lanes"]) * LANE_METERS / 2
    except (KeyError, ValueError):
        pass
    highway = str(way.get("highway", "service")).removesuffix("_link")
    return ROAD_HALF_WIDTHS.get(highway, ROAD_HALF_WIDTHS["service"])


def _segment_distance(p: tuple[float, float], a: tuple[float, float], b: tuple[float, float]) -> float:
    dx, dy = b[0] - a[0], b[1] - a[1]
    length2 = dx * dx + dy * dy
    t = 0.0 if length2 == 0 else max(0.0, min(1.0, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / length2))
    return math.hypot(a[0] + t * dx - p[0], a[1] + t * dy - p[1])


def _local_ring_contains(point: tuple[float, float], ring: list[tuple[float, float]]) -> bool:
    return mapdata.point_in_polygon(point, [ring])


def surroundings_problems(document: Any, file: str = "event layer", basemap: Any = None,
                          surroundings: Surroundings | None = None) -> list[Problem]:
    """Warnings for the queue areas and the outdoor areas (cosplay, ticket
    exchange, other) on level 1, against OpenStreetMap around the venue:

    - an area on a road (a sample point within half the road's width of a
      ground-level road, other than a parking aisle or a driveway);
    - an area more than 1 m into a building that the base map does not draw,
      unless it surrounds the whole building (a kiosk, a toilet block);
    - an edge drawn along the longitude and latitude axes, or an edge that is
      neither parallel nor at right angles, to within 10°, to any street, wall,
      parking lot edge or shore within 30 m (the base map's buildings, halls
      and walkways count too).
    """
    surroundings = surroundings or Surroundings.load()
    frame = surroundings.frame
    problems: list[Problem] = []
    base_rings: list[list[tuple[float, float]]] = []
    base_edges: list[tuple[tuple[float, float], tuple[float, float], float]] = []
    for feature in _features(basemap):
        props = _props(feature)
        geometry = feature.get("geometry") or {}
        if props.get("class") not in ("building", "hall", "walkway", "site"):
            continue
        rings, lines = _space_lines(geometry)
        for line in rings + lines:
            local = [frame.to_meters(p[0], p[1]) for p in line]
            if props.get("class") in ("building", "hall") and line in rings:
                base_rings.append(local)
            for a, b in zip(local, local[1:]):
                if math.hypot(b[0] - a[0], b[1] - a[1]) > 0.5:
                    base_edges.append((a, b, math.degrees(math.atan2(b[0] - a[0], b[1] - a[1])) % 180))
    edges = surroundings.edges + base_edges

    for feature in _features(document):
        props = _props(feature)
        geometry = feature.get("geometry") or {}
        outdoor = props.get("class") == "queueArea" or (props.get("class") == "area" and props.get("kind") in OUTDOOR_AREA_KINDS)
        if not outdoor or geometry.get("type") != "Polygon" or 1 not in (props.get("levels") or []):
            continue
        where = str(props.get("id", "?"))
        rings = geometry["coordinates"]
        samples = [frame.to_meters(p[0], p[1]) for p in _interior_samples(rings)]
        xs, ys = [s[0] for s in samples], [s[1] for s in samples]
        box = (min(xs) - 10, min(ys) - 10, max(xs) + 10, max(ys) + 10)

        def near(points: list[tuple[float, float]]) -> bool:
            """Whether the bounding box of `points` meets the area's, grown by 10 m."""
            xs, ys = [p[0] for p in points], [p[1] for p in points]
            return min(xs) <= box[2] and max(xs) >= box[0] and min(ys) <= box[3] and max(ys) >= box[1]

        for name, half, line in surroundings.roads:
            if not near(line):
                continue
            # Each segment with its box grown by half the road's width.
            segments = [(a, b, min(a[0], b[0]) - half, min(a[1], b[1]) - half, max(a[0], b[0]) + half,
                         max(a[1], b[1]) + half) for a, b in zip(line, line[1:])]
            hits = sum(1 for s in samples if any(x0 <= s[0] <= x1 and y0 <= s[1] <= y1 and _segment_distance(s, a, b) < half
                                                 for a, b, x0, y0, x1, y1 in segments))
            if hits:
                problems.append(Problem(file, where, f"stands on the {name}: {hits} of its sample points are on the "
                                        "road. A queue stands on a sidewalk, a plaza or a parking lot", "warning"))
        local_rings = [[frame.to_meters(p[0], p[1]) for p in ring] for ring in rings]
        for name, ring in surroundings.buildings:
            # A kiosk or a toilet block that the area surrounds is not in the way.
            if not near(ring) or all(mapdata.point_in_polygon(p, local_rings) for p in ring):
                continue
            depth = max([min(_segment_distance(s, a, b) for a, b in zip(ring, ring[1:]))
                         for s in samples if _local_ring_contains(s, ring)
                         and not any(_local_ring_contains(s, base) for base in base_rings)], default=0.0)
            if depth > OVERLAP_TOLERANCE_METERS:
                problems.append(Problem(file, where, f"reaches {depth:.1f} m into the {name}", "warning"))
        outer = [frame.to_meters(p[0], p[1]) for p in rings[0]]
        for index, (a, b) in enumerate(zip(outer, outer[1:])):
            length = math.hypot(b[0] - a[0], b[1] - a[1])
            if length < AREA_EDGE_METERS:
                continue
            bearing = math.degrees(math.atan2(b[0] - a[0], b[1] - a[1])) % 180
            middle = ((a[0] + b[0]) / 2, (a[1] + b[1]) / 2)
            off = min([abs((bearing - e[2] + 45) % 90 - 45) for e in edges
                       if _segment_distance(middle, e[0], e[1]) < AREA_EDGE_NEIGHBOUR_METERS], default=None)
            axis = min(bearing % 90, 90 - bearing % 90) < AXIS_DEGREES
            if axis and (off is None or off > AXIS_DEGREES):
                problems.append(Problem(file, where, f"edge {index} ({length:.0f} m) runs along a longitude or "
                                        "latitude line: draw it along the streets and walls", "warning"))
            elif off is not None and off > AREA_EDGE_DEGREES:
                problems.append(Problem(file, where, f"edge {index} ({length:.0f} m, bearing {bearing:.0f}°) is "
                                        f"{off:.0f}° off the lines of every street, wall and shore within "
                                        f"{AREA_EDGE_NEIGHBOUR_METERS:.0f} m", "warning"))
    return problems


def _source_problems(item: dict[str, Any], file: str, where: str) -> list[Problem]:
    """The schema says the same; this keeps the message plain for #81's editors."""
    problems = []
    source = item.get("source")
    if not isinstance(source, dict):
        problems.append(Problem(file, where, "has no source"))
    elif not source.get("url") and not (source.get("document") and source.get("page")):
        problems.append(Problem(file, where, "source needs a url, or a document and a page"))
    if not item.get("checkedOn"):
        problems.append(Problem(file, where, "has no checkedOn date"))
    return problems


def _check_fit(part: dict[str, Any], file: str, where: str) -> list[Problem]:
    """Stored residuals, RMS and matrix agree with a refit of the control points
    (`mapdata.fit_orthogonal`), and the matrix has no shear."""
    problems: list[Problem] = []
    points = part.get("controlPoints") or []
    try:
        fit = mapdata.fit_orthogonal([p["map"] for p in points], [p["lngLat"] for p in points])
    except (KeyError, TypeError, ValueError) as error:
        problems.append(Problem(file, where, f"cannot refit the control points: {error}"))
        return problems
    for point, residual in zip(points, fit["residualsMeters"]):
        stored = point.get("residualMeters")
        if isinstance(stored, (int, float)) and abs(stored - residual) > RESIDUAL_TOLERANCE_METERS:
            problems.append(
                Problem(file, where, f"point {point.get('label')!r} stores residual {stored} m; the refit gives {residual:.2f} m")
            )
    stored_rms = part.get("rmsMeters")
    if isinstance(stored_rms, (int, float)) and abs(stored_rms - fit["rmsMeters"]) > RESIDUAL_TOLERANCE_METERS:
        problems.append(Problem(file, where, f"rmsMeters is {stored_rms}; the refit gives {fit['rmsMeters']:.2f}"))
    transform = part.get("transform")
    if isinstance(transform, list) and len(transform) == 6 and all(isinstance(v, (int, float)) for v in transform):
        shear = mapdata.shear_degrees(transform)
        if shear > SHEAR_TOLERANCE_DEGREES:
            problems.append(Problem(file, where, f"transform shears the map by {shear:.2f}° (more than "
                                    f"{SHEAR_TOLERANCE_DEGREES}°): the map's axes must stay at right angles"))
    if isinstance(transform, list) and len(transform) == 6:
        # The stored matrix must place every point where the refit does.
        for point in points:
            stored_at = mapdata.apply_transform(transform, *point["map"])
            refit_at = mapdata.apply_transform(fit["transform"], *point["map"])
            if mapdata.distance_meters(stored_at, refit_at) > RESIDUAL_TOLERANCE_METERS:
                problems.append(
                    Problem(file, where, "transform is not the least-squares fit of its control points; refit in the tool")
                )
                break
    return problems


def check_registration(document: Any, file: str = "registration", basemap: Any = None) -> list[Problem]:
    """Schema, halls that exist in the base map, and residuals that agree with a refit."""
    problems = schema_problems("registration", document, file)
    if problems:
        return problems
    base_ids = _ids(basemap) if basemap is not None else {}
    open_pairs = set()
    for entry in document.get("openPartitions") or []:
        feature = base_ids.get(entry["partition"])
        if basemap is not None and (feature is None or _props(feature).get("class") != "partition"):
            problems.append(Problem(file, entry["partition"], "is not a partition in the base map"))
        elif feature is not None:
            # A malformed pair is check_basemap's schema error.
            halls = _props(feature).get("halls")
            open_pairs.add(frozenset(str(h) for h in halls) if isinstance(halls, list) else frozenset())
    for hall in document.get("halls", []):
        if not isinstance(hall, dict):
            continue
        where = f"{hall.get('area', '?')} ({hall.get('hall', '?')})"
        if basemap is not None:
            feature = base_ids.get(hall.get("hall"))
            if feature is None or _props(feature).get("class") != "hall":
                problems.append(Problem(file, where, f"hall {hall.get('hall')!r} is not a hall in the base map"))
            for entry in hall.get("acrossPartition") or []:
                if frozenset((hall.get("hall"), entry["hall"])) not in open_pairs:
                    problems.append(Problem(file, where, f"block {'/'.join(entry['blocks'])} stands across the partition to {entry['hall']!r}, "
                                            "which openPartitions does not list"))
        problems.extend(_check_fit(hall, file, where))
        for index, region in enumerate(hall.get("regions") or []):
            if isinstance(region, dict):
                label = region.get("note") or "/".join(region.get("blocks") or [])
                problems.extend(_check_fit(region, file, f"{where} region {index + 1} ({label})"))
                spaces = region.get("spaces")
                if spaces and spaces[0] > spaces[1]:
                    problems.append(Problem(file, f"{where} region {index + 1} ({label})", f"spaces {spaces} runs backwards; write [first, last]"))
    return _dedupe(problems)


def hall_use_problems(registration: Any, event_layer: Any, file: str = "registration") -> list[Problem]:
    """A registration registers exactly the halls that its Comiket's event layer gives to circles."""
    if not isinstance(registration, dict) or not isinstance(event_layer, dict):
        return []
    if registration.get("comiketNo") != event_layer.get("comiketNo"):
        return []
    uses: dict[str, set[str]] = {}
    for feature in _features(event_layer):
        props = _props(feature)
        if props.get("class") == "hallUse" and isinstance(props.get("hall"), str):
            uses.setdefault(props["hall"], set()).add(str(props.get("purpose")))
    circles = {hall for hall, purposes in uses.items() if "circles" in purposes}
    registered = {h.get("hall") for h in registration.get("halls") or [] if isinstance(h, dict)}
    problems = [
        Problem(file, hall, "has circles in the event layer, and the registration does not register it")
        for hall in sorted(circles - registered)
    ]
    problems += [
        Problem(file, str(hall), f"is registered, and the event layer gives it to {', '.join(sorted(uses.get(hall, set()))) or 'no use'}, not circles")
        for hall in sorted(registered - circles, key=str)
    ]
    return problems


def check_tables(registration: Any, basemap: Any, catalog: mapdata.Catalog, file: str = "tables") -> list[Problem]:
    """Every table of a registered hall lies inside that hall's polygon, and
    no two tables on one official map overlap, across halls too.

    A block that the registration lists in `acrossPartition` may also lie in
    the neighbouring hall it names. That hall must touch its own, and the
    block must need it.
    """
    problems: list[Problem] = []
    if schema_problems("registration", registration, file) or schema_problems("basemap", basemap, file):
        return [Problem(file, "tables", "skipped: fix the registration and base map first")]
    if registration.get("comiketNo") != catalog.comiket_no:
        problems.append(
            Problem(file, display(catalog.path), f"the catalog is C{catalog.comiket_no}; the registration is C{registration.get('comiketNo')}")
        )
        return problems
    expected_sha = registration.get("catalogSha256")
    actual_sha = mapdata.sha256_file(catalog.path)
    if expected_sha and expected_sha != actual_sha:
        problems.append(
            Problem(
                file,
                display(catalog.path),
                "the catalog differs from the one the points were taken from; check the tables still fit",
                "warning",
            )
        )
    base_halls = _ids(basemap, "hall")
    registered = set()
    placed_by_map: dict[Any, list[Any]] = {}
    for hall in registration.get("halls", []):
        area_id = hall.get("areaId")
        registered.add(area_id)
        feature = base_halls.get(hall.get("hall"))
        where = f"{hall.get('area')} ({hall.get('hall')})"
        if feature is None:
            problems.append(Problem(file, where, "the hall is not in the base map; cannot check its tables"))
            continue
        rings = (feature.get("geometry") or {}).get("coordinates") or []
        tables = catalog.tables_in_hall(area_id)
        if not tables:
            problems.append(Problem(file, where, f"the catalog has no tables with hallId {area_id}", "warning"))
        outside = []
        placed = placed_by_map.setdefault(hall.get("mapId"), [])
        across: dict[str, Any] = {}
        for entry in hall.get("acrossPartition") or []:
            neighbour = base_halls.get(entry["hall"])
            label = "/".join(entry["blocks"])
            if neighbour is None or neighbour is feature:
                problems.append(Problem(file, where, f"block {label} crosses to {entry['hall']!r}, which is not another hall in the base map"))
            elif set(_props(feature).get("levels") or []).isdisjoint(_props(neighbour).get("levels") or []) or \
                    _space_distance(feature["geometry"], neighbour["geometry"]) > INSIDE_TOLERANCE_METERS:
                problems.append(Problem(file, where, f"block {label} crosses to {entry['hall']!r}, which shares no partition with it"))
            else:
                across.update({block: neighbour["geometry"]["coordinates"] for block in entry["blocks"]})
        crossing = set()
        for table in tables:
            worst = 0.0
            transform = mapdata.table_transform(hall, table.block_name, table.space_no)
            corners = [
                mapdata.apply_transform(transform, *corner)
                for corner in mapdata.table_corners(table, catalog.table_width, catalog.table_height)
            ]
            for lng_lat in corners:
                if not mapdata.point_in_polygon(lng_lat, rings):
                    distance = mapdata.distance_to_rings_meters(lng_lat, rings)
                    other = across.get(table.block_name)
                    if other is not None and distance > INSIDE_TOLERANCE_METERS:
                        crossing.add(table.block_name)
                        distance = 0.0 if mapdata.point_in_polygon(lng_lat, other) else \
                            min(distance, mapdata.distance_to_rings_meters(lng_lat, other))
                    worst = max(worst, distance)
            if worst > INSIDE_TOLERANCE_METERS:
                outside.append((worst, table))
            placed.append((table, corners))
        for block in sorted(across.keys() - crossing):
            problems.append(Problem(file, where, f"block {block} lies inside its own hall; remove it from acrossPartition"))
        for index, region in enumerate(hall.get("regions") or []):
            if not any(mapdata.region_for(hall, t.block_name, t.space_no) is region for t in tables):
                problems.append(Problem(file, where, f"region {index + 1} holds none of the hall's tables", "warning"))
        for worst, table in sorted(outside, key=lambda item: -item[0])[:10]:
            problems.append(Problem(file, where, f"table {table.label} lies {worst:.2f} m outside the hall"))
        if len(outside) > 10:
            problems.append(Problem(file, where, f"{len(outside) - 10} more tables lie outside the hall"))
    for map_id, placed in placed_by_map.items():
        where = " and ".join(f"{h.get('area')} ({h.get('hall')})" for h in registration["halls"] if h.get("mapId") == map_id)
        overlaps = overlapping_tables(placed)
        for depth, first, second in overlaps[:10]:
            problems.append(Problem(file, where, f"tables {first.label} and {second.label} overlap by {depth:.2f} m"))
        if len(overlaps) > 10:
            problems.append(Problem(file, where, f"{len(overlaps) - 10} more pairs of tables overlap"))
    for hall in catalog.halls:
        if hall["id"] not in registered and catalog.tables_in_hall(hall["id"]):
            problems.append(
                Problem(file, f"{hall['name']} (areaId {hall['id']})", "has tables but no registration; the map does not draw them", "warning")
            )
    return problems


def overlap_depth(first: Sequence[Sequence[float]], second: Sequence[Sequence[float]]) -> float:
    """How far two convex polygons reach into each other, in their units.

    The separating axis test: project both onto the normal of every edge. The
    smallest overlap of the projections is the depth; zero or less means an
    axis separates them, so they at most touch.
    """
    depth = math.inf
    for polygon in (first, second):
        for (x1, y1), (x2, y2) in zip(polygon, [*polygon[1:], polygon[0]]):
            nx, ny = y2 - y1, x1 - x2
            length = math.hypot(nx, ny)
            if length == 0:
                continue
            nx, ny = nx / length, ny / length
            a = [x * nx + y * ny for x, y in first]
            b = [x * nx + y * ny for x, y in second]
            depth = min(depth, min(max(a), max(b)) - max(min(a), min(b)))
            if depth <= 0:
                return depth
    return depth


def overlapping_tables(placed: Sequence[tuple[Any, Sequence[Sequence[float]]]]) -> list[tuple[float, Any, Any]]:
    """Pairs of tables whose quads (corners in lng/lat) overlap by more than
    `TABLE_OVERLAP_TOLERANCE_METERS`, deepest first, as (depth in metres, table, table)."""
    if not placed:
        return []
    frame = mapdata.LocalFrame(*placed[0][1][0])
    quads = []
    for table, corners in placed:
        quad = [frame.to_meters(*corner) for corner in corners]
        center = (sum(x for x, _ in quad) / len(quad), sum(y for _, y in quad) / len(quad))
        quads.append((table, quad, center))
    # Two tables that touch have centres at most two radii apart, so with cells
    # that wide only tables in the same or a neighbouring cell can touch.
    radius = max(math.dist(center, corner) for _, quad, center in quads for corner in quad)
    cell = max(2 * radius, 0.01)
    grid: dict[tuple[int, int], list[int]] = {}
    for index, (_, _, center) in enumerate(quads):
        key = (math.floor(center[0] / cell), math.floor(center[1] / cell))
        grid.setdefault(key, []).append(index)
    found = []
    for (gx, gy), members in grid.items():
        neighbours = [j for dx in (-1, 0, 1) for dy in (-1, 0, 1) for j in grid.get((gx + dx, gy + dy), [])]
        for i in members:
            for j in neighbours:
                if j <= i:
                    continue
                depth = overlap_depth(quads[i][1], quads[j][1])
                if depth > TABLE_OVERLAP_TOLERANCE_METERS:
                    first, second = sorted((quads[i][0], quads[j][0]), key=lambda table: table.label)
                    found.append((depth, first, second))
    return sorted(found, key=lambda item: (-item[0], item[1].label, item[2].label))


# What makes an expression depend on the feature. `get` and `has` read it only
# without an object of their own.
DATA_OPERATORS = {"get", "has", "feature-state", "properties", "id", "geometry-type", "within", "distance"}
SYMBOL_SIZES = {"text-size", "icon-size"}
SIZE_SUFFIXES = ("-size", "-width", "-radius")


def _uses_data(expression: Any) -> bool:
    if not isinstance(expression, list) or not expression or expression[0] == "literal":
        return False
    if expression[0] in DATA_OPERATORS and not (expression[0] in ("get", "has") and len(expression) > 2):
        return True
    return any(_uses_data(part) for part in expression)


def _zoom_curves(expression: Any) -> list[list[float]]:
    """The stops of every `interpolate` and `step` on the zoom."""
    if not isinstance(expression, list) or not expression or expression[0] == "literal":
        return []
    curves: list[list[float]] = []
    if str(expression[0]).startswith("interpolate") and expression[2] == ["zoom"]:
        curves = [expression[3::2]]
    elif expression[0] == "step" and expression[1] == ["zoom"]:
        curves = [expression[3::2]]
    for part in expression:
        curves = curves + _zoom_curves(part)
    return curves


def style_size_problems(style: Any, file: str) -> list[Problem]:
    """Sizes that MapLibre stores per map tile, with a stop between two whole
    zooms: `text-size` and `icon-size`, and any size that depends on the
    feature.

    It stores such a size at the two stops around the tile's whole zoom and
    the next one, and drops every stop between them. A bend at 19.5 gave block
    letters a twelfth of their size from zoom 19 to 20
    (cominavi/cominavi#95). The first and the last stop of a text or icon size
    that is the same for every feature may lie anywhere: nothing is beyond
    them to take their place.
    """
    problems = []
    for layer in style.get("layers", []):
        for section in ("layout", "paint"):
            for name, value in layer.get(section, {}).items():
                uses_data = _uses_data(value)
                if not name.endswith(SIZE_SUFFIXES) or not (uses_data or name in SYMBOL_SIZES):
                    continue
                stops = [stop for curve in _zoom_curves(value) for stop in (curve if uses_data else curve[1:-1])]
                fractions = [stop for stop in stops if stop != int(stop)]
                if fractions:
                    problems.append(Problem(
                        file, f"{layer.get('id')} {name}",
                        f"has zoom stops {', '.join(map(str, fractions))}; "
                        "MapLibre drops them, so put every stop on a whole zoom",
                    ))
    return problems


def _dedupe(problems: list[Problem]) -> list[Problem]:
    seen = set()
    result = []
    for problem in problems:
        if problem not in seen:
            seen.add(problem)
            result.append(problem)
    return result


def errors(problems: list[Problem]) -> list[Problem]:
    return [p for p in problems if p.severity == "error"]

