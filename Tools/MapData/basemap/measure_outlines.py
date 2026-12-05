#!/usr/bin/env python3
"""Measure how far each polygon edge of the base map sits from the nearest
edge in the GSI aerial photo.

For every edge of 15 m or more, the script samples the photo's brightness
gradient across the edge at offsets of up to ±6 m (`--search`), and reports
the offset with the strongest edge. A positive offset means the photo's edge
lies to the left of the edge's direction (north up). A peak at the end of the
window is reported as past the window and left out of the figures. `conf` is
the peak over the median of the profile; below
about 2 the photo shows no clear edge there (a wall under a roof, a shadow),
and the offset is not meaningful.

Usage:
  python3 measure_outlines.py base.geojson [--class building] [--tiles DIR]

Needs numpy, opencv-python-headless and pillow. Tiles are downloaded once
into DIR (default ./gsi-tiles) from cyberjapandata.gsi.go.jp at zoom 18.
"""

import argparse
import json
import math
import os
import statistics
import time
import urllib.request

import cv2
import numpy as np
from PIL import Image

ZOOM = 18
TILE_URL = "https://cyberjapandata.gsi.go.jp/xyz/seamlessphoto/{z}/{x}/{y}.jpg"


def lnglat_to_px(lng, lat):
    n = 256 * 2**ZOOM
    s = math.sin(math.radians(lat))
    return (lng + 180) / 360 * n, (0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)) * n


def metres_per_px(lat):
    return 156543.03392 * math.cos(math.radians(lat)) / 2**ZOOM


def mosaic(features, tiles_dir):
    pts = [lnglat_to_px(*c) for f in features for c in f["geometry"]["coordinates"][0]]
    x0, y0 = int(min(p[0] for p in pts) // 256) - 1, int(min(p[1] for p in pts) // 256) - 1
    x1, y1 = int(max(p[0] for p in pts) // 256) + 1, int(max(p[1] for p in pts) // 256) + 1
    os.makedirs(tiles_dir, exist_ok=True)
    image = Image.new("L", ((x1 - x0 + 1) * 256, (y1 - y0 + 1) * 256))
    for tx in range(x0, x1 + 1):
        for ty in range(y0, y1 + 1):
            path = os.path.join(tiles_dir, f"{ZOOM}_{tx}_{ty}.jpg")
            if not os.path.exists(path):
                req = urllib.request.Request(TILE_URL.format(z=ZOOM, x=tx, y=ty),
                                             headers={"User-Agent": "map-data-check/1.0"})
                with urllib.request.urlopen(req, timeout=30) as r, open(path, "wb") as f:
                    f.write(r.read())
                time.sleep(0.2)
            image.paste(Image.open(path).convert("L"), ((tx - x0) * 256, (ty - y0) * 256))
    return np.array(image, np.float32), (x0 * 256, y0 * 256)


def edge_profile(gx, gy, p0, p1, mpp, search_m=4.0, step_px=0.25):
    p0, p1 = np.array(p0), np.array(p1)
    d = p1 - p0
    length = float(np.linalg.norm(d))
    t = d / length
    # Image rows grow southward, so (t[1], -t[0]) is the left of the edge's
    # direction as seen on a north-up map.
    n = np.array([t[1], -t[0]])
    ts = np.linspace(0.15, 0.85, max(10, int(length * 0.7)))
    search = search_m / mpp
    offsets = np.arange(-search, search + step_px, step_px)
    profile = []
    for o in offsets:
        pts = p0[None, :] + ts[:, None] * d[None, :] + o * n[None, :]
        x = pts[:, 0].astype(np.float32)[None, :]
        y = pts[:, 1].astype(np.float32)[None, :]
        vx = cv2.remap(gx, x, y, cv2.INTER_LINEAR)[0]
        vy = cv2.remap(gy, x, y, cv2.INTER_LINEAR)[0]
        profile.append(float(np.median(np.abs(vx * n[0] + vy * n[1]))))
    profile = np.array(profile)
    i = int(profile.argmax())
    # A peak on the first or last sample may continue past the window: the
    # true offset is unknown, at least the search distance.
    at_limit = i in (0, len(profile) - 1)
    return offsets[i] * mpp, profile[i] / (float(np.median(profile)) + 1e-6), length * mpp, at_limit


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("geojson")
    ap.add_argument("--class", dest="cls", action="append", default=None)
    ap.add_argument("--tiles", default="gsi-tiles")
    ap.add_argument("--min-conf", type=float, default=2.0)
    ap.add_argument("--search", type=float, default=6.0, help="search distance either side, metres")
    args = ap.parse_args()
    classes = args.cls or ["building"]
    features = [f for f in json.load(open(args.geojson))["features"]
                if f["properties"]["class"] in classes and f["geometry"]["type"] == "Polygon"]
    image, origin = mosaic(features, args.tiles)
    image = cv2.GaussianBlur(image, (0, 0), 0.8)
    gx = cv2.Sobel(image, cv2.CV_32F, 1, 0, ksize=3)
    gy = cv2.Sobel(image, cv2.CV_32F, 0, 1, ksize=3)
    all_offsets = []
    all_beyond = 0
    for f in features:
        ring = f["geometry"]["coordinates"][0]
        mpp = metres_per_px(ring[0][1])
        px = [(x - origin[0], y - origin[1]) for x, y in (lnglat_to_px(*c) for c in ring)]
        rows = []
        for a, b in zip(px, px[1:]):
            if math.dist(a, b) * mpp < 15:
                continue
            rows.append(edge_profile(gx, gy, a, b, mpp, search_m=args.search))
        good = [abs(o) for o, conf, _, limit in rows if conf >= args.min_conf and not limit]
        beyond = sum(1 for _, conf, _, limit in rows if conf >= args.min_conf and limit)
        all_offsets += good
        all_beyond += beyond
        summary = (f"median {statistics.median(good):.2f} m, max {max(good):.2f} m" if good else "no clear edge")
        print(f"{f['properties']['id']}: {len(good)}/{len(rows)} edges measured, {summary}; "
              f"{beyond} past the {args.search:g} m window")
        for o, conf, length, limit in rows:
            flag = "  past the window" if limit else ""
            print(f"    edge {length:6.1f} m  offset {o:+.2f} m  conf {conf:5.1f}{flag}")
    if all_offsets:
        within = sum(1 for o in all_offsets if o <= 2.0)
        print(f"all: {within}/{len(all_offsets)} measured edges within 2 m; "
              f"median {statistics.median(all_offsets):.2f} m, max {max(all_offsets):.2f} m; "
              f"{all_beyond} more edges more than {args.search:g} m off (not in the figures)")


if __name__ == "__main__":
    main()
