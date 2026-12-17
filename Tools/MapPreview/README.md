# Venue map preview and registration tool

A local web page that draws our vector map of Tokyo Big Sight with the app's
own venue style, over the GSI aerial photo and over the official hall maps. It
places the catalog's tables through a fitted transform per hall, measures
position errors in metres, and checks the data. It replaces the old
drag-to-align tool (`Tools/MapAlignment`). The design it implements is
[`docs/design/map-vector.md`](../../docs/design/map-vector.md); the data
contract is in [`Tools/MapData`](../MapData/README.md).

Python 3.9 or later, standard library only. The page loads MapLibre GL JS
6.21.0 from unpkg, so it needs a network connection.

## Run it

```sh
python3 Tools/MapPreview/serve.py --event 109
```

It opens <http://127.0.0.1:8766/>. The terminal lists the files it found:

| What | Default, in order | Option |
|---|---|---|
| Base map | `ComiNavi/Resources/MapData/BigSight/base.geojson`, else the fixture | `--base-map` |
| Event layer | `ComiNavi/Resources/MapData/EventLayers/comiket-<N>.json`, else `../server/src/lib/event-layer/data/comiket-<N>.json` (a sibling `cominavi/server` checkout), else the fixture | `--event-layer` |
| Registration | `ComiNavi/Resources/MapData/BigSight/registration-c<N>.json` (made by the first save) | `--registration` |
| Catalog (tables) | `../collector/out/catalog-seed/webcatalog<N>.db`, else the newest `main.sqlite` the Debug app downloaded in a simulator | `--catalog` |
| Official maps | the newest `image.sqlite` the Debug app downloaded in a simulator | `--image-database` |
| Styles | `ComiNavi/Resources/MapStyles/VenueLight.json` and `VenueDark.json`, the files the app bundles | — |

Without a catalog the page draws no tables; without an image database it draws
no official map. Both are optional. The page marks a fixture in yellow, so a
review never mistakes it for real data.

`--port` changes the port; `--no-open` does not open a browser.

## What the page does

- **View.** Level 1F, 2F or 4F, light or dark, the event day and an optional
  local time (event features with `from`/`until` outside it disappear), and the
  label language. The filters are the ones the app sets: see "Style" in the
  design.
- **Underlays.** Opacity sliders for the GSI aerial photo, the official map of
  each registered hall, and the vector fills. *Check against photo* shows the
  photo with faint fills, so the outlines lie on the photo.
- **Measure.** Turn it on and click a point on the photo: the page shows the
  distance in metres to the nearest edge of a base map or event layer feature
  on the current level, and draws the line to it.
- **Register a hall.** Choose a catalog hall (`ComiketAreaWC` with an
  `allFilename`) and its base map hall. *Add four corners*, then for each corner
  click it on the official map (the pane on the right; scroll to zoom, drag to
  pan) and then on the aerial photo. You can type map units instead, and drag a
  numbered marker on the map to adjust a photo point. With three or more points
  the page fits a least-squares transform with no shear (a turn and one scale
  per map axis, `fitOrthogonal`) in local metres and shows each point's
  residual and the RMS in metres; the tables, block letters and official map
  move at once. A residual above 1 m is red. *Save registration* needs four or
  more points per hall; the server refits from the points, checks the result
  and writes `registration-c<N>.json` in the schema's format. Use inner
  corners of the hall walls: the hall polygon is the inner wall, and every
  table must lie inside it. A hall's `regions` (blocks whose tables use their
  own transform, see `docs/design/map-vector.md`) are drawn with their own
  transform. The page does not edit them; a save keeps and refits them.
- **Checks.** The same checks as the command line, on the files the page shows.

The units of the official map are the catalog's high-resolution units
(`ComiketLayoutWC.xpos2`/`ypos2`), the pixels of the `LWMP<day><filename>`
images. A hall's part of the image is its `ComiketAreaWC` box; when that box
does not hold the hall's tables (C108 西２ has a wrong `x2`), the tool uses the
low-resolution box scaled up.

## Command-line checks

```sh
python3 Tools/MapPreview/check.py                                  # what Scripts/check runs
python3 Tools/MapPreview/check.py --event 109 --catalog path/to/webcatalog109.db
python3 Tools/MapPreview/check.py --event 109                       # and ../server/src/lib/event-layer/data/comiket-109.json
python3 -m unittest discover -s Tools/MapPreview/tests             # the checks' own tests
```

| Check | Fails when |
|---|---|
| Base map | The schema is broken; an id repeats; a ring is open or clockwise; a position has more than 7 decimals; a corner of a hall is more than 0.3° from a right angle (except the halls in `HALL_CORNER_EXCEPTIONS`, E7 and E8, which have diagonal walls); a doorway's `connects` or a label's `labelFor` does not resolve; a doorway is more than 1 m from a feature it connects, or lists a level that one of them lacks. Warns when a hall or walkway is not reached from the main network (the one with the most spaces other than street paths of kind `path`), and when a way up has no walkway or hall within 5 m on one of its levels (of its landing on that level, if it has one; else of its point, the middle of a flight up to about 10 m long). A landing on a level that the way up does not list is an error. In the network, walkways on a level join where they overlap or come within 0.5 m, a doorway joins the two features it connects, and a way up joins the floors it stands on (one landing per floor: the nearest walkway or hall within 5 m; a walkway wins a tie); it never joins two spaces on one floor. |
| Event layer | The schema is broken; a feature or ticket has no `source` with a `url` or a `document` and `page`, or no `checkedOn`; a `hall`, `via`, `continuesTo`, ticket or day does not resolve. With the base map: an entrance is inside a hall or building, off the walkways and more than 3 m from a doorway or a walkway's edge; a queue area (its outline every 0.5 m and a 2 m grid inside it) reaches more than 1 m into a hall, or more than 1 m into a building past its wall and off its walkways; a route does the same at any point, every 0.5 m along it; an area of an outdoor kind (`cosplay`, `ticketExchange`, `other`) is checked as a queue area; an area of an indoor kind (`changingRoom`, `closed`, `corporate`, `firstAid`) has a sample point more than 1 m outside every hall, building and walkway of its level (the site does not count: it is all the grounds). Warns, and does not fail, when all of an indoor area is more than 100 m from them: it is in a building that the base map does not draw, such as the TFT building. A line walkway counts as a walkway. The fit is skipped when the base map breaks its schema. Warns when an entrance is in open ground more than 3 m from a doorway or walkway (the base map does not draw the outdoor ground yet). A route repeats a vertex (two within 0.5 m); doubles back, by more than 100° next to a leg shorter than 12 m or by more than 150° anywhere, also where a segment meets the stairs in its `via` (the line from one landing to the other is the leg between the segments); or zigzags (three or more turns of more than 30°, each the other way, with legs shorter than 25 m between them: a street crossing has two). Warns, against `osm-context.json` (OpenStreetMap around the venue), when a queue area or an outdoor area on 1F stands on a road (within half its width of a ground-level road other than a parking aisle or a driveway: the `width` tag, else 3.25 m a lane, else a width by `highway`), reaches more than 1 m into a building that the base map does not draw and that it does not surround whole, or has an edge of 5 m or more that runs along a longitude or latitude line, or that is more than 10° from parallel or at right angles to every street, wall, parking lot edge and shore within 30 m. With `--event N` and no `--event-layer`, the check reads `../server/src/lib/event-layer/data/comiket-N.json` when that checkout exists. |
| Registration | The schema is broken; a hall is not in the base map; a stored residual, RMS or transform, of a hall or of a region, disagrees with a refit of the points (`mapdata.fit_orthogonal`) by more than 5 cm; a stored transform shears the map's axes by more than 0.2°. |
| Tables | With a catalog: a table of a registered hall lies more than 5 cm outside its hall polygon, or two tables of a hall overlap by more than 5 cm (a separating axis test on the placed tables, in metres). The catalog is `--catalog` when it is for the registration's Comiket, else the bundled demo catalog (C104, after `git lfs pull`), else the collector's `webcatalog<N>.db`. Skipped without a catalog, as in CI, which does not pull Git LFS files. Warns when the catalog is not the one the points were taken from, a hall with tables has no registration, or a region holds none of its hall's tables. |
| Styles | `VenueLight.json` or `VenueDark.json` differs from what `make_styles.py` writes. |

Warnings do not fail the check unless you pass `--strict`.

## OpenStreetMap around the venue

`osm-context.json` is a snapshot of the OpenStreetMap ways around Tokyo Big
Sight that the event layer checks compare queue and outdoor areas with: roads
(`highway`), buildings, parking lots and the coastline, with their geometry.
One Overpass query of the box 35.6255,139.7840 to 35.6390,139.8040, made on
2026-12-18; one way per line. The app does not use it. © OpenStreetMap
contributors, ODbL 1.0.

To take later edits, run its `query` on an Overpass server again and keep one
member per way with the same tags.

## The venue styles

`make_styles.py` writes `ComiNavi/Resources/MapStyles/VenueLight.json` and
`VenueDark.json` from one layer list and two palettes. Edit the script and run
it:

```sh
python3 Tools/MapPreview/make_styles.py
```

The files are in the app target's synchronized `ComiNavi` folder, so Xcode
bundles them; no project file change is needed. The script also writes the
street map under the venue, `StreetsLight.json` and `StreetsDark.json`, from
`streets.py`.

## Aerial photo terms

Checked on 2026-12-06 against the GSI [tile list](https://maps.gsi.go.jp/development/ichiran.html)
and the [GSI content terms](https://www.gsi.go.jp/kikakuchousei/kikakuchousei40182.html).

- **Tiles.** 全国最新写真（シームレス）,
  `https://cyberjapandata.gsi.go.jp/xyz/seamlessphoto/{z}/{x}/{y}.jpg`, zoom 14
  to 18. The page requests no zoom above 18 and scales the zoom 18 tiles beyond it.
- **Use.** The tile list puts this set in
  "基本測量成果以外で出典の記載のみで利用可能なもの". A local tool that loads the
  tiles in real time needs no application under the Survey Act, only the
  attribution.
- **Attribution.** 「地理院タイル」 (or 「国土地理院」) with a link to
  <https://maps.gsi.go.jp/development/ichiran.html>. In English, for example,
  "Aerial photo: GSI 地理院タイル". The page shows
  「地理院タイル（全国最新写真（シームレス））」 with that link while the photo is
  visible. That credit covers the venue. Tiles with GRUS imagery (about
  20°24′–20°27′ N, 136°03′–136°08′ E, far from Tokyo) also need
  「GRUS画像（© Axelspace）」; the tool is not for that area.
- **No copies.** Do not bulk-download the tiles, and do not store or commit
  them into this repository or the app. The page loads tiles from GSI on
  demand. MapLibre can reuse recent tiles from memory, and the browser may also
  cache tile responses.
- **Edited works.** The content terms (PDL 1.0) ask that a work made by editing
  the content says so, for example
  「地理院タイル（全国最新写真（シームレス））を加工して作成」, and that it does not
  look as if GSI made it. The base map (#78) records `aerial` sources, and the
  app's attributions must carry that line.

## Files

| File | What it is |
|---|---|
| `serve.py` | The local server: data, official map images, saving the registration. |
| `web/` | The page: `index.html`, `app.js`, `app.css`. |
| `mapdata.py` | Paths, the catalog reader, the fit with no shear (and the affine fit it replaced), polygon helpers. |
| `checks.py` | The checks, shared by `check.py` and the page. |
| `osm-context.json` | OpenStreetMap roads, buildings, parking lots and coastline around the venue, for the event layer checks. |
| `schema_lite.py` | A small JSON Schema validator for the keywords the schemas use. |
| `check.py` | The command-line checks. |
| `make_styles.py` | Writes the venue styles. |
| `tests/` | `unittest` tests for the checks, the fit and the styles. |

The old calibration files (`Tools/MapAlignment/calibration*.json`) were removed
with the old tool: no code read them. `BigSightCampus.swift` holds the hand
calibration in code until #80 replaces it with the registration.
