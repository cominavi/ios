"""Map data for the preview tool and its checks: paths, the catalog, the fit.

Standard library only: `Scripts/check` imports this in CI without packages.
The browser (`web/app.js`) repeats `fit_orthogonal` and `apply_transform` so a fit
shows at once; the server refits every hall with this module before it saves,
so the file always holds this module's result.
"""

from __future__ import annotations

import hashlib
import json
import math
import sqlite3
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Iterable, Sequence

TOOL_ROOT = Path(__file__).resolve().parent
PROJECT_ROOT = TOOL_ROOT.parents[1]
MAP_DATA_ROOT = PROJECT_ROOT / "Tools" / "MapData"
SCHEMA_DIR = MAP_DATA_ROOT / "schema"
FIXTURES_DIR = MAP_DATA_ROOT / "fixtures"
BUNDLED_MAP_DATA = PROJECT_ROOT / "ComiNavi" / "Resources" / "MapData"
BASE_MAP_PATH = BUNDLED_MAP_DATA / "BigSight" / "base.geojson"
BUNDLED_EVENT_LAYERS = BUNDLED_MAP_DATA / "EventLayers"
# The server repository checked out next to this one (#81 edits the event layers there).
SERVER_EVENT_LAYERS = PROJECT_ROOT.parent / "server" / "src" / "lib" / "event-layer" / "data"
STYLE_DIR = PROJECT_ROOT / "ComiNavi" / "Resources" / "MapStyles"
STYLE_FILES = {"light": STYLE_DIR / "VenueLight.json", "dark": STYLE_DIR / "VenueDark.json"}
STREET_STYLE_FILES = {"light": STYLE_DIR / "StreetsLight.json", "dark": STYLE_DIR / "StreetsDark.json"}
# OpenStreetMap roads, buildings, parking and coastline around the venue, for
# the event layer's area checks (`checks.surroundings_problems`).
OSM_CONTEXT = TOOL_ROOT / "osm-context.json"

FIXTURE_BASE_MAP = FIXTURES_DIR / "basemap.fixture.geojson"
FIXTURE_EVENT_LAYER = FIXTURES_DIR / "event-layer.fixture.json"
FIXTURE_REGISTRATION = FIXTURES_DIR / "registration.fixture.json"

# WGS 84 semi-major axis. Over one hall (< 300 m) an equirectangular frame at
# the hall's latitude is far below a centimetre from the true distances.
EARTH_RADIUS_METERS = 6_378_137.0
LEVELS = (1, 2, 4)


def registration_path(comiket_no: int) -> Path:
    return BUNDLED_MAP_DATA / "BigSight" / f"registration-c{comiket_no}.json"


def default_catalog_path(comiket_no: int) -> Path:
    """The bundled demo catalog when it is checked out, else the collector's
    catalog seed, a sibling checkout of this repository."""
    demo = PROJECT_ROOT / "ComiNavi" / "Resources" / "DemoCatalogs" / f"C{comiket_no}" / f"demo-c{comiket_no}-main.sqlite"
    if is_sqlite(demo):
        return demo
    # A worktree such as ~/repos/cominavi/ios-wt-x sits next to ~/repos/cominavi/collector.
    return PROJECT_ROOT.parent / "collector" / "out" / "catalog-seed" / f"webcatalog{comiket_no}.db"


def is_sqlite(path: Path) -> bool:
    """False for a missing file and for a Git LFS pointer that was not pulled."""
    try:
        with path.open("rb") as file:
            return file.read(16) == b"SQLite format 3\x00"
    except OSError:
        return False


def discover_simulator_database(comiket_no: int, name: str) -> Path | None:
    """The newest `<name>.sqlite` the Debug app downloaded for this Comiket."""
    devices = Path.home() / "Library" / "Developer" / "CoreSimulator" / "Devices"
    pattern = (
        "*/data/Containers/Data/Application/*/Library/Caches/environments/*/*/events/"
        f"event-*/comiket-{comiket_no}/circlems/databases/{name}.sqlite"
    )
    candidates = [path for path in devices.glob(pattern) if path.is_file() and path.stat().st_size > 0]
    return max(candidates, key=lambda path: path.stat().st_mtime) if candidates else None


def load_json(path: Path) -> Any:
    return json.loads(path.read_text(encoding="utf-8"))


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


# Local metric frame ---------------------------------------------------------


@dataclass(frozen=True)
class LocalFrame:
    """East/north metres around an origin, and back to degrees."""

    lng0: float
    lat0: float

    @property
    def meters_per_degree_lat(self) -> float:
        return math.radians(1) * EARTH_RADIUS_METERS

    @property
    def meters_per_degree_lng(self) -> float:
        return self.meters_per_degree_lat * math.cos(math.radians(self.lat0))

    def to_meters(self, lng: float, lat: float) -> tuple[float, float]:
        return (
            (lng - self.lng0) * self.meters_per_degree_lng,
            (lat - self.lat0) * self.meters_per_degree_lat,
        )

    def to_degrees(self, east: float, north: float) -> tuple[float, float]:
        return (
            self.lng0 + east / self.meters_per_degree_lng,
            self.lat0 + north / self.meters_per_degree_lat,
        )


def distance_meters(a: Sequence[float], b: Sequence[float]) -> float:
    frame = LocalFrame(a[0], a[1])
    east, north = frame.to_meters(b[0], b[1])
    return math.hypot(east, north)


# Affine fit -----------------------------------------------------------------


def _solve3(matrix: list[list[float]], vector: list[float]) -> list[float]:
    """Solve a 3×3 system by Gaussian elimination with partial pivoting."""
    rows = [matrix[i][:] + [vector[i]] for i in range(3)]
    for column in range(3):
        pivot = max(range(column, 3), key=lambda r: abs(rows[r][column]))
        if abs(rows[pivot][column]) < 1e-12:
            raise ValueError("The control points are collinear; pick corners that span the hall.")
        rows[column], rows[pivot] = rows[pivot], rows[column]
        for r in range(3):
            if r != column:
                factor = rows[r][column] / rows[column][column]
                rows[r] = [rows[r][k] - factor * rows[column][k] for k in range(4)]
    return [rows[i][3] / rows[i][i] for i in range(3)]


def fit_affine(map_points: Sequence[Sequence[float]], lng_lats: Sequence[Sequence[float]]) -> dict[str, Any]:
    """Least-squares affine from map units to WGS 84, fitted in local metres.

    Returns `transform` `[a, b, c, d, e, f]` with `lng = a·x + b·y + c` and
    `lat = d·x + e·y + f`, each point's residual in metres, and the RMS.
    """
    if len(map_points) != len(lng_lats):
        raise ValueError("Every map point needs a matching lngLat.")
    if len(map_points) < 3:
        raise ValueError("A fit needs at least three control points.")
    count = len(map_points)
    frame = LocalFrame(
        sum(p[0] for p in lng_lats) / count,
        sum(p[1] for p in lng_lats) / count,
    )
    metres = [frame.to_meters(p[0], p[1]) for p in lng_lats]
    # Centre the map units too: it keeps the normal equations well conditioned.
    x0 = sum(p[0] for p in map_points) / count
    y0 = sum(p[1] for p in map_points) / count
    xs = [(p[0] - x0, p[1] - y0) for p in map_points]

    normal = [[0.0] * 3 for _ in range(3)]
    rhs_east = [0.0] * 3
    rhs_north = [0.0] * 3
    for (x, y), (east, north) in zip(xs, metres):
        row = (x, y, 1.0)
        for i in range(3):
            for j in range(3):
                normal[i][j] += row[i] * row[j]
            rhs_east[i] += row[i] * east
            rhs_north[i] += row[i] * north
    a_m, b_m, c_m = _solve3(normal, rhs_east)
    d_m, e_m, f_m = _solve3(normal, rhs_north)

    residuals = []
    for (x, y), (east, north) in zip(xs, metres):
        residuals.append(math.hypot(a_m * x + b_m * y + c_m - east, d_m * x + e_m * y + f_m - north))
    rms = math.sqrt(sum(r * r for r in residuals) / count)

    per_lng = frame.meters_per_degree_lng
    per_lat = frame.meters_per_degree_lat
    a, b = a_m / per_lng, b_m / per_lng
    d, e = d_m / per_lat, e_m / per_lat
    c = frame.lng0 + (c_m - a_m * x0 - b_m * y0) / per_lng
    f = frame.lat0 + (f_m - d_m * x0 - e_m * y0) / per_lat
    return {"transform": [a, b, c, d, e, f], "residualsMeters": residuals, "rmsMeters": rms}


def fit_orthogonal(map_points: Sequence[Sequence[float]], lng_lats: Sequence[Sequence[float]]) -> dict[str, Any]:
    """Least-squares fit with no shear, from map units to WGS 84, in local metres.

    The model is a rotation and one scale along each of the map's two axes:
    `east, north = R(θ) · diag(sx, sy) · (x, y) + t`. The map's x and y axes
    stay at right angles on the ground, so a rectangle on the map is a
    rectangle there; the two scales may differ, because some official maps
    are drawn to a different scale across than along. An affine fit adds a
    shear that no hall has, and 4 corners read off two drawings leave it
    free to take one. With centred points the scales and the translation are
    linear in θ's sine and cosine, and the best θ has a closed form.

    Returns the same keys as `fit_affine`.
    """
    if len(map_points) != len(lng_lats):
        raise ValueError("Every map point needs a matching lngLat.")
    if len(map_points) < 3:
        raise ValueError("A fit needs at least three control points.")
    count = len(map_points)
    frame = LocalFrame(sum(p[0] for p in lng_lats) / count, sum(p[1] for p in lng_lats) / count)
    metres = [frame.to_meters(p[0], p[1]) for p in lng_lats]
    x0 = sum(p[0] for p in map_points) / count
    y0 = sum(p[1] for p in map_points) / count
    e0 = sum(m[0] for m in metres) / count
    n0 = sum(m[1] for m in metres) / count
    xs = [(p[0] - x0, p[1] - y0) for p in map_points]
    ms = [(m[0] - e0, m[1] - n0) for m in metres]
    sum_xx = sum(x * x for x, _ in xs)
    sum_yy = sum(y * y for _, y in xs)
    sum_xy = sum(x * y for x, y in xs)
    if sum_xx < 1e-12 or sum_yy < 1e-12 or sum_xx * sum_yy - sum_xy * sum_xy < 1e-9 * sum_xx * sum_yy:
        raise ValueError("The control points are collinear; pick corners that span the hall.")
    a_ = sum(x * e for (x, _), (e, _) in zip(xs, ms))
    b_ = sum(x * n for (x, _), (_, n) in zip(xs, ms))
    c_ = sum(y * e for (_, y), (e, _) in zip(xs, ms))
    d_ = sum(y * n for (_, y), (_, n) in zip(xs, ms))
    # Maximise (cos·A + sin·B)²/Σx² + (cos·D − sin·C)²/Σy² over θ.
    p_ = (a_ * a_ - b_ * b_) / (2 * sum_xx) + (d_ * d_ - c_ * c_) / (2 * sum_yy)
    q_ = a_ * b_ / sum_xx - c_ * d_ / sum_yy
    theta = math.atan2(q_, p_) / 2
    cos, sin = math.cos(theta), math.sin(theta)
    sx = (cos * a_ + sin * b_) / sum_xx
    sy = (cos * d_ - sin * c_) / sum_yy
    a_m, b_m, d_m, e_m = cos * sx, -sin * sy, sin * sx, cos * sy

    residuals = [math.hypot(a_m * x + b_m * y - e, d_m * x + e_m * y - n) for (x, y), (e, n) in zip(xs, ms)]
    rms = math.sqrt(sum(r * r for r in residuals) / count)
    per_lng = frame.meters_per_degree_lng
    per_lat = frame.meters_per_degree_lat
    a, b = a_m / per_lng, b_m / per_lng
    d, e = d_m / per_lat, e_m / per_lat
    c = frame.lng0 + (e0 - a_m * x0 - b_m * y0) / per_lng
    f = frame.lat0 + (n0 - d_m * x0 - e_m * y0) / per_lat
    return {"transform": [a, b, c, d, e, f], "residualsMeters": residuals, "rmsMeters": rms}


def shear_degrees(transform: Sequence[float]) -> float:
    """How far the map's x and y axes are from a right angle on the ground,
    in degrees (0 for a transform with no shear)."""
    a, b, c, d, e, f = transform
    per_lng = math.cos(math.radians(f if abs(f) <= 90 else 0.0))
    # Metres east per degree of longitude shrink with the latitude; the common
    # factor (metres per degree) cancels in the angle.
    u = (a * per_lng, d)
    v = (b * per_lng, e)
    norm = math.hypot(*u) * math.hypot(*v)
    if norm == 0:
        return 90.0
    cosine = max(-1.0, min(1.0, (u[0] * v[0] + u[1] * v[1]) / norm))
    return abs(math.degrees(math.acos(cosine)) - 90.0)


def apply_transform(transform: Sequence[float], x: float, y: float) -> tuple[float, float]:
    a, b, c, d, e, f = transform
    return (a * x + b * y + c, d * x + e * y + f)


def region_for(hall: dict[str, Any], block_name: str, space_no: int) -> dict[str, Any] | None:
    """The first of the hall's `regions` that holds this table, or None.

    A region lists block names and, optionally, `spaces: [first, last]`. The
    official maps are not to scale along some walls (the E7 diagonal, the West
    Atrium side), so the tables there get their own transform.
    """
    for region in hall.get("regions") or []:
        if block_name not in (region.get("blocks") or []):
            continue
        spaces = region.get("spaces")
        if spaces and not (spaces[0] <= space_no <= spaces[1]):
            continue
        return region
    return None


def table_transform(hall: dict[str, Any], block_name: str, space_no: int) -> Sequence[float]:
    """The transform that places this table: its region's, else the hall's."""
    region = region_for(hall, block_name, space_no)
    return region["transform"] if region else hall["transform"]


# Polygons -------------------------------------------------------------------


def _point_in_ring(point: Sequence[float], ring: Sequence[Sequence[float]]) -> bool:
    x, y = point[0], point[1]
    inside = False
    j = len(ring) - 1
    for i in range(len(ring)):
        xi, yi = ring[i][0], ring[i][1]
        xj, yj = ring[j][0], ring[j][1]
        if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi) + xi:
            inside = not inside
        j = i
    return inside


def point_in_polygon(point: Sequence[float], rings: Sequence[Sequence[Sequence[float]]]) -> bool:
    """Even-odd test: inside the outer ring and outside every hole."""
    if not rings or not _point_in_ring(point, rings[0]):
        return False
    return not any(_point_in_ring(point, hole) for hole in rings[1:])


def distance_to_rings_meters(point: Sequence[float], rings: Iterable[Sequence[Sequence[float]]]) -> float:
    """Shortest distance in metres from a point to any edge of the rings."""
    frame = LocalFrame(point[0], point[1])
    best = math.inf
    for ring in rings:
        local = [frame.to_meters(p[0], p[1]) for p in ring]
        for (x1, y1), (x2, y2) in zip(local, local[1:]):
            dx, dy = x2 - x1, y2 - y1
            length2 = dx * dx + dy * dy
            t = 0.0 if length2 == 0 else max(0.0, min(1.0, -(x1 * dx + y1 * dy) / length2))
            best = min(best, math.hypot(x1 + t * dx, y1 + t * dy))
    return best


def signed_area(ring: Sequence[Sequence[float]]) -> float:
    """Shoelace area in degrees²; positive is counter-clockwise."""
    return sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(ring, ring[1:])) / 2


# Catalog --------------------------------------------------------------------


@dataclass(frozen=True)
class CatalogTable:
    block_id: int
    block_name: str
    space_no: int
    x: int
    y: int
    layout: int
    map_id: int
    hall_id: int

    @property
    def label(self) -> str:
        return f"{self.block_name}{self.space_no:02d}"


@dataclass
class Catalog:
    path: Path
    comiket_no: int
    table_width: int
    table_height: int
    maps: list[dict[str, Any]]
    halls: list[dict[str, Any]]
    tables: list[CatalogTable]

    def tables_in_hall(self, area_id: int) -> list[CatalogTable]:
        return [t for t in self.tables if t.hall_id == area_id]


def open_catalog(path: Path) -> Catalog:
    """Read the parts of a Circle.ms main database the map needs."""
    connection = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
    connection.row_factory = sqlite3.Row
    try:
        info = connection.execute(
            "SELECT comiketNo, mapSizeW, mapSizeH, map2SizeW, map2SizeH FROM ComiketInfoWC LIMIT 1"
        ).fetchone()
        if info is None:
            raise ValueError(f"{path}: ComiketInfoWC is empty")
        maps = [
            dict(row)
            for row in connection.execute(
                "SELECT id, name, filename, w, h, w2, h2, rotate FROM ComiketMapWC ORDER BY id"
            )
        ]
        halls = [
            dict(row)
            for row in connection.execute(
                """SELECT id, name, mapId, x, y, w, h, x2, y2, w2, h2, allFilename
                   FROM ComiketAreaWC WHERE allFilename IS NOT NULL AND allFilename != ''
                   ORDER BY id"""
            )
        ]
        tables = [
            CatalogTable(
                block_id=row["blockId"],
                block_name=row["blockName"] or "",
                space_no=row["spaceNo"],
                x=row["xpos2"],
                y=row["ypos2"],
                layout=row["layout"],
                map_id=row["mapId"],
                hall_id=row["hallId"],
            )
            for row in connection.execute(
                """SELECT layout.blockId, block.name AS blockName, layout.spaceNo,
                          layout.xpos2, layout.ypos2, layout.layout, layout.mapId, layout.hallId
                   FROM ComiketLayoutWC layout
                   LEFT JOIN ComiketBlockWC block ON block.id = layout.blockId
                   ORDER BY layout.mapId, layout.ypos2, layout.xpos2"""
            )
        ]
    finally:
        connection.close()
    width = info["map2SizeW"] or 40
    height = info["map2SizeH"] or 40
    scale_x = width / (info["mapSizeW"] or width)
    scale_y = height / (info["mapSizeH"] or height)
    for hall in halls:
        hall["box"] = hall_box(hall, [t for t in tables if t.hall_id == hall["id"]], width, height, scale_x, scale_y)
    return Catalog(path, info["comiketNo"], width, height, maps, halls, tables)


def hall_box(
    hall: dict[str, Any],
    tables: Sequence[CatalogTable],
    table_width: int,
    table_height: int,
    scale_x: float,
    scale_y: float,
) -> list[int]:
    """The hall's rectangle on its map raster, `[x, y, w, h]` in map units.

    `ComiketAreaWC.x2…h2` is the high-resolution box, but some rows are wrong
    (C108 西２ has x2 = 900, the low-resolution value). The low-resolution box
    scaled up is the second choice. The first candidate that holds every table
    of the hall wins; with none, the extent of the tables.
    """
    candidates = [
        [hall["x2"], hall["y2"], hall["w2"], hall["h2"]],
        [round(hall["x"] * scale_x), round(hall["y"] * scale_y), round(hall["w"] * scale_x), round(hall["h"] * scale_y)],
    ]
    for x, y, w, h in candidates:
        if w > 0 and h > 0 and all(
            x <= t.x and t.x + table_width <= x + w and y <= t.y and t.y + table_height <= y + h for t in tables
        ):
            return [x, y, w, h]
    if not tables:
        return candidates[0]
    min_x = min(t.x for t in tables)
    min_y = min(t.y for t in tables)
    return [
        min_x,
        min_y,
        max(t.x for t in tables) + table_width - min_x,
        max(t.y for t in tables) + table_height - min_y,
    ]


def table_corners(table: CatalogTable, width: int, height: int) -> list[tuple[int, int]]:
    return [
        (table.x, table.y),
        (table.x + width, table.y),
        (table.x + width, table.y + height),
        (table.x, table.y + height),
    ]
