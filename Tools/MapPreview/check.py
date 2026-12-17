#!/usr/bin/env python3
"""Check the venue map data from the command line. Standard library only.

    python3 Tools/MapPreview/check.py                       # everything in the repository
    python3 Tools/MapPreview/check.py --event 109 --catalog webcatalog109.db
    python3 Tools/MapPreview/check.py --event 109     # with ../server/src/lib/event-layer/data/comiket-109.json

What it checks:

- The base map (`ComiNavi/Resources/MapData/BigSight/base.geojson`) and the
  fixtures: the schema, unique ids, closed counter-clockwise rings, at most
  7 decimals, and references (doorway `connects`, label `labelFor`).
- Every event layer (bundled snapshots, fixtures, `--event-layer`; with
  `--event N` alone, the server's `comiket-N.json` next to this checkout): the
  schema, a source with a url or a document and page and a `checkedOn` on every
  feature and ticket, references (`hall`, `via`, `continuesTo`, tickets, days),
  and that it sits on the base map: an entrance on a walkway or within 3 m of a
  doorway or a walkway's edge; a queue area, an outdoor area (cosplay, ticket
  exchange, other) or any point of a route not more than 1 m into a hall or
  into a building off its walkways; an indoor area (changing room, closed,
  corporate, first aid) inside the halls, buildings and walkways to within 1 m (a
  warning when it is more than 100 m from all of them: a building that the
  base map does not draw). A route has no repeated vertex, no spike where it
  doubles back and no zigzag. A queue area or an outdoor area is not on a
  road or in a building of OpenStreetMap (`osm-context.json`), and its edges
  run along the streets and walls near it, not along the longitude and
  latitude lines (warnings).
- Every registration: the schema, halls that exist in the base map, and stored
  residuals and transforms that agree with a refit of the control points.
  With an event layer for the same Comiket, it registers exactly the halls
  that the layer gives to circles.
- Tables: with a catalog, every table of a registered hall lies inside that
  hall's polygon, and no two tables of a hall overlap. The catalog is
  `--catalog` when it is for the registration's Comiket, else the bundled demo
  catalog (C104, when Git LFS has pulled it), else the collector's catalog
  seed. Without a catalog (as in CI) this check is skipped.
- The venue styles: `VenueLight.json` and `VenueDark.json` are what
  `make_styles.py` writes, so both have the same layer ids.
- Every bundled map style: a text or icon size, and any size that depends on
  the feature, has its zoom stops on whole zooms, because MapLibre drops the
  others.

Exit status 1 when any check finds an error. Warnings print and pass unless
`--strict`.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import checks  # noqa: E402
import make_styles  # noqa: E402
import mapdata  # noqa: E402


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--event", type=int, help="Only this Comiket's registration and event layer.")
    parser.add_argument("--base-map", type=Path, default=mapdata.BASE_MAP_PATH)
    parser.add_argument("--registration", type=Path, action="append", default=[], help="A registration file (repeatable).")
    parser.add_argument("--event-layer", type=Path, action="append", default=[],
                        help="An event layer file (repeatable). With --event N and no --event-layer: "
                        "../server/src/lib/event-layer/data/comiket-N.json, when that checkout exists.")
    parser.add_argument("--catalog", type=Path, help="The Circle.ms main database for the table check.")
    parser.add_argument("--no-fixtures", action="store_true", help="Skip the fixtures in Tools/MapData/fixtures.")
    parser.add_argument("--strict", action="store_true", help="Fail on warnings too.")
    args = parser.parse_args(argv)

    problems: list[checks.Problem] = []
    notes: list[str] = []

    def run(label: str, found: list[checks.Problem]) -> None:
        errors = len(checks.errors(found))
        warnings = len(found) - errors
        status = "ok" if not found else f"{errors} errors, {warnings} warnings"
        notes.append(f"{label}: {status}")
        problems.extend(found)

    if not args.no_fixtures:
        fixture_base = mapdata.load_json(mapdata.FIXTURE_BASE_MAP)
        run(checks.display(mapdata.FIXTURE_BASE_MAP), checks.check_basemap(fixture_base, checks.display(mapdata.FIXTURE_BASE_MAP)))
        run(
            checks.display(mapdata.FIXTURE_EVENT_LAYER),
            checks.check_event_layer(
                mapdata.load_json(mapdata.FIXTURE_EVENT_LAYER), checks.display(mapdata.FIXTURE_EVENT_LAYER), fixture_base
            ),
        )
        run(
            checks.display(mapdata.FIXTURE_REGISTRATION),
            checks.check_registration(
                mapdata.load_json(mapdata.FIXTURE_REGISTRATION), checks.display(mapdata.FIXTURE_REGISTRATION), fixture_base
            ),
        )

    basemap = None
    base_name = checks.display(args.base_map)
    if args.base_map.exists():
        basemap = mapdata.load_json(args.base_map)
        run(base_name, checks.check_basemap(basemap, base_name))
    else:
        notes.append(f"{base_name}: skipped, the file does not exist yet (#78)")

    def wanted(path: Path) -> bool:
        if args.event is None:
            return True
        match = re.search(r"(\d{3})\.json$", path.name)
        return match is None or int(match.group(1)) == args.event

    event_layers = list(args.event_layer)
    if not event_layers and args.event is not None:
        server_layer = mapdata.SERVER_EVENT_LAYERS / f"comiket-{args.event}.json"
        if server_layer.exists():
            event_layers.append(server_layer)
        else:
            notes.append(f"{checks.display(server_layer)}: skipped, no server checkout next to this one")
    if mapdata.BUNDLED_EVENT_LAYERS.is_dir():
        event_layers += sorted(p for p in mapdata.BUNDLED_EVENT_LAYERS.glob("comiket-*.json") if wanted(p))
    layers_by_comiket: dict[object, object] = {}
    surroundings = checks.Surroundings.load() if mapdata.OSM_CONTEXT.exists() else None
    for path in event_layers:
        name = checks.display(path)
        layer = mapdata.load_json(path)
        run(name, checks.check_event_layer(layer, name, basemap, surroundings))
        if isinstance(layer, dict):
            layers_by_comiket.setdefault(layer.get("comiketNo"), layer)

    given_catalog = None
    given_catalog_used = False
    if args.catalog is not None:
        if not mapdata.is_sqlite(args.catalog):
            parser.error(f"--catalog {args.catalog} is not a SQLite database (a Git LFS pointer? run `git lfs pull`)")
        given_catalog = mapdata.open_catalog(args.catalog)

    registrations = list(args.registration)
    if not registrations:
        registrations = sorted(
            p for p in (mapdata.BASE_MAP_PATH.parent).glob("registration-c*.json") if wanted(p)
        )
    for path in registrations:
        name = checks.display(path)
        registration = mapdata.load_json(path)
        run(name, checks.check_registration(registration, name, basemap))
        comiket_no = registration.get("comiketNo") if isinstance(registration, dict) else None
        if comiket_no in layers_by_comiket:
            run(f"halls in use for {name}", checks.hall_use_problems(registration, layers_by_comiket[comiket_no], name))
        if basemap is None:
            if given_catalog is not None and given_catalog.comiket_no == comiket_no:
                # A table check asked for by --catalog must run.
                given_catalog_used = True
                run(f"tables for {name}", [checks.Problem(name, "tables", f"cannot check the tables without a base map ({base_name})")])
            else:
                notes.append(f"tables for {name}: skipped, no base map")
            continue
        # A given catalog is for one Comiket; with the bundled registrations the
        # others use their own. A registration given by name always uses it, so
        # a wrong pair fails.
        if given_catalog is not None and (args.registration or given_catalog.comiket_no == comiket_no):
            catalog = given_catalog
            given_catalog_used = True
        else:
            catalog_path = mapdata.default_catalog_path(comiket_no) if isinstance(comiket_no, int) else None
            if catalog_path is None or not catalog_path.exists():
                notes.append(f"tables for {name}: skipped, no catalog (pass --catalog)")
                continue
            if not mapdata.is_sqlite(catalog_path):
                notes.append(f"tables for {name}: skipped, {checks.display(catalog_path)} is not a SQLite database (run `git lfs pull`)")
                continue
            catalog = mapdata.open_catalog(catalog_path)
        run(f"tables for {name} from {checks.display(catalog.path)}", checks.check_tables(registration, basemap, catalog, name))

    if given_catalog is not None and not given_catalog_used:
        run(
            f"tables from {checks.display(args.catalog)}",
            [
                checks.Problem(
                    checks.display(args.catalog),
                    "tables",
                    f"the catalog is C{given_catalog.comiket_no}, and no registration checked is for C{given_catalog.comiket_no}",
                )
            ],
        )

    run("venue styles", make_styles.check_committed())
    for path in sorted(mapdata.STYLE_FILES["light"].parent.glob("*.json")):
        name = checks.display(path)
        run(f"sizes in {name}", checks.style_size_problems(mapdata.load_json(path), name))

    for problem in problems:
        print(problem)
    for note in notes:
        print(f"  {note}")
    failing = problems if args.strict else checks.errors(problems)
    print(f"Map data: {'FAILED' if failing else 'OK'}")
    return 1 if failing else 0


if __name__ == "__main__":
    sys.exit(main())
