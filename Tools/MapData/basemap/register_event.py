#!/usr/bin/env python3
"""Register a new Comiket's tables on the vector map in one command.

    python3 Tools/MapData/basemap/register_event.py --event 109 --catalog webcatalog109.db --like 108

Steps, each one stops the run when it fails:

1. `build_registration.py` writes `registration-c<N>.json` into the app
   bundle's map data. With `--like`, it takes the earlier event's control
   points and regions, after it checks that the new catalog draws every map
   and hall at the same size and place and has every block a region names.
2. The halls: the registered halls are the catalog's halls with tables, and
   they must be the halls that the event layer gives to circles.
3. `check.py --event N --catalog`: every table inside its hall's walls, no two
   tables overlapping, and the registration and the event layer on the base
   map.
4. `Scripts/test`: the app's tests, which load every bundled registration.

It does not look at the map for you. Before a commit, open each hall in the
preview tool (`python3 Tools/MapPreview/serve.py --event N --catalog ...`)
and in the app, and compare the tables with the official hall maps.
"""

import argparse
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "Tools", "MapPreview"))

import build_registration  # noqa: E402
import checks  # noqa: E402

BUNDLED = os.path.join(ROOT, "ComiNavi", "Resources", "MapData")


def step(title):
    print(f"\n== {title}", flush=True)


def run(command):
    print("$ " + " ".join(command), flush=True)
    status = subprocess.call(command, cwd=ROOT)
    if status != 0:
        raise SystemExit(f"failed ({status}): {' '.join(command)}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--event", type=int, required=True)
    ap.add_argument("--catalog", required=True, help="the Circle.ms main database for this event")
    ap.add_argument("--like", type=int, help="an earlier event whose control points and regions to take")
    ap.add_argument("--event-layer", help="default: the bundled EventLayers/comiket-<N>.json")
    ap.add_argument("--no-app-tests", action="store_true", help="skip Scripts/test")
    args = ap.parse_args()
    catalog = os.path.abspath(args.catalog)
    out = os.path.join(BUNDLED, "BigSight", f"registration-c{args.event}.json")
    layer_path = args.event_layer or os.path.join(BUNDLED, "EventLayers", f"comiket-{args.event}.json")

    step(f"1. Registration for C{args.event}" + (f", with C{args.like}'s points" if args.like else ""))
    data, missing = build_registration.build(args.event, catalog, like=args.like)
    with open(out, "w") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)
        f.write("\n")
    for hall in data["halls"]:
        regions = f", {len(hall['regions'])} region(s)" if hall.get("regions") else ""
        print(f"{hall['area']} -> {hall['hall']}: {len(hall['controlPoints'])} points, RMS {hall['rmsMeters']:.2f} m{regions}")
    print(f"-> {os.path.relpath(out, ROOT)}")
    if missing:
        raise SystemExit(f"halls with tables and no control points: {', '.join(missing)}")

    step("2. Halls with circles")
    if not os.path.exists(layer_path):
        raise SystemExit(f"no event layer at {layer_path}: pass --event-layer")
    with open(layer_path) as f:
        layer = json.load(f)
    problems = checks.hall_use_problems(data, layer, os.path.relpath(out, ROOT))
    for problem in problems:
        print(problem)
    if problems:
        raise SystemExit("the registered halls are not the event layer's circle halls")
    print("registered, and circles in the event layer: " + ", ".join(sorted(h["hall"] for h in data["halls"])))

    step("3. Tables inside the walls, without overlaps")
    command = [sys.executable, "Tools/MapPreview/check.py", "--event", str(args.event), "--catalog", catalog]
    if args.event_layer:
        command += ["--event-layer", os.path.abspath(args.event_layer)]
    run(command)

    if args.no_app_tests:
        step("4. App tests: skipped (--no-app-tests)")
    else:
        step("4. App tests")
        run(["Scripts/test"])

    print(f"\nDone. Look at every hall in the preview tool and the app before a commit:\n"
          f"  python3 Tools/MapPreview/serve.py --event {args.event} --catalog {args.catalog}")


if __name__ == "__main__":
    main()
