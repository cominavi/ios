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
| Site boundary | Union of the buildings and walkways, closed over gaps under 50 m | Computed |

The transforms were fitted by maximising the correlation between the plan's
lines and the edges of the aerial photo (OpenCV ECC), building by building.
The 4F insets on page 1 are the same plan moved by (-227.63, -90.98) points,
which is the offset of their leader lines; page 2 is page 1 moved by
(-3.4, -68.6) points.

## Rebuild

```sh
# OpenStreetMap ways (polite: one request)
curl -s --data-urlencode 'data=[out:json];way(id:543048841,577366022,154080995,740163677,154080988);out body;>;out skel qt;' \
  https://overpass-api.de/api/interpreter -o osm.json
python3 Tools/MapData/basemap/build_basemap.py --osm osm.json \
  --out ComiNavi/Resources/MapData/BigSight/base.geojson
python3 Tools/MapData/basemap/measure_outlines.py ComiNavi/Resources/MapData/BigSight/base.geojson
```

`build_basemap.py` needs `shapely`; `measure_outlines.py` needs `numpy`,
`opencv-python-headless` and `pillow`.

## Status

First draft, 2026-12-06. Contains the site, five buildings, the 16 halls on
their levels (W3, W4, S3, S4 on 4F), the East Galleria (1F and 2F), the
Connecting Bridge and its walkway to the Entrance Hall, the Entrance Hall and
Entrance Plaza (2F), the West Atrium (1F), and a label for each hall.

Not yet: doorways, stairs, escalators and elevators, facilities, the 4F
walkways between the West and South halls, the station walkways, and edge
corrections where an OpenStreetMap footprint is more than 2 m off the photo.
