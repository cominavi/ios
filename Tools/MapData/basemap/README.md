# Base map of Tokyo Big Sight

`build_basemap.py` writes `ComiNavi/Resources/MapData/BigSight/base.geojson`
(schema: `../schema/basemap.v1.schema.json`, design:
`docs/design/map-vector.md`). Issue: cominavi/cominavi#78.

## Sources

| What | Source | How it is placed |
|---|---|---|
| Building footprints | OpenStreetMap ways (ids in `OSM_BUILDINGS`); the East halls and the Conference Tower's 1F low wing from the campus plan (`PLAN_BUILDINGS`), because their OpenStreetMap footprints leave out the annexes and the low wing | As mapped, or by the building transform; checked against the GSI aerial photo with `measure_outlines.py` |
| Hall inner walls, galleria, atrium (1F, 4F), the Conference Tower 1F foyer, its east forecourt (1F) and the Entrance Hall bridge 1F lobby and corridor, the 1F waterside walk by the West Halls, Rooftop Exhibition Area, the corridor to S3/S4 and the South Halls 4F passage (4F), Entrance Hall, Entrance Plaza, Event Plaza, South Concourse, South Halls 2F passage, U11 deck | Tokyo Big Sight's campus plan, [`Facility_all_df.pdf`](https://www.bigsight.jp/organizer/facilities/pdf/Facility_all_df.pdf): page 1 (1F, with the 4F insets), page 2 (2F) | Traced in PDF points; one transform per building from plan points to the aerial photo (`PLAN_TRANSFORMS`): a turn and one scale per plan axis, with the axes at right angles, so a rectangle on the plan is a rectangle on the ground (see the comment at `_orthogonal`); the 2F decks around the Conference Tower use `conference-2f`, fitted to the deck itself, because the tower's roof (the `conference` fit) leans about 20 m in the photo |
| Stairs, escalators, elevators (`PLAN_VERTICALS`) | The campus plan, page 1 and page 2 | The plan's own labels: "UP" (page 1) at the foot of a flight, "DWON" (page 2) at its head, "EV" at an elevator, or the elevator symbol (a car in a shaft, its door marked) where page 1 has no label; a Galleria point is the midpoint of the two labels. Placed by the building transforms. At each Galleria void the plan draws broad treaded stairs at one end and narrow escalator lanes at the other |
| Doorways (`PLAN_DOORWAYS`) | The campus plan, page 1 and the 4F inset | A point on a hall wall that opens on a walkway. On E1–E6 it is each of the two banks of doors, one on each side of the stair core in the middle of the wall. The doors are on the Galleria's edge. Behind each bank an anteroom (`walkway.eN-anteroom-K`, 8.7–10.2 m deep, as wide as the plan's gap between the stair core and the rooms) leads to the hall outline, which is the exhibition floor; an `opening` joins the anteroom and the hall. Elsewhere it is the middle of the shared wall, and it stands for the doors along that wall |
| Toilets (`TOILETS`) | The venue's per-building plans [`E_E_all.pdf`](https://www.bigsight.jp/organizer/facilities/pdf/E_E_all.pdf), [`E_W_all.pdf`](https://www.bigsight.jp/organizer/facilities/pdf/E_W_all.pdf), [`E_S_all.pdf`](https://www.bigsight.jp/organizer/facilities/pdf/E_S_all.pdf) | Each toilet label has a leader line to its room. Each drawing (1F; 4F for West and South) is registered to the campus plan by an affine transform fitted on the two line drawings (OpenCV ECC); the leader ends are stored in campus plan coordinates. Men's and women's rooms less than 6 points apart are one point; the name tells men's, women's or both. The venue's [wheelchair guide](https://www.bigsight.jp/english/visitor/services/pdf/wheelchair_e_facility.pdf) marks the toilet blocks with a wheelchair-accessible restroom; each gets an `accessibleToilet` point. The building plans do not cover 2F or the Conference Tower: there the floor guide and the wheelchair guide show the restrooms, their marks are placed by an affine transform fitted on the OpenStreetMap shops of the same floor (residuals 5–13 m), and each point is in the toilet block that the campus plan draws nearest (about ±10 m). Ids are fixed in the table |
| Other facilities (`OSM_FACILITIES`, `PLAN_FACILITIES`, `GUIDE_FACILITIES`) | The venue's floor guide, [`bigsight_map_color_j.pdf`](https://www.bigsight.jp/download/pdf/bigsight_map_color_j.pdf) (an axonometric drawing, not to scale), says what is where. OpenStreetMap (`osm-facilities.json`) gives the position where it has the place. The smoking areas come from Diagram 13 of the venue's [facilities manual](https://www.bigsight.jp/organizer/download/pdf/E_facilities_manual.pdf), page 19 | 19 points from OpenStreetMap: shops, food, the Entrance Hall ATM and information desk, the two stations, the garden toilets. 10 points on the campus plan: the two first-aid rooms and the East information desk, read from where the venue's documents draw them among plan features (about ±10 m); 7 smoking areas, from Diagram 13 registered to the plan floor by floor (OpenCV ECC). 3 points from an affine transform of the floor guide fitted on the OpenStreetMap shops of the same floor (residuals 1–17 m) |
| Connecting Bridge and the covered walkway to the Entrance Hall | GSI aerial photo (`seamlessphoto`, zoom 18); both appear on the campus plan, 2F | Traced on the photo, because the plan draws them several metres off |
| Yagura Bridge (2F) and its north stairs (1F–2F) | OpenStreetMap ways 541645572 and 438228292 (`OSM_WALKWAYS`, `OSM_VERTICALS`); both appear on the campus plan, 2F, and in the visitor guide | As mapped; the stairs are a point at the middle of the flight, with `landings` at its two end nodes (1F: the foot on the East Promenade; 2F: the top on the bridge) |
| Street-level paths (1F, `OSM_PATHS`) | OpenStreetMap footways (`osm-paths.json`): sidewalks, crossings and promenades at street level | Line walkways of kind `path`, as mapped. The parts follow the C109 event layer's 1F routes between the stations, the parking and the halls: the segments within 8 m of a route, the shortest footway path between a route's vertices where it is at most 1.3 times the route, and the shortest links that join the rest into one network. They are not in the site boundary |
| On-site outdoor paths (1F, `SITE_PATHS`) | Campus plan, page 1; OpenStreetMap service roads; GSI aerial photo | Line walkways of kind `path`. Around the East halls: the apron between the walls of E1-E3 and the curb of the ring road and along the end walls of E1 and E4 (traced on the campus plan), and the ring road around E4-E6 and between the halls and E7-E8, the driveway north of E7, and the driveway between E7-E8 and the East parking lot past the forecourt south of E8 (OpenStreetMap ways 200603762, 543054547, 577366023, 608585335 and 222078267, kept in `osm-paths.json`). The north aisle of the East parking lot to the C109 East entrance is traced on the aerial photo. The paths join the street paths at OpenStreetMap nodes, so `check.py` finds one network. Neutral: the map draws no open or closed state. OpenStreetMap has almost no footway on the site outside the garden |
| Site boundary | Union of the buildings, halls and walkways, and the ground north of the Conference Tower up to the sidewalk of 豊洲有明線 (`SITE_GROUND`, traced from OpenStreetMap way 381863136), closed over gaps under 50 m | Computed. Without `SITE_GROUND` the street map's garden, footpaths and an offset second outline of the walkway from the Connecting Bridge showed through a notch on every floor |

## Names

Every `name` has `ja` and `en` from the sources above, and `ko`, `zh-Hans`
and `zh-Hant` from `name_translations.py`, by English name, in the app's own
terms. A new place needs a row there, or the build stops.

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

`osm-facilities.json` is a snapshot of the OpenStreetMap nodes (and one way's
centre) of the facilities, from two Overpass queries of the Big Sight area on
2026-12-06. © OpenStreetMap contributors, ODbL 1.0.

`osm-paths.json` is a snapshot of the street-level OpenStreetMap footways and
their nodes, from one Overpass query of the Big Sight area on 2026-12-06.
`OSM_PATHS` names the part of each way that the map uses. © OpenStreetMap
contributors, ODbL 1.0.

`osm-ways.json` is the input for the OpenStreetMap ways and their nodes: the
four buildings (577366022, 154080995, 740163677, 154080988), the
Yagura Bridge (541645572), its north stairs (438228292) and the escalator
beside them (181086815). © OpenStreetMap contributors, ODbL 1.0. To take later
edits, fetch each way from the OpenStreetMap API, one request each, and pass the
merged answer with `--osm`:

```sh
for w in 577366022 154080995 740163677 154080988 541645572 438228292 181086815; do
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
their levels (W3, W4, S3, S4 on 4F), the East Galleria (1F, and 2F without its voids), the
Connecting Bridge and its walkway to the Entrance Hall, the Entrance Hall and
Entrance Plaza, the Event Plaza, the South Concourse, the South Halls 2F
passage and the deck to U11 (2F), the Yagura Bridge (2F) and its north
stairs, the West Atrium (1F), on 4F the Atrium gallery, the Rooftop
Exhibition Area, the corridor to S3/S4, the South Halls 4F passage and the
lobbies from it into S3 and S4, the 2F entrance lobbies of S1 and S2, 31 more
stairs, escalators and elevators from the plans (4 of them from the S1 and S2
entrance lobbies down into the halls; 4 Galleria elevators and the Atrium
elevator from the plan's elevator symbol, which has no "EV" label on page 1,
checked against the venue's wheelchair guide), two 1F lobbies from the
Galleria to its elevators by E3 and toward the underground parking, the Link Space between E7 and E8 and two anterooms for each of E1–E6 (1F),
37 doorways (21 between a hall and a walkway, 12 between an anteroom and the
Galleria, 4 between a South Halls lobby and its passage), 86 toilet points (1F, 2F and 4F, 21 of them accessible; the 2 in the garden are from OpenStreetMap), 30 other facilities (shops, food, an ATM, information, first aid, smoking, luggage and parcel delivery, stations), and a label for each hall. On 2F every walkway joins
the others: the Galleria, the Connecting Bridge, the Entrance Hall, the
Entrance Plaza and everything around it. On 4F the Atrium
gallery, the Rooftop and the corridor join W3 and W4, and the South Halls 4F
passage joins S3 and S4 through their lobbies. On 1F, 63 street-level paths
(about 3.5 km) lead from the stations, the parking and the TFT building to the
Yagura Bridge north stairs. `check.py` finds every hall and every path in one
network.

Not yet:

- the other stairs and elevators of the South Halls (only the hall entrances
  are drawn), and those of the Conference Tower above
  2F and along the walkway from the Connecting Bridge.
- the stair and elevator cores in the walls of W1-W4 and E7/E8. The plan
  labels none of them "UP", "DWON" or "EV" and draws them as fire-escape and
  service cores; the public ways between W1/W2 and W3/W4 are the Atrium
  escalator and elevator. The three flights marked "UP" north and southeast
  of the Atrium have no "DWON" on page 2, so the plan does not show the floor
  they reach.
- some on-site outdoor walkways on 1F. Drawn: the waterside walk by the West
  Halls, the Conference Tower's east forecourt, and the ground around the
  East halls, E7 and E8 and along the East parking lot to the C109 East
  entrance (`SITE_PATHS`). Not drawn: the parking lot's inner aisles (the
  waiting lines fill them on the day), and the garden north of the
  Conference Tower: no source says which way across it is open
  (cominavi/cominavi#104, research R2), so the site covers it as plain
  ground.
- the outdoor toilet by the Rinkai Line exit and the North Concourse
  restaurant avenue's toilets (the guide draws them; no plan room is near
  enough to place them).
- facilities on 3F and above (the base map has 1F, 2F and 4F); the South
  Halls information desk and business center; the station entrances (the
  Rinkai Line names them A, B and C, and OpenStreetMap does not); the
  restaurants on the guide that OpenStreetMap does not have, except Daikichi
  and C&C.
- edge corrections where an OpenStreetMap footprint is more than 2 m off the
  photo.

Measured on 2026-12-06 with `measure_outlines.py` (±6 m window), after the
plan transforms lost their shear: 35 of 61 building edges lie within 2 m of
the strongest edge in the photo; median 1.52 m, max 5.64 m. One more edge,
the East building's 262.6 m south-east side, peaks at the window's edge and is
not in these figures. The East building follows the plan's outer annex walls
(median 2.00 m over 8 edges); every one of its edges and every East hall wall
now runs within 0.7° of the photo's edge (the sheared transforms put the walls
along the halls' long axis 2.2–3.0° off). On its long sides the strongest edge
is often the hall roof behind the annex or a canopy in the loading yard, so a
large offset there needs a look at the photo before a correction.

### Movable partitions

Seven pairs of halls share an edge that a movable partition (可動間仕切り)
closes: E1|E2, E2|E3, E4|E5, E5|E6, W3|W4, S1|S2 and S3|S4 (`PARTITIONS`). The
venue's facility pages name the partitions of the East and South Halls; the
campus plan draws all seven as a thin line. `PILLARS` are the fixed pieces on
those lines, read from the plan's line work. The round columns on the South
Halls' lines are not drawn, as no hall's columns are.

`OPEN_PARTITIONS` in `build_registration.py` lists the ones a Comiket opens,
from the venue maps in its catalog notes. `CtlgNotes` draws a closed partition
as a line, for example C104's between S1 (cosplay) and S2 (changing rooms):

| | Open | Closed | Not known (drawn as a wall) |
|---|---|---|---|
| C104 | E1–E3, E4–E6, W3–W4, S3–S4 | S1–S2 | |
| C108 | E1–E3, S1–S2, W3–W4, S3–S4 | | E4–E6, a building site |
| C109 | E1–E3, S1–S2, W3–W4, S3–S4 | | E4–E6, a building site |

The International Map PDFs are schematic and draw lines between E1, E2 and E3
in C109. The hall maps decide there: they draw only the pillars and the bar,
and tables stand on the line.

## Table registration

### A new Comiket: one command

```sh
python3 Tools/MapData/basemap/register_event.py --event 109 --catalog webcatalog109.db
python3 Tools/MapData/basemap/register_event.py --event 110 --catalog webcatalog110.db --like 109
```

`register_event.py` stops at the first step that fails:

1. It builds `registration-c<N>.json` in a scratch folder from
   `OFFICIAL_CORNERS[N]` and `REGIONS[N]`. With `--like M` it takes event M's
   points, regions and `ACROSS_PARTITION` blocks, after it checks that the catalog draws every map and
   hall at the same size and place (`MAP_LAYOUTS`), and that every block and
   space a region names is in that region's hall. If not, read the points from
   the new maps. The sizes do not show a block that moved, so compare the
   table coordinates and the images with event M's too. `--like` does not take
   M's open partitions: read event N's from its catalog notes into
   `OPEN_PARTITIONS[N]`. Without them the map draws walls there, and step 3
   fails when a block stands across one.
2. The registered halls (the catalog's halls with tables) must be the halls
   that the event layer gives to circles. `check.py` checks this too, for
   every registration with an event layer of its Comiket.
3. `check.py --event N --catalog`: every table inside its hall's walls, and no
   two tables of a map overlapping, across halls too. If it says that no table
   needs an `acrossPartition` entry taken with `--like`, the block moved back
   into its own hall. Then give event N its own points: add N to
   `OFFICIAL_CORNERS`, `REGIONS`, `ACROSS_PARTITION` (without that block) and
   `CHECKED_ON`, with event M's values where the new maps agree, and run
   without `--like`.
4. `Scripts/test`, with the file in
   `ComiNavi/Resources/MapData/BigSight/`: the app's tests load every bundled
   registration.

Only a run that passes all four steps leaves the file in the app; a failed
run keeps the earlier file as it was, or none. The event layer must be the
event's own. Then look at every hall next to its official map before the
commit.

### C109

2026-12-11: all eight halls are registered (東１–３, 東７, 西１–２, 南１–２), and
all 5,549 tables pass the check. The E7, W12 and S12 maps are C108's pixel for
pixel on day 1, and every table on them has C108's place, so those halls keep
C108's points and regions.

The E123 map draws the building as in C108, with new tables. 東１–３ are fitted
to the building's columns, not to the corners of the image: the map draws the
campus plan's columns, the pillars at the ends of both partitions and the bar
in their middle (24 points, RMS 1.06 m, at most 2.2 m). The three halls share
one transform, so a table has one size (2.36 × 2.29 m) in all of them. What
that fit shows:

- The wall circles (ア) stand in the bays behind the columns, up to 6.5 m past
  the column line. So the base map's E1–E3 now run to the walls of those bays.
  E4–E6 are still drawn to their column line.
- ハ and ス are 東２ in the catalog, and stand on the E3 and the E1 side of the
  partitions' pillars. The partitions are open. `ACROSS_PARTITION` lists the
  two blocks; `check.py` lets them, and no other block, lie in the hall beside.
- The map draws the locker rooms in the middle of the north side too far west
  in 東２ and 東３. ア47–49 and ア64–66, just east of them, take a region that
  keeps their gap to the room (2.8 m and 5.0 m along the wall).

Not certain: the map puts its tables on a 40-unit grid (2.4 m), and its own
partition marks differ by up to 15 units, so ハ and ス can be about 1 m off
across the partition. C104 and C108 still use the corner fit, which draws the
ends of 東１ and 東３ up to about 6.5 m further in than this one.

### How the points are read

```sh
python3 Tools/MapData/basemap/build_registration.py --event 108 --catalog webcatalog108.db \
  --out ComiNavi/Resources/MapData/BigSight/registration-c108.json
python3 Tools/MapPreview/check.py --event 108 --catalog webcatalog108.db
```

Each hall's control points pair a corner of its walls on the official hall map
(the `LWMP` images, in the catalog's high-resolution units) with the same corner
on the campus plan, placed by the building transform above. The points are
listed in `OFFICIAL_CORNERS`; the fit is `Tools/MapPreview/mapdata.py`'s.

C104, 2026-12-06 (the demo catalog, `ComiNavi/Resources/DemoCatalogs/C104`):
all nine halls are registered, and all 6,093 tables lie inside their hall's
walls. The E4–E6 map is turned half. The partitions between E1, E2 and E3
(and E4, E5, E6) are not drawn; they lie in the aisle between the halls'
tables, as in C108. The E7 map is drawn as in C108, so its diagonal wall
takes the same region (ａ01–20); it moves those tables 10–12 m, and they stay
0.3–2.2 m from the wall.

West 1 and 2 are drawn wider beside the West Atrium than the plan (the
atrium's edge at map x 976 and 2624, where the halls' common fit puts it at
793 and 2807). Moving only the tables against the atrium would set them on
their neighbours, so every table between the outer wall and the atrium takes
a region that keeps the map's layout and scales it across to the plan's
width (up to 8 m). 西１ め54–57, just north of the atrium, are scaled down to
fit north of its side. No two tables overlap.

```sh
python3 Tools/MapData/basemap/build_registration.py --event 104 \
  --catalog ComiNavi/Resources/DemoCatalogs/C104/demo-c104-main.sqlite \
  --out ComiNavi/Resources/MapData/BigSight/registration-c104.json
python3 Tools/MapPreview/check.py --event 104 \
  --catalog ComiNavi/Resources/DemoCatalogs/C104/demo-c104-main.sqlite
```

C108, 2026-12-06: all eight halls are registered, all 5,759 tables lie
inside their hall's walls, and no two tables overlap. The official map is not
to scale along the E7 diagonal wall, so 東７ Ａ01–18 take a region
(`REGIONS`) that turns them 1.74° onto the plan's wall about its Link Space
end (see `_E7_DIAGONAL`); it moves them 10–12 m.
West 1 and 2 take the C104 regions: the atrium's edge is at map x 975 and
2625 and its north side at y 945. Every table between the outer wall and the
atrium is scaled across to the plan's width, and the tables north of the
atrium (西１ ぬ–つ and め40–61, 西２ ち–し and あ40–61) are scaled down to fit
north of its side. These regions move the tables up to 8 m.
