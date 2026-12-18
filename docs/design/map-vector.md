# Vector map data: base map, event layer, levels and zoom rules

Status: design for cominavi/cominavi#73, under tracking issue #70.
Last changed: 2026-12-06.

This is the one design that the data, tool, service and iOS sessions build
against. The JSON Schemas in `Tools/MapData/schema/` are the exact contract; this
page explains them. The fixtures in `Tools/MapData/fixtures/` are small valid
examples for tests.

## The three files

| File | What it holds | Where it lives | Who changes it |
|---|---|---|---|
| Base map | The permanent venue: buildings, halls, walkways, doorways, stairs, escalators, elevators, facilities, labels. | `ios`: `ComiNavi/Resources/MapData/BigSight/base.geojson` (bundled) | #78, by pull request and app release |
| Registration | For one Comiket: the control points and the fitted transform from each hall's official map units to real coordinates. Tables are placed through it. | `ios`: `ComiNavi/Resources/MapData/BigSight/registration-c<N>.json` (bundled) | #78, per Comiket |
| Event layer | For one Comiket: halls in use and their purpose, event areas, entrances by ticket, queue areas, official routes. Every feature has a source. | `server`: `src/lib/event-layer/data/comiket-<N>.json`, served at `GET /api/v2/event-layers/{comiketNo}`. Snapshot in `ios`: `ComiNavi/Resources/MapData/EventLayers/comiket-<N>.json` at release. | #81, by pull request and deploy |

Tables themselves are never stored in our files. The app and the preview tool
read them from the user's Circle.ms catalog (`ComiketLayoutWC`) and place them
through the registration.

`ComiketLayoutWC` lists the tables of every day of the event. The app leaves out
a block that has no `ComiketMappingWC` row for the selected day, as the official
map of that day does. The preview tool draws every block.

All geometry is GeoJSON (RFC 7946): WGS 84, `[longitude, latitude]`, at most 7
decimal places (about 1 cm). Polygons are closed, outer ring counter-clockwise.

## Common feature properties

Every feature in the base map and the event layer has these properties.

| Property | Type | Example | Meaning |
|---|---|---|---|
| `id` | string, `^[a-z0-9-]+(\.[a-z0-9-]+)+$`, unique in the file | `"hall.w3"` | Stable identifier. Other features and the app refer to it. |
| `class` | string, one of the classes below | `"hall"` | Selects the schema of the other properties and the style layer. |
| `levels` | array of integers from `1`, `2`, `4`, at least one | `[4]` | The levels on which the feature exists. Stairs, escalators and elevators list every level they join. |
| `name` | object of language to string; `ja` and `en` required when present | `{"ja": "西3ホール", "en": "West Hall 3"}` | Shown text. Other keys: `ko`, `zh-Hans`, `zh-Hant`; every name of the base map has all five (`Tools/MapData/basemap/name_translations.py`). The app falls back to `en`, then `ja`. |
| `source` | object, required | see below | Where the feature comes from. |
| `checkedOn` | string, `YYYY-MM-DD`, required | `"2026-12-08"` | The date a person last checked the feature against its source. The map data credits use it; the callout does not show it. |

`source` has a `kind` and either a `url`, or a `document` and a `page`:

| `kind` | Use |
|---|---|
| `official` | Comiket Preparatory Committee, Tokyo Big Sight, a transit operator. The only kind the event layer accepts. |
| `officialX` | The committee's official X account. Accepted in the event layer. |
| `aerial` | The GSI aerial orthophoto (`seamlessphoto` tiles). Base map positions. |
| `osm` | OpenStreetMap. Base map only. Needs `osm`, for example `"way/154080996"`, for attribution. |

A `url` is an absolute `https` URL with a host.

Example: `{"kind": "official", "url": "https://www.bigsight.jp/english/download/pdf/bigsight_map_color_e.pdf", "page": 1, "note": "West Hall 4F escalators"}`.

A `note` is for the people who check the data: it says how the feature was
mapped. The callout shows the source and its link, never the note
(cominavi/cominavi#106 W4.2).

## Levels

| Level | What is on it |
|---|---|
| `1` (1F, default) | East Halls 1–8, the East Galleria ground floor, West Halls 1 and 2, South Halls 1 and 2, the West Atrium ground floor, outdoor ground, the Rinkai Line station exits. |
| `2` (2F) | The Entrance Plaza, the Event Plaza, the Yagura Bridge and the U11 deck, the Connecting Bridge to the East, the East Galleria upper walkway, the Entrance Hall and the North and South Concourses, the South 2F connecting passage. |
| `4` (4F) | West Halls 3 and 4, South Halls 3 and 4, the Rooftop Exhibition Area, the S3/S4 corridor. |

There is no level 3 in our data: no hall in use is on it.

- The map shows one level at a time. The default is 1F.
- A hall on another level of the same building shows as a faint outline with
  its name, and no tables. West 3 and 4 sit above West 1 and 2; South 3 and 4 sit
  above South 1 and 2.
- Buildings (`class: building`) and the venue boundary have every level and
  always show.
- Outdoor ground is level 1. A raised deck is level 2.
- Where are West 3 and 4, and South 3 and 4, and how does a user get there?
  They are on 4F, directly above halls 1 and 2 of the same building. West 3 and
  4 surround the West Atrium void and adjoin the open-air Rooftop Exhibition
  Area (4F). The official maps draw a separate "4F" inset beside the campus for
  legibility; that inset is not the real position, and the base map draws the
  halls on their real footprint. The ways up, all from the official floor plans
  (`cominavi/docs` `venue/notes/bigsight-structure.md`):
  - West: the West Atrium escalator 1F → 4F; the escalator between the 2F South
    Concourse and 4F; the Atrium elevator, which stops on 1F and 4F
    (step-free); or the stairs from the Event Plaza (2F) up to the Rooftop
    Exhibition Area (4F) and into West 3 and 4.
  - South: from the Entrance Plaza or Event Plaza (2F), along the South 2F
    connecting passage, then the escalators, stairs or elevator up to 4F.
  - Between them: West 4F and South 4F join through the Rooftop Exhibition Area
    and the S3/S4 corridor.
  This list names the main ways only. The base map draws every stair,
  escalator and elevator that the official floor plans show, on every level it
  joins.
- The entrance level is 2F: the Entrance Plaza, the Yagura Bridge, the U11 deck
  and the Connecting Bridge to the East Galleria are all on 2F. The default view
  stays 1F because most halls in use are on 1F; the level switcher is always
  visible (#70 decision 7).
- The app's level switcher (#82) stacks 4F, 2F and 1F in the map chrome, one
  VoiceOver button per level. Selecting a circle, opening a search result or
  arriving at a destination (favourites, Shared Plans, a shared location)
  changes to the level of the table's hall: the registration names the base
  map hall, and the hall's `levels` give the level. A search result on another
  level shows that level. The scene draws and hit-tests only the tables of the
  shown level, with their selection, highlights, favourites and artwork; the
  user's position shows on every level. The level is kept between launches.
- Where Am I (#84) changes to the level of the space it places the user at,
  by GPS or by a typed space. A GPS fix inside a base map hall takes a table
  of that hall. A phone reports no floor at Big Sight, so where a hall on 4F
  lies above one on 1F the fix takes the hall on the shown level, else the
  lower one: the attendee says which floor they are on with the switcher. A
  fix outside every hall (a 2F bridge, a plaza) never changes the level. GPS
  updates change the level only when the fix enters a hall on another level,
  so a level the attendee chose stays while they stay in the hall.
  The switcher shows only for a Comiket that the app has a map for.
- Beside each stair, escalator and elevator the app writes where it leads on
  the shown level ("to 4F", "to 1F/2F"), from its `levels`
  (the text that the app adds to `venue-vertical`, under each pictogram, so
  a pictogram and its text are placed or dropped together).
- Rooms on floors that the map does not model (for example the Conference
  Tower's 6F and 7F changing rooms and cloak in C109) are event `area` features
  on level 2, at the building's footprint, with the real floor in their `name`.

## Base map classes

| `class` | Geometry | Extra properties | Notes |
|---|---|---|---|
| `site` | Polygon | — | The venue boundary. One feature. Everything from OpenStreetMap inside it is covered, so a structure that the venue draws has one outline: the site has no notch where OpenStreetMap draws the same deck or walkway a few metres off, or the garden north of the Conference Tower with its web of footpaths. |
| `building` | Polygon | `building`: `east`, `west`, `south`, `conference`, `other` | Footprint. All levels. |
| `hall` | Polygon | `hall`: `E1`…`E8`, `W1`…`W4`, `S1`…`S4`; `name` required | The hall's inner walls. Tables must lie inside it. |
| `partition` | LineString | `halls`: the two hall `id`s; `coveredOn`: levels on which another partition lies in the same place, where the faint outline leaves this one out | A movable partition: the edge that two halls share. Whether a Comiket opens it is in its registration (`openPartitions`). |
| `wall` | LineString | `hall`: a hall `id` | A hall's outline without its partitions. The map draws this and not the `hall` polygon, so an open partition has no wall under it. Together with its partitions it is exactly the hall's ring (`check.py`). |
| `pillar` | Polygon | — | A fixed piece on a partition line: the block at each end and the short wall in the middle. It stays when the partition is open. |
| `walkway` | Polygon or LineString | `kind`: `galleria`, `bridge`, `corridor`, `atrium`, `plaza`, `deck`, `path` | Polygons for indoor and covered spaces; `path` lines for outdoor footways to the stations and for the on-site outdoor walks around the halls (around the East halls, E7 and E8, and along the East parking lot to the C109 East entrance). A `path` is neutral: it says the ground is there, not that it is open on the day. It is a dashed line, thinner than a route, with at least 3:1 contrast on the site, walkway and building fills and on the street map's land, plaza and building fills in both themes (`make_styles.py --contrast`). |
| `doorway` | Point | `kind`: `door`, `shutter`, `opening`; `connects`: two `id`s; `wallBearing`: the direction of the wall it opens, in degrees clockwise from north, below 180 (`build_basemap.py` measures it on the nearest outline edge) | Between a hall and a walkway, or two walkways. Drawn from z18 as a gap in the wall with a jamb mark at each end, in the wall colour: an orange dot meant nothing to the owner and did nothing on a tap (cominavi/cominavi#104 item W1.8). No tap, no legend. |
| `vertical` | Point | `kind`: `stairs`, `escalator`, `elevator`; `levels`: two or more; optional `landings`: an object keyed by level (`"1"`, `"2"`, `"4"`, a subset of `levels`) whose values are `[lng, lat]` points where the way up meets that floor | Drawn on each listed level, with the other levels as "to 4F". No direction: no official source gives a fixed one. The point is the icon and label position; `landings` are for routing and the connectivity check, for a long flight whose ends are far from its point. |
| `facility` | Point | `kind` from the facilities list; `name` required; `detail` optional (same shape as `name`); `toilet` optional on a `toilet`: `men`, `women` or `both`, the rooms its plan shows | Tapping its icon, or its VoiceOver button, shows its group (accessible toilet first) with each name, kind, level and source (`VenueFacilityDetails`). A station's dot and name do the same. |
| `label` | Point | `labelFor`: an `id`; `name` required | The anchor of a hall or building name. |

## Facilities list

From decision 8 in #70. Nothing else is drawn.

| `kind` | Inside the venue | Around the venue |
|---|---|---|
| `toilet`, `accessibleToilet` | yes | yes |
| `convenienceStore` | yes | yes |
| `food` | yes | no |
| `atm` | yes | yes |
| `information` | yes | no |
| `firstAid` | yes | no |
| `smoking` | yes | no |
| `parcelDelivery`, `luggage` | yes | no |
| `station`, `stationExit` | — | yes (Kokusai-tenjijo, Tokyo Big Sight, Ariake: the three stations that the C109 International Map draws routes from) |

Entrances, changing rooms and cosplay areas change with each Comiket, so they are
in the event layer, not here. Underground parking, the cruise terminal and
pharmacies are not drawn.

## Registration: placing tables

The official map of a hall is not drawn to scale, so tables are placed with one
transform per hall, fitted to the hall's inner corners. The transform has no
shear: a turn and one scale along each map axis, so the map's axes stay at
right angles and every table row stays square to the walls. (A free affine fit
of four corners read off two drawings took up a shear of about 2°, and the
halls looked crooked.)

- Units: the catalog's high-resolution map units, `ComiketLayoutWC.xpos2` and
  `ypos2`, the same the app reads today. A table is `tableWidth` × `tableHeight`
  units (40 × 40 in C108) from its origin.
- A hall is a row of `ComiketAreaWC` with a non-empty `allFilename` (for example
  `東１`, `西２`). Tables belong to it by `ComiketLayoutWC.hallId`.
- Each hall has four or more control points: a corner in map units and the same
  corner on the aerial photo. The fit is least squares in local metres
  (`mapdata.fit_orthogonal`, `fitOrthogonal` in the tool); the stored
  result is the matrix in degrees, so both the app and the tool use it directly:
  `lng = a·x + b·y + c`, `lat = d·x + e·y + f`.
- The file stores each point's residual and the root mean square, in metres.
- Regions: the official map is not to scale along some walls (the E7 diagonal
  wall, the West Atrium side of W1 and W2), so no single transform keeps every
  table inside the walls there. A hall may list `regions`. Each region names
  block names (`ComiketBlockWC.name`) and, optionally, `spaces: [first, last]`,
  with its own control points (three or more, a least-squares fit with no
  shear), transform and RMS. A table uses the first region
  that lists its block and, with `spaces`, its space number. Every other table
  uses the hall's own transform, which stays required.

| Property | Type | Example |
|---|---|---|
| `schema`, `schemaVersion` | `"cominavi.registration"`, `1` | |
| `comiketNo` | integer | `109` |
| `catalogSha256` | string, the main database the points were taken from | `"8ba6…"` |
| `halls[].area` | string, `ComiketAreaWC.name` | `"西３"` |
| `halls[].areaId`, `halls[].mapId` | integers | `8`, `3` |
| `halls[].hall` | base map `id` of the hall | `"hall.w3"` |
| `halls[].controlPoints[]` | `{label, map: [x, y], lngLat: [lng, lat], residualMeters}` | |
| `halls[].transform` | `[a, b, c, d, e, f]` | |
| `halls[].rmsMeters` | number | `0.42` |
| `halls[].acrossPartition[]` (optional) | `{blocks: [name], hall, note}`: blocks that the catalog gives to this hall and that stand across an open partition, in the hall beside it. `check.py` lets their tables lie in either hall; the app does not read it, and finds such tables by where they stand (Where Am I) | `{"blocks": ["ハ"], "hall": "hall.e3", …}` |
| `halls[].regions[]` (optional) | `{note?, blocks: [name], spaces?: [first, last], controlPoints (3 or more), transform, rmsMeters}` | `{"blocks": ["め"], "spaces": [58, 73], …}` |
| `openPartitions[]` (optional) | `{partition, source, checkedOn}`: the base map partitions that this Comiket opens | `{"partition": "partition.e1-e2", …}` |

An open partition is drawn as a thin dashed line below the tables. A partition
that is not listed is closed or not known, and is drawn as a wall. `check.py` fails when a block in
`acrossPartition` crosses a partition that is not listed. It is event data in
the registration and not in the event layer, because C104 and C108 have no
event layer, and the two fields must agree.

## Event layer

The file is a GeoJSON FeatureCollection with these members at the top:

| Member | Type | Example | Meaning |
|---|---|---|---|
| `schema` | `"cominavi.event-layer"` | | |
| `schemaVersion` | integer | `1` | The app ignores a file with a higher version than it knows. |
| `comiketNo` | integer | `109` | |
| `publishedAt` | date-time | `"2026-12-20T09:00:00+09:00"` | When this version of the file was made. Used to pick the newer of cache and snapshot. |
| `informationAsOf` | date | `"2026-12-18"` | The date of the newest official information in the file. An event feature's callout and the map data credits show it with "Staff directions on the day take priority"; the map canvas does not. It is the only date in the callout (cominavi/cominavi#106 W2.2). |
| `days` | `[{day, date}]` | `[{"day": 1, "date": "2026-12-29"}]` | |
| `tickets` | `[{id, name, entryTime?, source, checkedOn}]` | `{"id": "am", "name": {"ja": "午前入場券", "en": "Morning entry"}, "entryTime": "10:30"}` | The ticket types that features refer to. |
| `pending` | `[{what, expectedBy?}]` | `{"what": "Station-to-queue routes", "expectedBy": "2026-12-20"}` | What is not yet published. Not drawn. |
| `features` | array | | The classes below. |

Feature classes (all with the common properties; `source.kind` must be
`official` or `officialX`):

| `class` | Geometry | Extra properties |
|---|---|---|
| `hallUse` | null | `hall`: base map `id`; `purpose`: `circles`, `corporate`, `cosplay`, `changingRoom`, `closed`, `other`; `days` |
| `area` | Polygon | `kind`: `cosplay`, `changingRoom`, `ticketExchange`, `corporate`, `closed`, `firstAid`, `other`; `days`. A `firstAid` area is a first-aid room that the organizer opens for the event, drawn on the room. A `closed` area is a part of the venue that the organizer or the venue closes for the event (for example, for construction); the app hides the base map's facilities inside it on its levels and days |
| `entrance` | Point | `tickets`: ticket `id`s; `days` |
| `queueArea` | Polygon | `tickets`; `days` |
| `route` | LineString | `kind`: `arrival`, `exit`, `transfer`; `tickets` optional; `days`; exactly one level; `continuesTo` and `via` optional (see below). The coordinate order is the direction of travel. |

Every event feature may also have `from` and `until`, local times `HH:MM` in
Japan time, when the official source gives a time window within the day. For
example, in C108 the wristband exchange was at the Rinkai Line station until
12:30 and at the Entrance Plaza from 12:30: two `area` features with the same
days, one with `until: "12:30"` and one with `from: "12:30"`. The app shows the
window in the feature's detail and draws a feature only inside its window on
the current day; outside an event day it draws all of them.

Every event feature may also have `shortName`, a short localized text that the
map draws without a tap: at one point inside an area (for example "QR exchange"
on the small ticket exchange by the station), and along a route. A route with
`conditional: true` is one that staff open only when they need it, such as the
C109 West waiting line detour ("detour depending on location of end of the
Waiting Line"). The map draws it dashed and dimmer, with its arrows, so it does
not read as the normal way.

A route that changes level is split into one segment per level. Each segment
has one level. A segment names the next one in `continuesTo` and the stairs,
escalator or elevator between them in `via` (a base map `vertical` id). On each
level the app draws that level's segments in full, with arrows, and puts one
"Stairs to 2F" (or "Stairs from 1F") marker where the route meets the `via`:
at the vertical's `landings` point for that level when the base map gives one,
else at its point. The marker names the kind (stairs, escalator or elevator),
so a bare "to 2F" does not leave the user to guess how. The segment ends and
the next one starts at those landings, so the route runs into the marker. The
vertical's own "to 2F" text is hidden where a marker of that day sits on it,
because it would say the same thing at the same place. A tap on the marker
shows the other level and opens the route segment there. The route runs
under its marker, so with the line in reach of the finger only a tap right
on the marker changes the floor; a tap on the end of the line opens the
route on this floor. It draws the segments
of the other levels faint and dashed, without arrows, so the routes do not
vanish when the user changes floor and no arrow points along a floor the path
does not run on.

A route runs along the walkways that the map draws: the footways of the street
map and the venue walkways. The official maps draw a route as a schematic
line; where a walkway runs within about 10 m of that line, the route follows
the walkway, and only where none does it keeps its own straight line. A route
that cuts its own line beside a drawn walkway looks wrong to anyone who knows
the place (owner review of cominavi/cominavi#105 W4.8).

Each route keeps to the left of its direction of travel by half its width
(`line-offset`, and the same offset on its arrows). Two routes that run in
opposite directions along one walk share its vertices and draw side by side;
one route alone stays on its walk.

A route is a clean line: no repeated vertex, no spike where it doubles back
within a few metres (also where a segment meets its stairs), and no zigzag.
Two routes that run the same way along the same walk share its vertices, so
they draw as one line. A queue area or an outdoor area stands on sidewalks,
plazas, parks or parking lots, not on a road or in a building, and its edges
follow the streets and walls around it. `Tools/MapPreview/check.py` fails on
the route rules and warns on the area rules, against an OpenStreetMap snapshot
of the roads and buildings around the venue.

An area that the official maps mark only with a star or an icon, with no
outline, is a small circle at the mark, on open ground: a circle claims no
extent and does not read as a lot or a road end. In C109 these are the cosplay
areas in front of East 8 and at the East 7 antenna site. Where the official
map names a real place, such as the East parking lot, the area takes that
place's outline from OpenStreetMap and says so in its source note.

`hallUse` features have no geometry. The app and the preview tool join them to
the base map hall with the same `id` as `hall`, for the selected day, and draw
the result from a source made at run time, `venue-hall-use`. A hall with no
`hallUse` for the selected day gets no purpose overlay.

The schema makes `source` and `checkedOn` required, and `source` must carry a
`url`, or a `document` and a `page`. A feature without a source cannot be written.

What the event layer does not hold: recommended ways through a hall, shortcuts,
inferred routes, and the one-way rules and closures that only appear on the day.

## Style

- One MapLibre style for the venue overlay, in two files with the same layer ids:
  `ComiNavi/Resources/MapStyles/VenueLight.json` and `VenueDark.json`. The app
  inserts their sources and layers above the street map. The preview
  tool (`Tools/MapPreview`, #76) loads the same files from the repository.
  `Tools/MapPreview/make_styles.py` writes both files from one layer list; edit
  the script, not the JSON. `Scripts/check` fails when the files differ from it.
- The street map under the venue is `StreetsLight.json` and `StreetsDark.json`,
  which the same script writes from `Tools/MapPreview/streets.py`. It shows an
  attendee where they are and where a queue stands: water, green, buildings,
  roads, rail, plazas and footpaths, in about a dozen layers. It replaced the
  bundled Americana style and its 314 street layers, which cost most of the
  map's time in every frame, also inside the venue, where the opaque site fill
  hides them (cominavi/cominavi#100).
- The street map draws no labels, icons or shields: the venue's own symbol
  layers name what the map shows, and each symbol on screen costs main-thread
  time in every frame. The style names no sprite, because a sprite that fails
  to load fails the whole map.
- Sources the style names: `venue-base` (base map), `venue-event` (event layer),
  `venue-tables`, `venue-space-numbers` and `venue-block-labels` (made at run
  time from the catalog and the registration), and `venue-hall-use` (base halls joined with the selected
  day's `hallUse` features).
- The current level is a filter on every venue layer:
  `["in", <level>, ["get", "levels"]]`. The app and the tool set it.
- Each layer's `metadata` holds what the runtime composes the filter from:
  `cominavi:filter` (the layer's own class filter), `cominavi:level` (`"on"`, or
  `"off"` for the faint outline and name of a hall on another level), and
  `cominavi:day` (`true` on `venue-event` layers). The filter is
  `["all", <cominavi:filter>, <level test>]`, and on event layers also
  `["in", <day>, ["get", "days"]]` for the selected event day, and the
  `from`/`until` window for the current local time (`"HH:MM"` strings compare in
  order). `venue_filter` in `make_styles.py` and `venueFilter` in the tool are
  the reference; the files hold the filter for level 1 with no day.
- Symbol layers draw a flat `label` property. The runtime copies the display
  language's `name` into it (falling back to `en`, then `ja`), because nested
  GeoJSON objects do not reach style expressions. A table may carry a `color`
  property, the genre colour.
- Labels are our own symbol layers: hall names from `label` points; hall codes
  ("E1") and block letters from `venue-block-labels`, which the app builds from
  the catalog and the registration (`VenueTableFeatures`). Text stays upright on
  screen (`text-rotation-alignment: viewport`).
- Hall codes and block letters are sized in metres: a `size` property holds the
  em, and `text-size` grows with the map's own scale up to zoom 19 and stops
  at zoom 20 (hall codes stop at 22 points). The stops of such a size must be
  on whole zooms: MapLibre drops the others, and `Scripts/check` rejects them. The app places each one in a circle that holds the
  text at any rotation and that no table or hall wall enters, so a label never
  overlaps a table at any zoom or rotation. A hall code goes in the hall's
  largest free spot, or just outside the hall when that spot is too small to
  read with the whole hall on screen.
- Block letters (cominavi/cominavi#107). A *run* is a block's tables within 1.6
  table sizes of each other; rows one table thick of one block along one wall
  of a hall, with gaps up to 25 m (doors, alcoves) and sideways steps up to
  10 m (pillars), are one run, so a wall row has a letter at each end and no
  pile of letters between. The rules:
  - A letter stands close beyond an end of its run, on the run's long axis and
    in line with its end tables, as on the official maps. It may slide
    sideways by up to its own clearance, off a wall. A wall row may instead have it on its open side at an end table.
    No letter stands beside the middle of a run or in the middle of an aisle.
  - Letters in one aisle stand on one line: letters whose runs point the same
    way and lie within a clearance of each other along that way move, by up
    to one clearance each, to the line that most of them can take while they
    stay free and nearest to their own block. Where islands end at different
    places and no common line keeps that rule (the top row of East 2 beside
    the wall row A), a letter keeps the end of its own island.
  - A letter is nearer to a table of its own block than to any other table.
  - Every run has a letter. Each end of a run of four or more places has one
    when there is room; one letter in an aisle between two runs of a block
    serves both.
  - One letter serves both runs of a block across an aisle or a gap in a
    wall row: two letters of one block in one hall that stand closer than two
    letters side by side (`aisleShare`) become one letter. It goes in the
    middle of the gap when the middle is free, nearest to that block, and on
    the aisle's line. Otherwise the one of the two that stands on the aisle's
    line stays, and the other goes.
  - All letters of a hall have one size: the largest em, from 3 m down to
    1.4 m, at which every run has its letter. 1.4 m is 11.5 points at zoom
    19, the smallest size that reads on an iPhone. A run with no room at its
    hall's size (West 1 and 2, where middle islands face each other across
    narrow aisles) does not shrink the hall: when its block has a letter at
    the hall's size elsewhere, it takes a smaller letter of its own, 1.0 to
    1.3 m, drawn from zoom 19.5 (`venue-block-label-small`, at least 11.6
    points there); when it does not, it takes a letter at the hall's size at
    its roomiest end, so that every block has a letter at zoom 19.
  - A run that stands across an open partition may have its letter on the
    partition line; the app finds such runs by where their tables stand, not
    from `acrossPartition`.
  `VenueTablePlacementTests` checks these rules on every hall of each catalog
  the Mac has (the C104 demo, the C108 and C109 catalog seeds); the preview
  tool's `blockLabelFeatures` draws the same runs and ends.
- Space numbers (`venue-space-number`, from zoom 19) are sized the same way.
  Each one has two digits, as on the official map, and the largest em that
  stays inside its table at any rotation. The app's overlays (circle images,
  favourites, plans, search matches) draw above the whole vector map, so they
  cover the numbers as they cover the ones printed on the official map.
- Other labels (facilities, stations, entrances, hall names) never cover a
  table, a dot, an icon or another label. MapLibre's collision index holds
  only symbols, and the tables are fills and the dots circles, so invisible
  blocker symbols (`venue-table-blocker`, `venue-station-blocker`,
  `venue-event-entrance-blocker`) hold a box on each of them. Facility icons
  and the stairs pictograms are symbols and hold their own boxes; a doorway
  is a gap in a wall line and holds none. They sit above those labels in the layer order, which MapLibre
  places first. A facility label tries below, above, left and right of its
  dot (`text-variable-anchor`), and drops out when no place is free. A
  station's or an entrance's name tries below, above, right and left of its
  dot, so two stations close together both keep their names
  (cominavi/cominavi#110).
- Facilities draw as icons (`venue-facility`): the app's marker glyphs
  (`ComiNavi/Assets.xcassets`) in their accent colours on a light
  plate, one image per kind (`facility-<kind>`, else `facility-other`). The
  styles carry the table of kinds, glyphs and colours as
  `cominavi:facilityIcons` (`make_styles.py`); the app (`FacilityIcons`) and
  the web preview draw the images from it. A toilet block's men's, women's and
  accessible toilets are one place: facilities of one group on the same levels
  within 15 m of another of them draw one icon, the accessible toilet's, and
  one label with every name from z18 (`groupLabel`; the others are
  `facilityGroup: "member"`). The icon layer is the top venue layer and always
  draws, so MapLibre places it first and the labels keep off the icons.
- A toilet shows its rooms as its icon and has no name on the map: the names
  ("トイレ（男性用・女性用）") took two lines at every toilet block
  (cominavi/cominavi#104 item W1.7). The icon is the men's figure (blue), the
  women's figure (red), or both figures for both rooms or a toilet whose plan
  does not say; a block with an accessible toilet adds the wheelchair on a
  wider plate. The app (`FacilityIcons.toiletIcon`) and the web preview give
  each toilet a `facilityIcon` from its `toilet` property and a leader the
  icon of its whole group; the icon layer reads it before the kind. The full
  names stay in the facility callout and in the VoiceOver label.
- Stairs, escalators and elevators draw as pictograms (`venue-vertical`), not
  as letters on a circle: "S" was not understood, and a letter sat off the
  circle's centre (cominavi/cominavi#104). Each is the app's marker glyph, a
  rounded square with the pictogram cut out, in the theme's blue on an 18-point
  plate of the halo colour, so a badge is centred by construction. Each style
  names its own images (`vertical-light-<kind>`, `vertical-dark-<kind>`) and
  carries their table as `cominavi:verticalIcons`; the app (`VerticalIcons`)
  and the web preview draw them. A badge holds its own collision box and is
  placed after the facility icons and before every label: a badge that would
  touch another badge or an icon drops out until the map is closer (an
  elevator first, then an escalator, then stairs), and a label gives way to
  a badge. A badge's "to 2F" is in the same symbol: it drops with its badge,
  and a badge whose text has no room shows without it.
- A name longer than eight characters drops its parenthetical on the map
  (`VenueBaseMap.mapLabel`): "救護室", not "救護室（会" over "議棟1階）". The
  place on the map says what the parenthetical says. A long name in CJK
  script breaks at the space nearest its middle: "スターバックス" over
  "コーヒー", not "スターバック" over "ス コーヒー". A hyphen between two
  letters does not break: "Kokusai-tenjijo Station" became "Kokusai-" over
  "tenjijo Station" (cominavi/cominavi#110), so `mapLabel` writes it as a
  non-breaking hyphen (U+2011, in the bundled glyphs). The callout and
  VoiceOver read the whole name.
- The open callout's features are outlined in the app's accent colour
  (cominavi/cominavi#106 W2.1), by four layers that the app adds to the style
  (`VectorVenueStyle.withSelectionLayers`): `venue-selection-event-line`
  along an area, a queue or a route (over the tables, under the routes, so
  a route keeps its colour inside the outline), `venue-selection-hall` along
  a hall with a purpose, and `venue-selection-entrance` and
  `venue-selection-facility`, rings under an entrance's dot, a first-aid
  room's icon (which covers a small room's outline) and a facility's icon. They are lines and circles, not symbols, and are hidden while no
  callout is open, so they cost nothing then. Their filter is the class
  filter for the level and day, and the selected ids; a selection change
  sets only these four filters. A tap on a row of the callout's time line
  outlines only that feature. When the card covers the tapped place, the
  camera moves it up between the top chrome and the card, at the same zoom
  (`UnifiedBigSightScene.revealSelection`); a place clear of the card, such
  as beside the corner card on an iPad, stays. The scene keeps the tapped
  place in map coordinates until the card covers it; a gesture or another
  camera move drops it.
- Kana and kanji draw with the device font (`localIdeographFontFamily` on the
  web, the default on iOS). Latin glyphs come from the base style's glyph
  server; the app bundles the ranges that venue labels need (`0-255`,
  `8192-8447`, `8448-8703`, `12288-12543`, `65280-65535` of Americana Regular
  and Bold, `MapGlyphs/`) and serves them offline (`BundledMapGlyphs`).
- MapLibre Native 7.1 places a device-font glyph's baseline 5/24 em lower
  than a PBF glyph's (6.27: half an em), so in "東4ホール" the digit stood
  above the kana. Every venue label whose text has a device-font glyph draws
  its PBF glyphs from `Americana-Bold-LocalCJK` or
  `Americana-Regular-LocalCJK`: the bundled Americana stacks moved down by
  that amount, measured on screen
  (`Tools/MapGlyphs/make_baseline_glyphs.py`; `Scripts/check` runs it with
  `--check`). A label in Latin script keeps the Americana stack. The choice is
  per feature: the app flags each text property with a kana or kanji
  (`label@localCJK`), and each layer's `text-font` tests the flags of the
  properties its `text-field` reads (`LocalCJKBaseline`).
- The labels keep their offsets. A collision box comes from the line height,
  not from the glyphs, so it stays where it was, around the device-font
  glyphs, and the moved digits join them inside it. Moving a label up by the
  shift moved its box up too and hid station and entrance names behind the
  blockers of their own dots.
- The glyph server has no `-LocalCJK` stack, and a glyph range that fails to
  load hides every label of its tile. `BundledMapGlyphs` asks for a range that
  the bundle lacks in the Americana stack instead.
- MapLibre Native 7.1 draws every CJK-related block of the Basic
  Multilingual Plane with the device font, CJK punctuation (〜、。) and the
  full-width forms included (`LocalCJKBaseline.localRanges`).
- A floor change sets the "to 2F" text and its `text-font` together
  (`VectorVenueStyle.verticalDestinationFont`).
- Only the app's composed style does this; the style files and the web preview
  keep the Americana stacks, because GL JS has no such offset.

## Zoom rules

The whole venue fits a phone screen at about zoom 15.5.

| From zoom | What appears |
|---|---|
| 14 | Venue boundary (covers OpenStreetMap), buildings, hall outlines, stations |
| 15 | Hall names (until 16, where tables replace them), entrances |
| 15.5 | Walkways, queue areas, routes with direction arrows, hall purposes |
| 16 | Tables, hall codes (a whole hall fills a phone at about zoom 16 to 17), route short names |
| 16.5 | Stairs, escalators, elevators, toilets, information, first aid, convenience stores, food, ATMs, smoking, parcel and luggage counters, event areas and their short names |
| 17 | Block letters |
| 19.5 | Block letters smaller than their hall's (`kind` `blockSmall`) |
| 18 | Doorways (a gap in the wall), facility names |
| 19 | Circle names and artwork (existing close-zoom drawing) |

## Taps and the hall chip

The hall chip at the top of the map shows where the camera is and jumps to a
hall. It never limits what a tap opens (cominavi/cominavi#107).

- From table zoom (12 times the campus fit, about zoom 19) a tap on a table
  opens its circles in any hall. The table's hall becomes the shown hall, and
  the camera stays where it is. A tap between tables opens nothing.
- Below table zoom, a tap on a hall other than the shown one fits that hall.
- When the camera comes to rest, the chip shows the hall whose nearest table
  is nearest to the middle of the view, within 30 m; farther, on a plaza or a
  road, it keeps its hall. At campus zoom it shows 会場全体 ("Campus"). While a
  circle sheet is open, the chip keeps the sheet's hall.
- A choice in the chip's menu moves the camera to that hall.
- A tap on a facility icon, a station, or a stair, escalator or elevator
  opens the place callout (`VectorVenueStyle.calloutLayerIDs`); each has a
  VoiceOver button too. A stair's callout says "1F · to 2F". A stair that a
  route on this floor goes through answers with the route's "Stairs to 2F"
  mark instead, which changes the floor. Before cominavi/cominavi#110, a
  station or a stair did nothing on a tap.
- "Show on Map" (地図に表示) in a circle's details or in Shared Plans shows the
  space's hall in the chip and closes an open event or facility callout.

## Decisions

| Decision | Reason |
|---|---|
| GeoJSON in WGS 84 for every file. | MapLibre on iOS and the web reads it directly, and the aerial photo, OpenStreetMap and transit data share the coordinates. No custom projection is left to align by hand. |
| One base map file with a `class` property, not one file per layer. | One source with filtered style layers is the simplest to load in the app and the tool; the file stays small (hundreds of features). |
| `levels` is an array on every feature. | Stairs, escalators and elevators exist on several levels; one filter expression works for every layer. |
| Levels are 1, 2 and 4, default 1. | These are the levels that the halls and walkways in use are on. 1F has most halls (#70 decision 7). |
| Tables are not stored; a fitted transform with no shear per hall places them. | The catalog is the user's own download and changes per Comiket. The official map is not to scale, so a per-hall fit to the inner corners keeps every table inside its hall. |
| Per-block regions with their own transform, inside a hall. | The official map is not to scale along slanted and atrium walls; per-block regions keep every table inside the walls without a tolerance or hall outlines moved off the floor plans. |
| The transform maps high-resolution units straight to degrees. | The app and the tool apply six numbers with no projection code; over one hall the error of a linear map in degrees is far below a centimetre. |
| `source` and `checkedOn` on every feature, also in the base map. | Accuracy first (#70 decision 3). It also lets #76 list what was checked and when. |
| The event layer accepts only `official` and `officialX` sources. | #70 decision 3 and #81's rules. |
| Halls in use reference base map halls, with no geometry of their own. | A hall's shape is permanent; only its use changes. |
| Route direction is the coordinate order. | No extra property can disagree with the drawn line. |
| The event layer has no routes between halls. | The owner (cominavi/cominavi#105 W5.6, recorded in #70): the way between halls on an event day is not certain, and the organizer publishes no such routes. The base map's neutral walkways are not routes and stay. |
| A route segment has one level; level changes go through `continuesTo` and `via`. | A filter on `levels` would otherwise draw a whole cross-level line, with its arrows, on a floor it does not run on. The other levels' segments draw faint, dashed and without arrows (cominavi/cominavi#105 W4.7): with no line at all, the routes seemed to vanish on 2F and 4F. |
| Optional `from` and `until` on event features. | The committee publishes places that change within a day, such as the C108 wristband exchange before and after 12:30. |
| Event layer `schemaVersion` with ignore-if-newer. | An old app never draws a file it cannot read; a new field that an old app must not ignore is added with a version bump. An optional field that an old app can ignore, such as `shortName` and `conditional`, is not: the old app draws the feature as before and keeps the server's updates. |
| Two style files with the same layer ids, not one with a theme switch. | MapLibre has no theme switch in a style; the app already swaps whole files for the light and dark streets. |
| Facilities are a closed list. | Decision 8 in #70: no legend and no toggles, so only what is useful is drawn. |
| A tapped feature's callout is one opaque card docked at the bottom: across the screen on an iPhone in portrait, with the level switcher and the location buttons lifted over it, and a 360 pt card at the bottom leading corner on iPad and in landscape. A 30 pt filled close button, a swipe down, a tap on the map or the VoiceOver escape gesture closes it. | The owner's feedback of 2026-12-18 (cominavi/cominavi#106 W2.3+W2.4, W2.5): the glass panel in the trailing column floated mid-screen, showed the map's colours through its text, and had a small close glyph. An opaque card adds no blur pass while the map moves. The viewport insets keep the controls' resting place, so opening the card does not refit the campus overview; the card is an obstacle for labels. |
