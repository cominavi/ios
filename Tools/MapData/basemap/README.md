# Base map of Tokyo Big Sight

`build_basemap.py` writes `ComiNavi/Resources/MapData/BigSight/base.geojson`
(schema: `../schema/basemap.v1.schema.json`, design:
`docs/design/map-vector.md`). Issue: cominavi/cominavi#78.

## Sources

| What | Source | How it is placed |
|---|---|---|
| Building footprints | OpenStreetMap ways (ids in `OSM_BUILDINGS`) | As mapped; checked against the GSI aerial photo with `measure_outlines.py` |
| Hall inner walls, galleria, atrium, Entrance Hall, Entrance Plaza | Tokyo Big Sight's campus plan, [`Facility_all_df.pdf`](https://www.bigsight.jp/organizer/facilities/pdf/Facility_all_df.pdf): page 1 (1F, with the 4F insets), page 2 (2F) | Traced in PDF points; one affine transform per building from plan points to the aerial photo (`PLAN_TRANSFORMS`) |
| Connecting Bridge and the covered walkway to the Entrance Hall | GSI aerial photo (`seamlessphoto`, zoom 18); both appear on the campus plan, 2F | Traced on the photo, because the plan draws them several metres off |
| Yagura Bridge (2F) and its north stairs (1F–2F) | OpenStreetMap ways 541645572 and 438228292 (`OSM_WALKWAYS`, `OSM_VERTICALS`); both appear on the campus plan, 2F, and in the visitor guide | As mapped; the stairs are a point at the middle of the flight |
| Site boundary | Union of the buildings, halls and walkways, closed over gaps under 50 m | Computed |

## Attribution

Where the app shows this map, credit both:

- OpenStreetMap: 「© OpenStreetMap contributors」 (ODbL 1.0) for the building
  footprints, the Yagura Bridge and its stairs.
- GSI: 「国土地理院の地理院タイル（全国最新写真（シームレス））を加工して作成」
  (Public Data License 1.0). The plan transforms, the Connecting Bridge and its
  walkway come from the aerial photo, so the geometry is an edited work of it.

The transforms were fitted by maximising the correlation between the plan's
lines and the edges of the aerial photo (OpenCV ECC), building by building.
The 4F insets on page 1 are the same plan moved by (-227.63, -90.98) points,
which is the offset of their leader lines; page 2 is page 1 moved by
(-3.4, -68.6) points.

## Rebuild

```sh
python3 Tools/MapData/basemap/build_basemap.py \
  --out ComiNavi/Resources/MapData/BigSight/base.geojson
python3 Tools/MapData/basemap/measure_outlines.py ComiNavi/Resources/MapData/BigSight/base.geojson
```

`osm-ways.json` is the input for the OpenStreetMap ways and their nodes: the
five buildings (543048841, 577366022, 154080995, 740163677, 154080988), the
Yagura Bridge (541645572), its north stairs (438228292) and the escalator
beside them (181086815). © OpenStreetMap contributors, ODbL 1.0. To take later
edits, fetch each way from the OpenStreetMap API, one request each, and pass the
merged answer with `--osm`:

```sh
for w in 543048841 577366022 154080995 740163677 154080988 541645572 438228292 181086815; do
  curl -s "https://api.openstreetmap.org/api/0.6/way/$w/full.json" -o "way-$w.json"; sleep 1
done
jq -s '{elements: (map(.elements) | add)}' way-*.json > osm.json
```

`build_basemap.py` needs `shapely`. The checked-in file was built with
Shapely 2.2.0 on GEOS 3.14.1 (macOS arm64 wheel); another GEOS build can give
a site ring with a few more vertices, millimetres apart. `measure_outlines.py`
needs `numpy`,
`opencv-python-headless` and `pillow`.

## Status

First draft, 2026-12-06. Contains the site, five buildings, the 16 halls on
their levels (W3, W4, S3, S4 on 4F), the East Galleria (1F and 2F), the
Connecting Bridge and its walkway to the Entrance Hall, the Entrance Hall and
Entrance Plaza (2F), the Yagura Bridge (2F) and its north stairs, the West
Atrium (1F), and a label for each hall.

Not yet: doorways, the other stairs, escalators and elevators, facilities, the 4F
walkways between the West and South halls, the station walkways, and edge
corrections where an OpenStreetMap footprint is more than 2 m off the photo.

Measured on 2026-12-06 with `measure_outlines.py` (±6 m window): 36 of 60
building edges lie within 2 m of the photo's edge; median 1.64 m, max 5.64 m.
The East footprint follows the roof of the halls and leaves out the service
strips, so the site boundary also takes in the halls.

## Table registration

```sh
python3 Tools/MapData/basemap/build_registration.py --event 108 --catalog webcatalog108.db \
  --out ComiNavi/Resources/MapData/BigSight/registration-c108.json
python3 Tools/MapPreview/check.py --event 108 --catalog webcatalog108.db
```

Each hall's control points pair a corner of its walls on the official hall map
(the `LWMP` images, in the catalog's high-resolution units) with the same corner
on the campus plan, placed by the building transform above. The points are
listed in `OFFICIAL_CORNERS`; the fit is `Tools/MapPreview/mapdata.py`'s.

C108, 2026-12-06: E1–E3, S1 and S2 are registered and pass the tables-in-hall
check. E7, W1 and W2 are left out (`PENDING`), because the official map is not
to scale there and no affine of any 4 or more of their corners keeps every
table inside the plan's walls:

- E7: the map draws the diagonal wall about 8 m further out than the plan; 33
  of 1001 tables along it lie up to 8.6 m outside the hall.
- W1 and W2: the map draws the hall wider on the West Atrium side than the
  plan; 12 tables in each hall, next to the atrium, lie up to 6.2 m outside.

Registering them needs a decision: a tolerance for these halls, a piecewise
registration in the schema, or hall outlines that follow the official map.
