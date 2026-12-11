#!/usr/bin/env python3
"""Preview the venue map and register the official hall maps. Standard library only.

    python3 Tools/MapPreview/serve.py --event 109

Opens http://127.0.0.1:8766 with the base map, the event layer, the tables and
block letters from the catalog, drawn with the app's own venue style over the
GSI aerial photo and the official hall maps. See README.md.
"""

from __future__ import annotations

import argparse
import json
import sqlite3
import sys
import threading
import webbrowser
from datetime import date
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

sys.path.insert(0, str(Path(__file__).resolve().parent))

import checks  # noqa: E402
import mapdata  # noqa: E402

WEB_ROOT = mapdata.TOOL_ROOT / "web"
ASSETS = mapdata.PROJECT_ROOT / "ComiNavi" / "Assets.xcassets"
WEB_FILES = {
    "/": ("index.html", "text/html; charset=utf-8"),
    "/index.html": ("index.html", "text/html; charset=utf-8"),
    "/app.js": ("app.js", "text/javascript; charset=utf-8"),
    "/app.css": ("app.css", "text/css; charset=utf-8"),
}
AMERICANA = {
    "light": mapdata.STYLE_DIR / "AmericanaLight.json",
    "dark": mapdata.STYLE_DIR / "AmericanaDark.json",
}
MAX_BODY = 2_000_000


class Settings:
    """What the command line chose; read by every request."""

    def __init__(self, args: argparse.Namespace) -> None:
        self.event: int = args.event
        self.base_map = self._first([args.base_map, mapdata.BASE_MAP_PATH], mapdata.FIXTURE_BASE_MAP)
        self.event_layer = self._first(
            [
                args.event_layer,
                mapdata.BUNDLED_EVENT_LAYERS / f"comiket-{self.event}.json",
                mapdata.PROJECT_ROOT.parent / "server" / "src" / "lib" / "event-layer" / "data" / f"comiket-{self.event}.json",
            ],
            mapdata.FIXTURE_EVENT_LAYER,
        )
        self.registration = args.registration or mapdata.registration_path(self.event)
        self.catalog = self._first(
            [args.catalog, mapdata.default_catalog_path(self.event), mapdata.discover_simulator_database(self.event, "main")],
            None,
        )
        self.image_database = self._first(
            [args.image_database, mapdata.discover_simulator_database(self.event, "image")], None
        )
        self._catalog: mapdata.Catalog | None = None
        self._catalog_sha: str | None = None
        self.lock = threading.Lock()

    @staticmethod
    def _first(candidates: list[Path | None], fallback: Path | None) -> Path | None:
        for candidate in candidates:
            if candidate is not None and Path(candidate).expanduser().exists():
                return Path(candidate).expanduser().resolve()
        return fallback.resolve() if fallback is not None else None

    def catalog_data(self) -> mapdata.Catalog | None:
        if self.catalog is None:
            return None
        with self.lock:
            if self._catalog is None:
                self._catalog = mapdata.open_catalog(self.catalog)
                self._catalog_sha = mapdata.sha256_file(self.catalog)
            return self._catalog

    @property
    def catalog_sha(self) -> str | None:
        self.catalog_data()
        return self._catalog_sha

    def describe(self, path: Path | None, fixture: Path | None = None) -> dict[str, Any] | None:
        if path is None:
            return None
        return {"path": checks.display(path), "fixture": fixture is not None and path == fixture.resolve()}


SETTINGS: Settings


def empty_registration() -> dict[str, Any]:
    return {
        "schema": "cominavi.registration",
        "schemaVersion": 1,
        "comiketNo": SETTINGS.event,
        "catalogSha256": SETTINGS.catalog_sha or "0" * 64,
        "halls": [],
    }


def load_registration() -> dict[str, Any]:
    if SETTINGS.registration.exists():
        return mapdata.load_json(SETTINGS.registration)
    return empty_registration()


def config() -> dict[str, Any]:
    catalog = SETTINGS.catalog_data()
    s = SETTINGS
    result: dict[str, Any] = {
        "event": s.event,
        "today": date.today().isoformat(),
        "files": {
            "baseMap": s.describe(s.base_map, mapdata.FIXTURE_BASE_MAP),
            "eventLayer": s.describe(s.event_layer, mapdata.FIXTURE_EVENT_LAYER),
            "registration": {"path": checks.display(s.registration), "exists": s.registration.exists()},
            "catalog": s.describe(s.catalog),
            "imageDatabase": s.describe(s.image_database),
            "styles": {theme: checks.display(path) for theme, path in mapdata.STYLE_FILES.items()},
        },
        "catalog": None,
        "rasters": [],
    }
    if catalog is not None:
        result["catalog"] = {
            "comiketNo": catalog.comiket_no,
            "sha256": s.catalog_sha,
            "tableSize": [catalog.table_width, catalog.table_height],
            "maps": catalog.maps,
            "halls": catalog.halls,
        }
    result["rasters"] = list_rasters(catalog)
    return result


def list_rasters(catalog: mapdata.Catalog | None) -> list[dict[str, Any]]:
    if catalog is None or SETTINGS.image_database is None:
        return []
    names = {f"LWMP{day}{m['filename']}": (day, m["id"]) for m in catalog.maps for day in range(1, 5)}
    try:
        with sqlite3.connect(f"file:{SETTINGS.image_database}?mode=ro", uri=True) as database:
            rows = database.execute(
                "SELECT name, width, height FROM ComiketCommonImage WHERE name LIKE 'LWMP%'"
            ).fetchall()
    except sqlite3.Error as error:
        print(f"Cannot read the image database: {error}", file=sys.stderr)
        return []
    return [
        {"day": names[name][0], "mapId": names[name][1], "name": name, "width": width, "height": height}
        for name, width, height in rows
        if name in names
    ]


def tables() -> dict[str, Any]:
    catalog = SETTINGS.catalog_data()
    if catalog is None:
        return {"columns": [], "rows": []}
    return {
        "columns": ["hallId", "mapId", "blockId", "block", "space", "x", "y", "layout"],
        "rows": [[t.hall_id, t.map_id, t.block_id, t.block_name, t.space_no, t.x, t.y, t.layout] for t in catalog.tables],
    }


def problems() -> list[dict[str, str]]:
    s = SETTINGS
    basemap = mapdata.load_json(s.base_map)
    found = checks.check_basemap(basemap, checks.display(s.base_map))
    found += checks.check_event_layer(mapdata.load_json(s.event_layer), checks.display(s.event_layer), basemap)
    if s.registration.exists():
        registration = mapdata.load_json(s.registration)
        found += checks.check_registration(registration, checks.display(s.registration), basemap)
        catalog = s.catalog_data()
        if catalog is not None:
            found += checks.check_tables(registration, basemap, catalog, checks.display(s.registration))
    return [{"severity": p.severity, "file": p.file, "where": p.where, "message": p.message} for p in found]


def catalog_sha_for_save(existing: Any, current: str | None, confirmed: bool) -> str:
    """The catalog the saved points belong to.

    A file keeps the catalog its points were taken from, so the table check
    keeps warning after a catalog update, until the person confirms in the page
    that the points were checked against the loaded catalog.
    """
    stored = existing.get("catalogSha256") if isinstance(existing, dict) else None
    if isinstance(stored, str) and stored and not confirmed:
        return stored
    return current or stored or "0" * 64


def _fitted(part: dict[str, Any]) -> dict[str, Any]:
    """Rounded control points and the least-squares fit of the rounded points,
    so the file agrees with itself exactly."""
    points = [
        {
            "label": str(p.get("label") or f"P{index + 1}"),
            "map": [round(float(p["map"][0]), 2), round(float(p["map"][1]), 2)],
            "lngLat": [round(float(p["lngLat"][0]), 7), round(float(p["lngLat"][1]), 7)],
        }
        for index, p in enumerate(part.get("controlPoints") or [])
    ]
    fit = mapdata.fit_orthogonal([p["map"] for p in points], [p["lngLat"] for p in points])
    for point, residual in zip(points, fit["residualsMeters"]):
        point["residualMeters"] = round(residual, 3)
    return {"controlPoints": points, "transform": fit["transform"], "rmsMeters": round(fit["rmsMeters"], 3)}


def save_registration(payload: Any) -> dict[str, Any]:
    """Refit every hall from its points, check the result, and write it."""
    if not isinstance(payload, dict) or not isinstance(payload.get("halls"), list):
        raise ValueError("Expected a registration with a halls array.")
    halls = []
    for hall in payload["halls"]:
        entry = {
            "area": hall["area"],
            "areaId": hall["areaId"],
            "mapId": hall["mapId"],
            "hall": hall["hall"],
            **_fitted(hall),
            "checkedOn": hall.get("checkedOn") or date.today().isoformat(),
            # Not edited in the page: passes through, and the checks read it.
            **({"acrossPartition": hall["acrossPartition"]} if hall.get("acrossPartition") else {}),
        }
        # The page edits the hall's own points; regions pass through, refitted.
        regions = [
            {
                **({"note": str(region["note"])} if region.get("note") else {}),
                "blocks": [str(b) for b in region["blocks"]],
                **({"spaces": [int(region["spaces"][0]), int(region["spaces"][1])]} if region.get("spaces") else {}),
                **_fitted(region),
            }
            for region in hall.get("regions") or []
        ]
        if regions:
            entry["regions"] = regions
        halls.append(entry)
    document = {
        "schema": "cominavi.registration",
        "schemaVersion": 1,
        "comiketNo": SETTINGS.event,
        "catalogSha256": catalog_sha_for_save(
            mapdata.load_json(SETTINGS.registration) if SETTINGS.registration.exists() else None,
            SETTINGS.catalog_sha,
            payload.get("catalogConfirmed") is True,
        ),
        "halls": sorted(halls, key=lambda h: h["areaId"]),
        **({"openPartitions": payload["openPartitions"]} if payload.get("openPartitions") else {}),
    }
    basemap = mapdata.load_json(SETTINGS.base_map)
    found = checks.errors(checks.check_registration(document, "registration", basemap))
    if found:
        raise ValueError("; ".join(f"{p.where}: {p.message}" for p in found))
    path = SETTINGS.registration
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(".json.tmp")
    temporary.write_text(json.dumps(document, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    temporary.replace(path)
    print(f"Saved {checks.display(path)} ({len(halls)} halls)")
    return document


def same_origin(headers: Any, port: int) -> bool:
    """A write must come from this page: a loopback Host, our Origin, JSON.

    A JSON content type makes a browser send a CORS preflight, which this
    server never answers, so another site cannot post here even to loopback.
    """
    allowed = {f"127.0.0.1:{port}", f"localhost:{port}"}
    if headers.get("Host") not in allowed:
        return False
    origin = headers.get("Origin")
    if origin is not None and origin not in {f"http://{host}" for host in allowed}:
        return False
    return (headers.get("Content-Type") or "").split(";")[0].strip() == "application/json"


class Handler(BaseHTTPRequestHandler):
    server_version = "ComiNaviMapPreview/1.0"

    def do_GET(self) -> None:  # noqa: N802
        route = urlparse(self.path).path
        try:
            if route in WEB_FILES:
                name, content_type = WEB_FILES[route]
                self.send_bytes((WEB_ROOT / name).read_bytes(), content_type)
            elif route.startswith("/styles/venue-") and route.endswith(".json"):
                theme = route.removeprefix("/styles/venue-").removesuffix(".json")
                self.send_file(mapdata.STYLE_FILES.get(theme))
            elif route.startswith("/icons/") and route.endswith(".svg"):
                self.send_icon(route.removeprefix("/icons/").removesuffix(".svg"))
            elif route.startswith("/styles/americana-") and route.endswith(".json"):
                theme = route.removeprefix("/styles/americana-").removesuffix(".json")
                self.send_file(AMERICANA.get(theme))
            elif route == "/api/config":
                self.send_json(config())
            elif route == "/api/basemap":
                self.send_file(SETTINGS.base_map)
            elif route == "/api/event-layer":
                self.send_file(SETTINGS.event_layer)
            elif route == "/api/registration":
                self.send_json(load_registration())
            elif route == "/api/tables":
                self.send_json(tables())
            elif route == "/api/problems":
                self.send_json(problems())
            elif route.startswith("/api/raster/"):
                self.send_raster(route.removeprefix("/api/raster/"))
            elif route == "/health":
                self.send_json({"ok": True})
            else:
                self.send_error(HTTPStatus.NOT_FOUND)
        except (OSError, ValueError, sqlite3.Error) as error:
            self.send_json({"error": str(error)}, HTTPStatus.INTERNAL_SERVER_ERROR)

    def do_POST(self) -> None:  # noqa: N802
        if urlparse(self.path).path != "/api/registration":
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        if not same_origin(self.headers, self.server.server_address[1]):
            # Only this page may write: no other site open in the browser.
            self.send_json({"ok": False, "error": "Cross-origin request refused."}, HTTPStatus.FORBIDDEN)
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if not 0 < length <= MAX_BODY:
                raise ValueError("Invalid request size.")
            saved = save_registration(json.loads(self.rfile.read(length)))
            self.send_json({"ok": True, "path": checks.display(SETTINGS.registration), "registration": saved})
        except (ValueError, KeyError, TypeError, IndexError, json.JSONDecodeError, OSError) as error:
            self.send_json({"ok": False, "error": str(error)}, HTTPStatus.BAD_REQUEST)

    def send_raster(self, rest: str) -> None:
        """`/api/raster/<day>/<mapId>`: the official map image from the image database."""
        catalog = SETTINGS.catalog_data()
        parts = rest.split("/")
        if catalog is None or SETTINGS.image_database is None or len(parts) != 2 or not all(p.isdigit() for p in parts):
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        day, map_id = int(parts[0]), int(parts[1])
        filename = next((m["filename"] for m in catalog.maps if m["id"] == map_id), None)
        if filename is None:
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        with sqlite3.connect(f"file:{SETTINGS.image_database}?mode=ro", uri=True) as database:
            row = database.execute(
                "SELECT type, image FROM ComiketCommonImage WHERE name = ? LIMIT 1", (f"LWMP{day}{filename}",)
            ).fetchone()
        if row is None or row[1] is None:
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        self.send_bytes(bytes(row[1]), "image/png" if row[0] == "png" else "application/octet-stream")

    def send_icon(self, name: str) -> None:
        """A marker glyph of the app (`BigSightRestroom`), for the facility icons."""
        imageset = ASSETS / f"{name}.imageset"
        svgs = sorted(imageset.glob("*.svg")) if name.isalnum() and imageset.is_dir() else []
        if not svgs:
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        self.send_bytes(svgs[0].read_bytes(), "image/svg+xml")

    def send_file(self, path: Path | None) -> None:
        if path is None or not path.exists():
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        self.send_bytes(path.read_bytes(), "application/json; charset=utf-8")

    def send_json(self, payload: Any, status: HTTPStatus = HTTPStatus.OK) -> None:
        self.send_bytes(json.dumps(payload, ensure_ascii=False).encode("utf-8"), "application/json; charset=utf-8", status)

    def send_bytes(self, body: bytes, content_type: str, status: HTTPStatus = HTTPStatus.OK) -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, message_format: str, *args: object) -> None:
        if "/api/raster/" not in self.path:
            print(f"[{self.log_date_time_string()}] {message_format % args}")


def main() -> None:
    global SETTINGS
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--event", type=int, default=109, help="Comiket number (default 109).")
    parser.add_argument("--port", type=int, default=8766)
    parser.add_argument("--base-map", type=Path, help="Default: the bundled base.geojson, else the fixture.")
    parser.add_argument(
        "--event-layer",
        type=Path,
        help="Default: the bundled snapshot, else ../server/src/lib/event-layer/data/comiket-<N>.json, else the fixture.",
    )
    parser.add_argument("--registration", type=Path, help="Default: ComiNavi/Resources/MapData/BigSight/registration-c<N>.json.")
    parser.add_argument("--catalog", type=Path, help="Circle.ms main database. Default: the collector's catalog seed, else the simulator's.")
    parser.add_argument("--image-database", type=Path, help="Circle.ms image database with the official maps. Default: the simulator's.")
    parser.add_argument("--no-open", action="store_true", help="Do not open a browser.")
    args = parser.parse_args()
    sys.stdout.reconfigure(line_buffering=True)
    SETTINGS = Settings(args)

    server = ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    url = f"http://127.0.0.1:{args.port}/"
    s = SETTINGS
    print(f"ComiNavi map preview, C{s.event}: {url}")
    print(f"  base map:       {checks.display(s.base_map)}")
    print(f"  event layer:    {checks.display(s.event_layer)}")
    print(f"  registration:   {checks.display(s.registration)}{'' if s.registration.exists() else ' (new)'}")
    print(f"  catalog:        {checks.display(s.catalog) if s.catalog else 'none: no tables (pass --catalog)'}")
    print(f"  image database: {checks.display(s.image_database) if s.image_database else 'none: no official raster (pass --image-database)'}")
    if not args.no_open:
        threading.Timer(0.5, lambda: webbrowser.open(url)).start()
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
