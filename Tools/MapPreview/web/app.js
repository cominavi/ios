// ComiNavi map preview: the venue style over the aerial photo and the
// official hall maps, with control-point registration and measuring.
// serve.py serves this page and the data; see README.md.

// Pinned: MapLibre GL JS 6 ships only as an ES module. Bump with the CSS in index.html.
import * as maplibregl from "https://unpkg.com/maplibre-gl@6.21.0/dist/maplibre-gl.mjs";

const GSI_TILES = "https://cyberjapandata.gsi.go.jp/xyz/seamlessphoto/{z}/{x}/{y}.jpg";
const GSI_ATTRIBUTION =
  '<a href="https://maps.gsi.go.jp/development/ichiran.html" target="_blank" rel="noopener">地理院タイル（全国最新写真（シームレス））</a>';
const EARTH_RADIUS_METERS = 6378137;
const LEVELS = [1, 2, 4];
const CORNER_LABELS = ["NW inner corner", "NE inner corner", "SE inner corner", "SW inner corner"];
// A residual above this is drawn in red: #70 asks for 2 m against the photo.
const RESIDUAL_LIMIT_METERS = 1;
const VENUE_CENTER = [139.7955, 35.6305];

const state = {
  config: null,
  baseMap: null,
  eventLayer: null,
  registration: null, // the working copy; saved with "Save registration"
  tables: [],
  venueStyles: {},
  streets: {},
  theme: "light",
  level: 1,
  day: null,
  time: null,
  language: "en",
  opacity: { aerial: 0, raster: 0, fill: 1 },
  measuring: false,
  measure: null,
  areaId: null,
  activePoint: null,
  pickTarget: null, // "map" | "photo"
  rasterImages: new Map(), // "day/mapId" -> HTMLImageElement
  rasterCrops: new Map(), // "day/areaId" -> blob URL
  markers: [],
  dirty: false,
};

let map;

// Geometry ------------------------------------------------------------------

function localFrame(lng0, lat0) {
  const perLat = (Math.PI / 180) * EARTH_RADIUS_METERS;
  const perLng = perLat * Math.cos((lat0 * Math.PI) / 180);
  return {
    toMeters: ([lng, lat]) => [(lng - lng0) * perLng, (lat - lat0) * perLat],
    toDegrees: ([east, north]) => [lng0 + east / perLng, lat0 + north / perLat],
    perLng,
    perLat,
  };
}

// The same least-squares fit as mapdata.fit_orthogonal: a rotation and one scale
// along each map axis (no shear), in local metres, stored in degrees.
function fitOrthogonal(mapPoints, lngLats) {
  const n = mapPoints.length;
  if (n < 3) throw new Error("A fit needs at least three points.");
  const lng0 = lngLats.reduce((s, p) => s + p[0], 0) / n;
  const lat0 = lngLats.reduce((s, p) => s + p[1], 0) / n;
  const frame = localFrame(lng0, lat0);
  const metres = lngLats.map(frame.toMeters);
  const x0 = mapPoints.reduce((s, p) => s + p[0], 0) / n;
  const y0 = mapPoints.reduce((s, p) => s + p[1], 0) / n;
  const e0 = metres.reduce((s, m) => s + m[0], 0) / n;
  const n0 = metres.reduce((s, m) => s + m[1], 0) / n;
  const xs = mapPoints.map(([x, y]) => [x - x0, y - y0]);
  const ms = metres.map(([e, m]) => [e - e0, m - n0]);
  let sxx = 0, syy = 0, sxy = 0, A = 0, B = 0, C = 0, D = 0;
  xs.forEach(([x, y], i) => {
    sxx += x * x; syy += y * y; sxy += x * y;
    A += x * ms[i][0]; B += x * ms[i][1]; C += y * ms[i][0]; D += y * ms[i][1];
  });
  if (sxx < 1e-12 || syy < 1e-12 || sxx * syy - sxy * sxy < 1e-9 * sxx * syy) throw new Error("The control points are collinear.");
  const P = (A * A - B * B) / (2 * sxx) + (D * D - C * C) / (2 * syy);
  const Q = (A * B) / sxx - (C * D) / syy;
  const theta = Math.atan2(Q, P) / 2;
  const cos = Math.cos(theta), sin = Math.sin(theta);
  const sx = (cos * A + sin * B) / sxx;
  const sy = (cos * D - sin * C) / syy;
  const am = cos * sx, bm = -sin * sy, dm = sin * sx, em = cos * sy;
  const residuals = xs.map(([x, y], i) => Math.hypot(am * x + bm * y - ms[i][0], dm * x + em * y - ms[i][1]));
  const rms = Math.sqrt(residuals.reduce((s, r) => s + r * r, 0) / n);
  const transform = [
    am / frame.perLng,
    bm / frame.perLng,
    lng0 + (e0 - am * x0 - bm * y0) / frame.perLng,
    dm / frame.perLat,
    em / frame.perLat,
    lat0 + (n0 - dm * x0 - em * y0) / frame.perLat,
  ];
  return { transform, residuals, rms };
}

function applyTransform(t, x, y) {
  return [t[0] * x + t[1] * y + t[2], t[3] * x + t[4] * y + t[5]];
}

// Nearest point on any edge, in metres, around the clicked point.
function nearestEdge(point, features) {
  const frame = localFrame(point[0], point[1]);
  let best = null;
  for (const feature of features) {
    const g = feature.geometry;
    if (!g) continue;
    const lines = g.type === "Polygon" ? g.coordinates : g.type === "LineString" ? [g.coordinates] : [];
    for (const line of lines) {
      const local = line.map(frame.toMeters);
      for (let i = 0; i + 1 < local.length; i++) {
        const [x1, y1] = local[i];
        const [x2, y2] = local[i + 1];
        const dx = x2 - x1;
        const dy = y2 - y1;
        const len2 = dx * dx + dy * dy;
        const t = len2 === 0 ? 0 : Math.max(0, Math.min(1, -(x1 * dx + y1 * dy) / len2));
        const px = x1 + t * dx;
        const py = y1 + t * dy;
        const d = Math.hypot(px, py);
        if (!best || d < best.distance) {
          best = { distance: d, at: frame.toDegrees([px, py]), feature };
        }
      }
    }
  }
  return best;
}

// Inside the outer ring and outside every hole (an atrium void, say).
function pointInPolygon(p, [outer, ...holes]) {
  return pointInRing(p, outer) && !holes.some((hole) => pointInRing(p, hole));
}

function pointInRing([x, y], ring) {
  let inside = false;
  for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    const [xi, yi] = ring[i];
    const [xj, yj] = ring[j];
    if ((yi > y) !== (yj > y) && x < ((xj - xi) * (y - yi)) / (yj - yi) + xi) inside = !inside;
  }
  return inside;
}

// Data -----------------------------------------------------------------------

async function getJSON(url) {
  const response = await fetch(url);
  if (!response.ok) throw new Error(`${url}: ${response.status}`);
  return response.json();
}

function displayName(name) {
  if (!name || typeof name !== "object") return undefined;
  return name[state.language] ?? name.en ?? name.ja;
}

// A long name drops its parenthetical on the map, and a long CJK name breaks
// at the space nearest its middle, as in the app (VenueBaseMap.mapLabel):
// "救護室", not "救護室（会" over "議棟1階）".
const MAP_LABEL_BREAK = 8;
const CJK = /[\u3040-\u30FF\u3400-\u9FFF\uAC00-\uD7AF\uFF00-\uFFEF]/u;
function mapLabel(text) {
  if ([...text].length <= MAP_LABEL_BREAK) return text;
  for (const opener of ["\uFF08", " ("]) {
    const at = text.indexOf(opener);
    if (at > 0) {
      text = text.slice(0, at);
      break;
    }
  }
  const chars = [...text];
  if (chars.length <= MAP_LABEL_BREAK || !CJK.test(text)) return text;
  const middle = Math.floor(chars.length / 2);
  let best = -1;
  chars.forEach((c, i) => {
    if ((c === " " || c === "\u3000") && (best < 0 || Math.abs(i - middle) < Math.abs(best - middle))) best = i;
  });
  if (best < 0) return text;
  chars[best] = "\n";
  return chars.join("");
}

// Flatten what the style reads: nested objects do not reach expressions.
function flatten(feature, extra = {}) {
  const p = feature.properties;
  const properties = { ...p, ...extra };
  delete properties.name;
  delete properties.detail;
  delete properties.source;
  delete properties.shortName;
  const label = displayName(p.name);
  if (label) properties.label = mapLabel(label);
  const shortLabel = displayName(p.shortName);
  if (shortLabel) properties.shortLabel = shortLabel;
  return { type: "Feature", id: undefined, geometry: feature.geometry, properties };
}

function baseFeatures() {
  return withFacilityGroups(state.baseMap.features.map((f) => flatten(f)));
}

// One icon and one label per facility group, as the app does
// (`FacilityIcons.withGroups`): facilities of one group on the same levels
// within `groupMeters` of another of them. The leader (lowest priority, then
// id) gets `groupLabel`; the others `facilityGroup: "member"`.
function withFacilityGroups(features) {
  const table = state.venueStyles.light.metadata["cominavi:facilityIcons"];
  const group = (kind) => table.groups[kind] ?? kind;
  const priority = (kind) => table.priority[kind] ?? table.priorityOther;
  const points = features.flatMap((f, index) => {
    const p = f.properties;
    if (p.class !== "facility" || p.kind === "station" || p.kind === "stationExit" || f.geometry?.type !== "Point") return [];
    const [lon, lat] = f.geometry.coordinates;
    // Metres on a local plane at the venue's latitude.
    const metres = 111320;
    return [{ index, p, x: lon * metres * Math.cos((35.63 * Math.PI) / 180), y: lat * metres, levels: JSON.stringify(p.levels ?? []) }];
  });
  const parent = points.map((_, i) => i);
  const root = (i) => (parent[i] === i ? i : root(parent[i]));
  for (let i = 0; i < points.length; i++) {
    for (let j = 0; j < i; j++) {
      const [a, b] = [points[i], points[j]];
      if (group(a.p.kind) === group(b.p.kind) && a.levels === b.levels && Math.hypot(a.x - b.x, a.y - b.y) <= table.groupMeters) {
        parent[root(i)] = root(j);
      }
    }
  }
  const groups = new Map();
  points.forEach((point, i) => groups.set(root(i), [...(groups.get(root(i)) ?? []), point]));
  for (const members of groups.values()) {
    members.sort((a, b) => priority(a.p.kind) - priority(b.p.kind) || (a.p.id < b.p.id ? -1 : a.p.id > b.p.id ? 1 : 0));
    members.forEach((m, position) => {
      const icon = toiletIcon(position === 0 ? members.map((n) => n.p) : [m.p]);
      if (icon) m.p.facilityIcon = icon;
    });
    if (members.length < 2) continue;
    const labels = [...new Set(members.map((m) => m.p.label).filter(Boolean))];
    members.forEach((m, position) => {
      if (position === 0) {
        if (labels.length) m.p.groupLabel = labels.join("\n");
      } else {
        m.p.facilityGroup = "member";
        m.p.groupLeader = members[0].p.id;
      }
    });
  }
  return features;
}

// The icon of toilets that draw as one, as `FacilityIcons.toiletIcon`.
function toiletIcon(toilets) {
  let men = false, women = false, unknown = false, accessible = false;
  for (const p of toilets) {
    if (p.kind === "toilet") {
      if (p.toilet === "men") men = true;
      else if (p.toilet === "women") women = true;
      else if (p.toilet === "both") men = women = true;
      else unknown = true;
    } else if (p.kind === "accessibleToilet") accessible = true;
  }
  if (!men && !women && !unknown) return accessible ? "accessibleToilet" : null;
  const rooms = unknown || (men && women) ? "" : men ? "-men" : "-women";
  return `toilet${rooms}${accessible ? "-accessible" : ""}`;
}

// With one `areaLabel` point per area with a short name, as the app adds
// (`EventLayerFeatures.eventCollection`); here at the mean of its vertices.
function eventFeatures() {
  const features = state.eventLayer.features.filter((f) => f.geometry).map((f) => flatten(f));
  for (const f of [...features]) {
    if (f.properties.class !== "area" || !f.properties.shortLabel) continue;
    const ring = f.geometry.coordinates[0].slice(0, -1);
    const point = [0, 1].map((i) => ring.reduce((sum, c) => sum + c[i], 0) / ring.length);
    features.push({ type: "Feature", geometry: { type: "Point", coordinates: point }, properties: { ...f.properties, class: "areaLabel" } });
  }
  return features;
}

function hallUseFeatures() {
  const halls = new Map(state.baseMap.features.filter((f) => f.properties.class === "hall").map((f) => [f.properties.id, f]));
  const out = [];
  const seen = new Set();
  for (const use of state.eventLayer.features) {
    const p = use.properties;
    if (p.class !== "hallUse") continue;
    if (state.day != null && !(p.days || []).includes(state.day)) continue;
    if (state.time && ((p.from && p.from > state.time) || (p.until && p.until <= state.time))) continue;
    if (seen.has(p.hall) || !halls.has(p.hall)) continue;
    seen.add(p.hall);
    out.push(flatten(halls.get(p.hall), { purpose: p.purpose }));
  }
  return out;
}

function registeredHalls() {
  return (state.registration?.halls || []).filter((h) => Array.isArray(h.transform) && h.transform.length === 6);
}

// A table uses the first region that lists its block (and its space, with
// `spaces`); otherwise the hall's own transform. See docs/design/map-vector.md.
function tableTransform(hall, block, space) {
  for (const region of hall.regions || []) {
    if (!(region.blocks || []).includes(block)) continue;
    if (region.spaces && (space < region.spaces[0] || space > region.spaces[1])) continue;
    return region.transform;
  }
  return hall.transform;
}

function baseHall(id) {
  return state.baseMap.features.find((f) => f.properties.id === id && f.properties.class === "hall");
}

function tableFeatures() {
  const [w, h] = state.config.catalog?.tableSize || [40, 40];
  const out = [];
  for (const hall of registeredHalls()) {
    const levels = baseHall(hall.hall)?.properties.levels || [1];
    for (const t of state.tables) {
      if (t.hallId !== hall.areaId) continue;
      const transform = tableTransform(hall, t.block, t.space);
      const ring = [[t.x, t.y], [t.x, t.y + h], [t.x + w, t.y + h], [t.x + w, t.y], [t.x, t.y]]
        .map(([x, y]) => applyTransform(transform, x, y));
      out.push({
        type: "Feature",
        geometry: { type: "Polygon", coordinates: [ring] },
        properties: { kind: "table", levels, block: t.block, space: t.space, hallId: t.hallId, label: `${t.block}${String(t.space).padStart(2, "0")}` },
      });
    }
  }
  return out;
}

// Each table's space number, in the middle of the table. `size` is the em in
// metres: 0.95 fits the narrowest tables (West 1 and 2); the app computes it
// per table.
function spaceNumberFeatures() {
  const [w, h] = state.config.catalog?.tableSize || [40, 40];
  return registeredHalls().flatMap((hall) => {
    const levels = baseHall(hall.hall)?.properties.levels || [1];
    return state.tables.filter((t) => t.hallId === hall.areaId).map((t) => ({
      type: "Feature",
      geometry: { type: "Point", coordinates: applyTransform(tableTransform(hall, t.block, t.space), t.x + w / 2, t.y + h / 2) },
      properties: { levels, size: 0.95, label: String(t.space).padStart(2, "0") },
    }));
  });
}

// Block letters, as `VenueTableFeatures.blockLabels` in the app places them
// (docs/design/map-vector.md, "Style"). A run is a block's tables within 1.6
// table sizes of each other; one-table-thick rows of one block along one wall
// of a hall, with gaps up to WALL_LINE_GAP metres and sideways steps up to
// WALL_LINE_STEP metres, are one run. Each run has a letter close beyond each
// end of its long axis, in line with its end tables. The app also slides a letter off a
// wall, puts a wall row's letter beside an end table when the end has no
// room, keeps every letter nearer to its own block than to any other, lets
// one letter serve both runs of a block across an aisle, drops an end with
// no room, and gives all letters of a hall one size. The preview draws the
// ends at one size.
const BLOCK_EM = 2.4;
const BLOCK_GAP = 0.25;
const WALL_LINE_GAP = 25;
const WALL_LINE_STEP = 10;

function blockLabelFeatures() {
  const [w, h] = state.config.catalog?.tableSize || [40, 40];
  const reach = 1.6 * Math.max(w, h);
  const clearance = Math.hypot(0.92 * BLOCK_EM, 0.92 * BLOCK_EM) / 2 + 0.06 * BLOCK_EM;
  const out = [];
  for (const hall of registeredHalls()) {
    const levels = baseHall(hall.hall)?.properties.levels || [1];
    const tables = state.tables.filter((t) => t.hallId === hall.areaId);
    if (!tables.length) continue;
    const frame = localFrame(...applyTransform(hall.transform, tables[0].x, tables[0].y));
    const corners = (t) => {
      const transform = tableTransform(hall, t.block, t.space);
      return [[t.x, t.y], [t.x + w, t.y], [t.x + w, t.y + h], [t.x, t.y + h]].map(([x, y]) => frame.toMeters(applyTransform(transform, x, y)));
    };
    // The long catalog axis in metres, by the middle table's transform, and
    // whether the run is one table thick.
    const axis = (run) => {
      const xs = run.map((t) => t.x);
      const ys = run.map((t) => t.y);
      const spanX = Math.max(...xs) - Math.min(...xs) + w;
      const spanY = Math.max(...ys) - Math.min(...ys) + h;
      const horizontal = spanX >= spanY;
      const middle = run[Math.floor(run.length / 2)];
      const transform = tableTransform(hall, middle.block, middle.space);
      const o = frame.toMeters(applyTransform(transform, 0, 0));
      const a = frame.toMeters(applyTransform(transform, horizontal ? 1 : 0, horizontal ? 0 : 1));
      const length = Math.hypot(a[0] - o[0], a[1] - o[1]) || 1e-9;
      return { u: [(a[0] - o[0]) / length, (a[1] - o[1]) / length], thin: horizontal ? spanY <= 1.25 * h : spanX <= 1.25 * w };
    };
    const extent = (run, u) => {
      let [u0, u1, v0, v1] = [Infinity, -Infinity, Infinity, -Infinity];
      for (const [x, y] of run.flatMap(corners)) {
        const along = x * u[0] + y * u[1];
        const across = -x * u[1] + y * u[0];
        [u0, u1, v0, v1] = [Math.min(u0, along), Math.max(u1, along), Math.min(v0, across), Math.max(v1, across)];
      }
      return [u0, u1, v0, v1];
    };

    // Connected runs of each block.
    const byBlock = new Map();
    for (const t of tables) {
      if (!byBlock.has(t.blockId)) byBlock.set(t.blockId, []);
      byBlock.get(t.blockId).push(t);
    }
    const islands = [];
    const rows = [];
    for (const block of byBlock.values()) {
      const parent = block.map((_, i) => i);
      const find = (i) => (parent[i] === i ? i : (parent[i] = find(parent[i])));
      for (let i = 0; i < block.length; i++) {
        for (let j = i + 1; j < block.length; j++) {
          if (Math.abs(block[i].x - block[j].x) <= reach && Math.abs(block[i].y - block[j].y) <= reach) parent[find(i)] = find(j);
        }
      }
      const groups = new Map();
      block.forEach((t, i) => groups.set(find(i), [...(groups.get(find(i)) ?? []), t]));
      for (const run of groups.values()) {
        const { u, thin } = axis(run);
        if (thin || run.length === 1) rows.push({ run, u });
        else islands.push(run);
      }
    }
    // Wall rows of one block on one line become one run.
    const parent = rows.map((_, i) => i);
    const find = (i) => (parent[i] === i ? i : (parent[i] = find(parent[i])));
    for (let i = 0; i < rows.length; i++) {
      for (let j = i + 1; j < rows.length; j++) {
        const [one, other] = [rows[i], rows[j]];
        if (one.run[0].blockId !== other.run[0].blockId) continue;
        const u = one.run.length > 1 || other.run.length === 1 ? one.u : other.u;
        if (one.run.length > 1 && other.run.length > 1 && Math.abs(one.u[0] * other.u[1] - one.u[1] * other.u[0]) > 0.09) continue;
        const a = extent(one.run, u);
        const b = extent(other.run, u);
        if (Math.abs((a[2] + a[3]) / 2 - (b[2] + b[3]) / 2) > WALL_LINE_STEP) continue;
        if (Math.max(b[0] - a[1], a[0] - b[1]) <= WALL_LINE_GAP) parent[find(i)] = find(j);
      }
    }
    const lines = new Map();
    rows.forEach((row, i) => lines.set(find(i), [...(lines.get(find(i)) ?? []), ...row.run]));

    const letters = [];
    for (const run of [...islands, ...lines.values()]) {
      const { u } = axis(run);
      const [u0, u1] = extent(run, u);
      const pieces = run.map((t) => extent([t], u));
      const middle = (end) => {
        const near = pieces.filter((p) => (end === 0 ? p[0] <= u0 + 0.5 : p[1] >= u1 - 0.5));
        return (Math.min(...near.map((p) => p[2])) + Math.max(...near.map((p) => p[3]))) / 2;
      };
      const distance = clearance + BLOCK_GAP;
      for (const [along, vm] of [[u0 - distance, middle(0)], [u1 + distance, middle(1)]]) {
        letters.push({ metres: [u[0] * along - u[1] * vm, u[1] * along + u[0] * vm], run });
      }
    }
    // One letter serves both runs of a block across an aisle or a gap in a
    // wall row: two letters of one block closer than two letters side by
    // side become one in the middle (the app also checks that the middle is
    // free, and keeps one of the two when it is not).
    const share = 4 * clearance + 2 * BLOCK_GAP;
    for (let i = 0; i < letters.length; i++) {
      for (let j = i + 1; j < letters.length; j++) {
        const [one, other] = [letters[i], letters[j]];
        if (one.run[0].blockId !== other.run[0].blockId) continue;
        if (Math.hypot(one.metres[0] - other.metres[0], one.metres[1] - other.metres[1]) >= share) continue;
        one.metres = [(one.metres[0] + other.metres[0]) / 2, (one.metres[1] + other.metres[1]) / 2];
        letters.splice(j, 1);
        j = i;
      }
    }
    for (const { metres, run } of letters) {
      out.push({
        type: "Feature",
        geometry: { type: "Point", coordinates: frame.toDegrees(metres) },
        properties: { levels, kind: "block", size: BLOCK_EM, label: run[0].block, blockId: run[0].blockId },
      });
    }
  }
  return out;
}

// Hall labels for the zooms where the base map's hall names give way to the
// tables: a hall code at each registered hall's label point and, for a hall
// without tables, its name. The app moves the code to a spot free of tables
// (VenueTableFeatures); the preview keeps the label point.
function hallLabelFeatures() {
  // Halls that draw tables: registered, with rows in the loaded catalog.
  const areas = new Set(state.tables.map((t) => t.hallId));
  const registered = new Set(registeredHalls().filter((h) => areas.has(h.areaId)).map((h) => h.hall));
  const out = [];
  for (const f of state.baseMap.features) {
    if (f.properties.class !== "label" || !f.properties.labelFor) continue;
    const hall = baseHall(f.properties.labelFor);
    if (!hall) continue;
    const levels = hall.properties.levels || [1];
    if (registered.has(hall.properties.id)) {
      out.push({ type: "Feature", geometry: f.geometry, properties: { levels, kind: "hallCode", size: 6, label: hall.properties.hall } });
    } else {
      out.push({ type: "Feature", geometry: f.geometry, properties: { levels, kind: "hallName", label: displayName(hall.properties.name) } });
    }
  }
  return out;
}

function collection(features) {
  return { type: "FeatureCollection", features };
}

// The movable partitions that the Comiket opens.
function openPartitions() {
  return (state.registration?.openPartitions || []).map((p) => p.partition);
}

// Style ----------------------------------------------------------------------

// The same composition as make_styles.venue_filter; the app ports it in #79.
function venueFilter(metadata, level, day, time, openPartitions = []) {
  const onLevel = ["in", level, ["get", "levels"]];
  const parts = ["all", metadata["cominavi:filter"], metadata["cominavi:level"] === "off" ? ["!", onLevel] : onLevel];
  if (metadata["cominavi:day"]) {
    if (day != null) parts.push(["in", day, ["get", "days"]]);
    if (time) {
      parts.push(["any", ["!", ["has", "from"]], ["<=", ["get", "from"], time]]);
      parts.push(["any", ["!", ["has", "until"]], [">", ["get", "until"], time]]);
    }
  }
  if (metadata["cominavi:partition"]) {
    const isOpen = ["in", ["get", "id"], ["literal", [...openPartitions].sort()]];
    parts.push(metadata["cominavi:partition"] === "open" ? isOpen : ["!", isOpen]);
    if (metadata["cominavi:level"] === "off") parts.push(["!", ["in", level, ["get", "coveredOn"]]]);
  }
  return parts;
}

function venueData() {
  return {
    "venue-base": collection(baseFeatures()),
    "venue-event": collection(eventFeatures()),
    "venue-tables": collection(tableFeatures()),
    "venue-space-numbers": collection(spaceNumberFeatures()),
    "venue-block-labels": collection([...hallLabelFeatures(), ...blockLabelFeatures()]),
    "venue-hall-use": collection(hallUseFeatures()),
  };
}

function composeStyle() {
  const streets = structuredClone(state.streets[state.theme]);
  const venue = structuredClone(state.venueStyles[state.theme]);
  const data = venueData();
  const style = streets;
  style.sources["gsi-aerial"] = {
    type: "raster",
    tiles: [GSI_TILES],
    tileSize: 256,
    minzoom: 2,
    maxzoom: 18,
    attribution: GSI_ATTRIBUTION,
  };
  style.layers.push({
    id: "underlay-aerial",
    type: "raster",
    source: "gsi-aerial",
    paint: { "raster-opacity": state.opacity.aerial, "raster-fade-duration": 0 },
    layout: { visibility: state.opacity.aerial > 0 ? "visible" : "none" },
  });
  for (const raster of rasterSources()) {
    style.sources[raster.id] = { type: "image", url: raster.url, coordinates: raster.coordinates };
    rasterUrls.set(raster.id, raster.url);
    style.layers.push({
      id: raster.id,
      type: "raster",
      source: raster.id,
      paint: { "raster-opacity": state.opacity.raster, "raster-fade-duration": 0 },
      layout: { visibility: state.opacity.raster > 0 ? "visible" : "none" },
    });
  }
  for (const [name, source] of Object.entries(venue.sources)) {
    style.sources[name] = { ...source, data: data[name] };
  }
  for (const layer of venue.layers) {
    layer.filter = venueFilter(layer.metadata, state.level, state.day, state.time, openPartitions());
    if (layer.type === "fill") {
      layer.paint = { ...layer.paint, "fill-opacity": (layer.paint["fill-opacity"] ?? 1) * state.opacity.fill };
    }
    style.layers.push(layer);
  }
  style.sources["tool-measure"] = { type: "geojson", data: measureData() };
  style.layers.push(
    { id: "tool-measure-line", type: "line", source: "tool-measure", paint: { "line-color": "#ff2d7a", "line-width": 2.5 } },
    { id: "tool-measure-point", type: "circle", source: "tool-measure", filter: ["==", ["geometry-type"], "Point"], paint: { "circle-color": "#ff2d7a", "circle-radius": 4, "circle-stroke-color": "#fff", "circle-stroke-width": 1.5 } },
  );
  return style;
}

// The facility icons (`facility-<kind>`) as the app draws them: the app's
// marker glyph in its colour on a light plate (`FacilityIcons`), from the
// style's `cominavi:facilityIcons`. Drawn once, added after every setStyle.
const facilityIcons = new Map();

async function prepareFacilityIcons() {
  const { size, kinds } = state.venueStyles.light.metadata["cominavi:facilityIcons"];
  const ratio = 2;
  const glyph = async (image, color) => {
    const svg = (await (await fetch(`/icons/${image}.svg`)).text()).replace(/fill="#[0-9a-fA-F]{6}"/g, `fill="${color}"`);
    const element = new Image();
    element.src = `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
    await element.decode();
    return element;
  };
  const draw = async (name, image, color, secondImage, secondColor) => {
    // A second glyph (`secondImage`) beside the first on a wider plate, as
    // `FacilityIcons.plate(glyphs:size:)` draws it.
    const box = size * 0.68;
    const gap = size * 0.04;
    const width = secondImage ? size * 0.32 + 2 * box + gap : size;
    const canvas = document.createElement("canvas");
    canvas.width = Math.round(width * ratio);
    canvas.height = size * ratio;
    const ctx = canvas.getContext("2d");
    ctx.scale(ratio, ratio);
    ctx.beginPath();
    ctx.roundRect(0.5, 0.5, width - 1, size - 1, size * 0.2);
    ctx.fillStyle = "#fff";
    ctx.fill();
    ctx.strokeStyle = "rgba(0, 0, 0, 0.18)";
    ctx.lineWidth = 1;
    ctx.stroke();
    const inset = size * 0.16;
    if (image) {
      ctx.drawImage(await glyph(image, color), inset, inset, box, box);
      if (secondImage) ctx.drawImage(await glyph(secondImage, secondColor), inset + box + gap, inset, box, box);
    } else {
      ctx.fillStyle = color;
      ctx.beginPath();
      ctx.arc(size / 2, size / 2, size / 2 - inset - size * 0.18, 0, 2 * Math.PI);
      ctx.fill();
    }
    facilityIcons.set(name, ctx.getImageData(0, 0, canvas.width, canvas.height));
  };
  await Promise.all([
    ...Object.entries(kinds).map(([kind, icon]) => draw(`facility-${kind}`, icon.image, icon.color, icon.secondImage, icon.secondColor)),
    draw("facility-other", null, "#211714"),
    ...Object.values(state.venueStyles).flatMap((style) => {
      const table = style.metadata["cominavi:verticalIcons"];
      return Object.entries(table.kinds).map(([kind, image]) => drawVertical(table, kind, image));
    }),
  ]);
  for (const style of Object.values(state.venueStyles)) drawDoorway(style.metadata["cominavi:doorwayIcon"]);
}

// The doorway, a gap in a wall line with a jamb mark at each end
// (`DoorwayIcon`).
function drawDoorway({ name, width, height, gap, jamb, gapColor, wallColor }) {
  const ratio = 2;
  const canvas = document.createElement("canvas");
  canvas.width = Math.round(width * ratio);
  canvas.height = Math.round(height * ratio);
  const ctx = canvas.getContext("2d");
  ctx.scale(ratio, ratio);
  ctx.fillStyle = gapColor;
  ctx.fillRect(0, (height - gap) / 2, width, gap);
  ctx.fillStyle = wallColor;
  for (const x of [0, width - jamb]) {
    ctx.beginPath();
    ctx.roundRect(x, 0, jamb, height, jamb / 2);
    ctx.fill();
  }
  facilityIcons.set(name, ctx.getImageData(0, 0, canvas.width, canvas.height));
}

// The stairs, escalator and elevator pictograms (`VerticalIcons`): the
// glyph's cut-out square in the theme's colour on a plate of its halo.
async function drawVertical(table, kind, image) {
  const { size, prefix, color, plate } = table;
  const ratio = 2;
  const canvas = document.createElement("canvas");
  canvas.width = canvas.height = size * ratio;
  const ctx = canvas.getContext("2d");
  ctx.scale(ratio, ratio);
  ctx.beginPath();
  ctx.roundRect(0, 0, size, size, size * 0.22);
  ctx.fillStyle = plate;
  ctx.fill();
  const svg = (await (await fetch(`/icons/${image}.svg`)).text()).replace(/fill="#[0-9a-fA-F]{6}"/g, `fill="${color}"`);
  const glyph = new Image();
  glyph.src = `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
  await glyph.decode();
  const glyphSide = ((size - 2) * 24) / 18;
  ctx.drawImage(glyph, (size - glyphSide) / 2, (size - glyphSide) / 2, glyphSide, glyphSide);
  facilityIcons.set(prefix + kind, ctx.getImageData(0, 0, canvas.width, canvas.height));
}

function addFacilityIcons() {
  for (const [name, data] of facilityIcons) {
    if (!map.hasImage(name)) map.addImage(name, data, { pixelRatio: 2 });
  }
}

function applyStyle() {
  const center = map ? map.getCenter() : null;
  map.setStyle(composeStyle(), { diff: false });
  if (center) map.setCenter(center);
}

function refreshData() {
  if (!map.isStyleLoaded()) {
    map.once("idle", refreshData);
    return;
  }
  const data = venueData();
  for (const [name, value] of Object.entries(data)) map.getSource(name)?.setData(value);
}

function refreshFilters() {
  for (const layer of state.venueStyles[state.theme].layers) {
    if (map.getLayer(layer.id)) map.setFilter(layer.id, venueFilter(layer.metadata, state.level, state.day, state.time, openPartitions()));
  }
  map.getSource("venue-hall-use")?.setData(collection(hallUseFeatures()));
}

function refreshOpacity() {
  const set = (id, prop, value) => map.getLayer(id) && map.setPaintProperty(id, prop, value);
  const visible = (id, on) => map.getLayer(id) && map.setLayoutProperty(id, "visibility", on ? "visible" : "none");
  set("underlay-aerial", "raster-opacity", state.opacity.aerial);
  visible("underlay-aerial", state.opacity.aerial > 0);
  for (const raster of rasterSources()) {
    set(raster.id, "raster-opacity", state.opacity.raster);
    visible(raster.id, state.opacity.raster > 0);
  }
  for (const layer of state.venueStyles[state.theme].layers) {
    if (layer.type === "fill") set(layer.id, "fill-opacity", (layer.paint["fill-opacity"] ?? 1) * state.opacity.fill);
  }
}

// Official raster -------------------------------------------------------------

function catalogHall(areaId) {
  return state.config.catalog?.halls.find((h) => h.id === areaId);
}

function rasterFor(day, mapId) {
  return state.config.rasters.find((r) => r.day === day && r.mapId === mapId);
}

function rasterDay() {
  // Day 1's map when "all days" is selected; the hall shapes do not change by day.
  return state.day ?? 1;
}

function loadImage(day, mapId) {
  const key = `${day}/${mapId}`;
  if (!state.rasterImages.has(key)) {
    state.rasterImages.set(key, new Promise((resolve, reject) => {
      const image = new Image();
      image.onload = () => resolve(image);
      image.onerror = () => reject(new Error(`No official map for day ${day}, map ${mapId}`));
      image.src = `/api/raster/${day}/${mapId}`;
    }));
  }
  return state.rasterImages.get(key);
}

// A blob URL of the hall's part of the map raster, for an image source.
async function cropHall(day, hall) {
  const key = `${day}/${hall.id}`;
  if (state.rasterCrops.has(key)) return state.rasterCrops.get(key);
  const image = await loadImage(day, hall.mapId);
  const [x, y, w, h] = hall.box;
  const canvas = document.createElement("canvas");
  canvas.width = w;
  canvas.height = h;
  canvas.getContext("2d").drawImage(image, x, y, w, h, 0, 0, w, h);
  const blob = await new Promise((resolve) => canvas.toBlob(resolve, "image/png"));
  const url = URL.createObjectURL(blob);
  state.rasterCrops.set(key, url);
  return url;
}

function rasterSources() {
  const day = rasterDay();
  const out = [];
  for (const reg of registeredHalls()) {
    const hall = catalogHall(reg.areaId);
    const url = hall && state.rasterCrops.get(`${day}/${hall.id}`);
    if (!url) continue;
    const [x, y, w, h] = hall.box;
    out.push({
      id: `underlay-official-${hall.id}`,
      url,
      coordinates: [[x, y], [x + w, y], [x + w, y + h], [x, y + h]].map(([px, py]) => applyTransform(reg.transform, px, py)),
    });
  }
  return out;
}

async function prepareRasters() {
  const day = rasterDay();
  const jobs = registeredHalls()
    .map((reg) => catalogHall(reg.areaId))
    .filter((hall) => hall && rasterFor(day, hall.mapId))
    .map((hall) => cropHall(day, hall).catch(() => null));
  await Promise.all(jobs);
}

// The image URL each official-map source shows, to tell a new day from a refit.
const rasterUrls = new Map();

async function refreshRasters() {
  await prepareRasters();
  if (!map.isStyleLoaded()) {
    map.once("idle", refreshRasters);
    return;
  }
  const wanted = rasterSources();
  const wantedIds = new Set(wanted.map((r) => r.id));
  // Drop the overlay of a hall whose image or registration is gone for this day.
  for (const layer of map.getStyle().layers) {
    if (layer.id.startsWith("underlay-official-") && !wantedIds.has(layer.id)) {
      map.removeLayer(layer.id);
      map.removeSource(layer.id);
      rasterUrls.delete(layer.id);
    }
  }
  for (const raster of wanted) {
    const source = map.getSource(raster.id);
    if (source && rasterUrls.get(raster.id) !== raster.url) {
      source.updateImage({ url: raster.url, coordinates: raster.coordinates });
      rasterUrls.set(raster.id, raster.url);
    } else if (source) {
      source.setCoordinates(raster.coordinates);
    } else {
      rasterUrls.set(raster.id, raster.url);
      map.addSource(raster.id, { type: "image", url: raster.url, coordinates: raster.coordinates });
      map.addLayer(
        { id: raster.id, type: "raster", source: raster.id, paint: { "raster-opacity": state.opacity.raster, "raster-fade-duration": 0 } },
        state.venueStyles[state.theme].layers[0].id,
      );
    }
  }
  refreshOpacity();
}

// Raster pane: the official map of the selected hall, for picking map units.
const pane = { scale: 1, offsetX: 0, offsetY: 0, image: null, hall: null, drag: null };

async function showRasterPane() {
  const hall = catalogHall(state.areaId);
  const paneElement = document.getElementById("raster-pane");
  paneElement.hidden = !hall;
  if (!hall) return;
  document.getElementById("raster-title").textContent = `${hall.name} official map, day ${rasterDay()}`;
  pane.hall = hall;
  pane.image = null;
  if (rasterFor(rasterDay(), hall.mapId)) {
    try {
      pane.image = await loadImage(rasterDay(), hall.mapId);
    } catch {
      pane.image = null;
    }
  }
  fitPane();
  drawPane();
}

function fitPane() {
  const canvas = document.getElementById("raster-canvas");
  const rect = canvas.getBoundingClientRect();
  canvas.width = rect.width * devicePixelRatio;
  canvas.height = rect.height * devicePixelRatio;
  const [x, y, w, h] = pane.hall.box;
  pane.scale = Math.min(canvas.width / w, canvas.height / h) * 0.95;
  pane.offsetX = (canvas.width - w * pane.scale) / 2 - x * pane.scale;
  pane.offsetY = (canvas.height - h * pane.scale) / 2 - y * pane.scale;
}

function drawPane() {
  const canvas = document.getElementById("raster-canvas");
  const ctx = canvas.getContext("2d");
  ctx.setTransform(1, 0, 0, 1, 0, 0);
  ctx.fillStyle = "#fff";
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  if (!pane.hall) return;
  ctx.setTransform(pane.scale, 0, 0, pane.scale, pane.offsetX, pane.offsetY);
  ctx.imageSmoothingEnabled = pane.scale < 2;
  const [x, y, w, h] = pane.hall.box;
  if (pane.image) {
    ctx.drawImage(pane.image, 0, 0);
  } else {
    ctx.fillStyle = "#555";
    ctx.font = `${16 / pane.scale}px sans-serif`;
    ctx.fillText("No official map image: pass --image-database. Type map units in the table.", x + 10 / pane.scale, y + 24 / pane.scale);
  }
  ctx.strokeStyle = "rgba(31,111,235,0.8)";
  ctx.lineWidth = 2 / pane.scale;
  ctx.strokeRect(x, y, w, h);
  const [tw, th] = state.config.catalog?.tableSize || [40, 40];
  if (!pane.image) {
    ctx.fillStyle = "rgba(100,100,100,0.35)";
    for (const t of state.tables) if (t.hallId === pane.hall.id) ctx.fillRect(t.x, t.y, tw, th);
  }
  const points = currentHall()?.controlPoints || [];
  points.forEach((p, i) => {
    if (!p.map) return;
    const r = 9 / pane.scale;
    ctx.beginPath();
    ctx.arc(p.map[0], p.map[1], r, 0, Math.PI * 2);
    ctx.fillStyle = i === state.activePoint ? "#ff2d7a" : "#1f6feb";
    ctx.fill();
    ctx.fillStyle = "#fff";
    ctx.font = `bold ${11 / pane.scale}px sans-serif`;
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    ctx.fillText(String(i + 1), p.map[0], p.map[1]);
  });
}

function paneToMap(event) {
  const canvas = document.getElementById("raster-canvas");
  const rect = canvas.getBoundingClientRect();
  const px = (event.clientX - rect.left) * devicePixelRatio;
  const py = (event.clientY - rect.top) * devicePixelRatio;
  return [(px - pane.offsetX) / pane.scale, (py - pane.offsetY) / pane.scale];
}

function setupPane() {
  const canvas = document.getElementById("raster-canvas");
  canvas.addEventListener("wheel", (event) => {
    event.preventDefault();
    const [mx, my] = paneToMap(event);
    const factor = Math.exp(-event.deltaY * 0.002);
    pane.scale = Math.min(20, Math.max(0.02, pane.scale * factor));
    const rect = canvas.getBoundingClientRect();
    pane.offsetX = (event.clientX - rect.left) * devicePixelRatio - mx * pane.scale;
    pane.offsetY = (event.clientY - rect.top) * devicePixelRatio - my * pane.scale;
    drawPane();
  }, { passive: false });
  canvas.addEventListener("pointerdown", (event) => {
    pane.drag = { x: event.clientX, y: event.clientY, ox: pane.offsetX, oy: pane.offsetY, moved: false };
    canvas.setPointerCapture(event.pointerId);
  });
  canvas.addEventListener("pointermove", (event) => {
    const [mx, my] = paneToMap(event);
    document.getElementById("raster-cursor").textContent = `x ${mx.toFixed(0)}, y ${my.toFixed(0)}`;
    if (!pane.drag) return;
    const dx = event.clientX - pane.drag.x;
    const dy = event.clientY - pane.drag.y;
    if (Math.hypot(dx, dy) > 4) pane.drag.moved = true;
    if (pane.drag.moved) {
      pane.offsetX = pane.drag.ox + dx * devicePixelRatio;
      pane.offsetY = pane.drag.oy + dy * devicePixelRatio;
      drawPane();
    }
  });
  canvas.addEventListener("pointerup", (event) => {
    const moved = pane.drag?.moved;
    pane.drag = null;
    if (moved) return;
    if (state.activePoint == null) startPick(addPoint(), "map");
    const point = currentHall().controlPoints[state.activePoint];
    const [mx, my] = paneToMap(event);
    point.map = [Math.round(mx * 10) / 10, Math.round(my * 10) / 10];
    delete point.draft;
    startPick(state.activePoint, point.lngLat ? null : "photo");
    pointsChanged();
  });
}

// Registration ----------------------------------------------------------------

function currentHall() {
  if (state.areaId == null) return null;
  let hall = state.registration.halls.find((h) => h.areaId === state.areaId);
  if (!hall) {
    const area = catalogHall(state.areaId);
    hall = {
      area: area.name,
      areaId: area.id,
      mapId: area.mapId,
      hall: guessBaseHall(area) || "",
      controlPoints: [],
      transform: null,
      rmsMeters: null,
      checkedOn: state.config.today,
    };
    state.registration.halls.push(hall);
  }
  return hall;
}

function guessBaseHall(area) {
  const match = state.baseMap.features.find((f) => f.properties.class === "hall" && f.properties.hall === area.allFilename);
  return match?.properties.id;
}

function addPoint(label) {
  const hall = currentHall();
  const used = new Set(hall.controlPoints.map((p) => p.label));
  hall.controlPoints.push({
    label: label || CORNER_LABELS.find((l) => !used.has(l)) || `P${hall.controlPoints.length + 1}`,
    map: null,
    lngLat: null,
    residualMeters: null,
  });
  renderPoints();
  return hall.controlPoints.length - 1;
}

function startPick(index, target) {
  state.activePoint = index;
  state.pickTarget = target;
  const hint = document.getElementById("pick-hint");
  const canvas = map.getCanvasContainer();
  canvas.classList.toggle("picking", target === "photo" || state.measuring);
  if (target) {
    const label = currentHall().controlPoints[index]?.label;
    hint.textContent = target === "map"
      ? `Click "${label}" on the official map (right)`
      : `Click "${label}" on the aerial photo`;
    hint.hidden = false;
    if (target === "photo" && (state.opacity.aerial === 0 || state.opacity.fill > 0.5)) {
      setOpacity("aerial", 1);
      setOpacity("fill", 0.15);
    }
  } else {
    hint.hidden = true;
  }
  renderPoints();
  drawPane();
}

function pointsChanged() {
  state.dirty = true;
  refit();
  renderPoints();
  renderMarkers();
  drawPane();
  refreshData();
  refreshRasters();
}

function refit() {
  const hall = currentHall();
  if (!hall) return;
  fitHall(hall);
  const option = document.querySelector(`#reg-area option[value="${hall.areaId}"]`);
  if (option) option.textContent = areaLabel(catalogHall(hall.areaId));
}

function areaLabel(area) {
  const reg = state.registration.halls.find((h) => h.areaId === area.id && h.transform);
  return `${area.name} (${area.allFilename}, map ${area.mapId})${reg ? ` · RMS ${Number(reg.rmsMeters).toFixed(2)} m` : ""}`;
}

function fitHall(hall) {
  const complete = hall.controlPoints.filter((p) => p.map && p.lngLat);
  const readout = document.getElementById("fit-readout");
  hall.controlPoints.forEach((p) => (p.residualMeters = null));
  if (complete.length < 3) {
    hall.transform = null;
    hall.rmsMeters = null;
    readout.textContent = `${complete.length} complete points; the fit needs 3, the file needs 4.`;
    return;
  }
  try {
    const fit = fitOrthogonal(complete.map((p) => p.map), complete.map((p) => p.lngLat));
    hall.transform = fit.transform;
    hall.rmsMeters = fit.rms;
    complete.forEach((p, i) => (p.residualMeters = fit.residuals[i]));
    const scale = Math.hypot(fit.transform[0] * localFrame(0, fit.transform[5]).perLng, fit.transform[3] * localFrame(0, 0).perLat);
    readout.innerHTML = `RMS <strong>${fit.rms.toFixed(2)} m</strong> over ${complete.length} points; ` +
      `${(scale * 100).toFixed(2)} cm per map unit.` +
      (complete.length < 4 ? " Add a fourth point to save." : "");
  } catch (error) {
    hall.transform = null;
    readout.textContent = error.message;
  }
}

function renderPoints() {
  const body = document.querySelector("#points tbody");
  body.replaceChildren();
  const hall = currentHall();
  if (!hall) return;
  hall.controlPoints.forEach((p, i) => {
    const row = document.createElement("tr");
    if (i === state.activePoint) row.className = "active";
    const residual = p.residualMeters == null ? "–" : `${p.residualMeters.toFixed(2)} m`;
    const residualClass = p.residualMeters == null ? "" : p.residualMeters > RESIDUAL_LIMIT_METERS ? "residual-bad" : "residual-good";
    row.innerHTML = `
      <td>${i + 1}</td>
      <td><input type="text" class="label-input" value="${escapeHTML(p.label)}" aria-label="Point ${i + 1} label"></td>
      <td>
        <input type="number" class="map-x" step="1" value="${(p.map || p.draft || [])[0] ?? ""}" aria-label="Point ${i + 1} map x">
        <input type="number" class="map-y" step="1" value="${(p.map || p.draft || [])[1] ?? ""}" aria-label="Point ${i + 1} map y">
        <button type="button" class="pick pick-map" aria-pressed="${state.activePoint === i && state.pickTarget === "map"}" title="Pick on the official map">Pick</button>
      </td>
      <td>
        <span class="lnglat">${p.lngLat ? "set" : "–"}</span>
        <button type="button" class="pick pick-photo" aria-pressed="${state.activePoint === i && state.pickTarget === "photo"}" title="Pick on the aerial photo">Pick</button>
      </td>
      <td class="${residualClass}">${residual}</td>
      <td><button type="button" class="pick remove" title="Remove the point" aria-label="Remove point ${i + 1}">×</button></td>`;
    if (p.lngLat) row.querySelector(".lnglat").title = `${p.lngLat[0].toFixed(7)}, ${p.lngLat[1].toFixed(7)}`;
    row.querySelector(".label-input").addEventListener("change", (e) => { p.label = e.target.value; state.dirty = true; });
    const setMap = () => {
      const x = parseFloat(row.querySelector(".map-x").value);
      const y = parseFloat(row.querySelector(".map-y").value);
      if (Number.isFinite(x) && Number.isFinite(y)) {
        p.map = [x, y];
        delete p.draft;
        pointsChanged();
      } else {
        // Keep a half-typed pair without redrawing the row, which would clear it.
        p.draft = [Number.isFinite(x) ? x : null, Number.isFinite(y) ? y : null];
        if (p.map) {
          p.map = null;
          pointsChanged();
        }
      }
    };
    row.querySelector(".map-x").addEventListener("change", setMap);
    row.querySelector(".map-y").addEventListener("change", setMap);
    row.querySelector(".pick-map").addEventListener("click", () => startPick(i, "map"));
    row.querySelector(".pick-photo").addEventListener("click", () => startPick(i, "photo"));
    row.querySelector(".remove").addEventListener("click", () => {
      hall.controlPoints.splice(i, 1);
      state.activePoint = null;
      startPick(null, null);
      pointsChanged();
    });
    body.append(row);
  });
}

function renderMarkers() {
  for (const marker of state.markers) marker.remove();
  state.markers = [];
  const hall = currentHall();
  if (!hall) return;
  hall.controlPoints.forEach((p, i) => {
    if (!p.lngLat) return;
    const element = document.createElement("div");
    element.className = "cp-marker";
    element.textContent = String(i + 1);
    element.title = `${p.label}: drag to adjust`;
    const marker = new maplibregl.Marker({ element, draggable: true }).setLngLat(p.lngLat).addTo(map);
    marker.on("dragend", () => {
      const { lng, lat } = marker.getLngLat();
      p.lngLat = [lng, lat];
      pointsChanged();
    });
    state.markers.push(marker);
  });
}

async function saveRegistration() {
  const status = document.getElementById("save-status");
  const halls = state.registration.halls.filter((h) => h.controlPoints.some((p) => p.map && p.lngLat));
  for (const hall of halls) {
    const complete = hall.controlPoints.filter((p) => p.map && p.lngLat);
    if (complete.length < 4) {
      status.textContent = `${hall.area} has ${complete.length} complete points; a hall needs 4.`;
      return;
    }
    if (!hall.hall) {
      status.textContent = `Choose the base map hall for ${hall.area}.`;
      return;
    }
  }
  const payload = {
    ...state.registration,
    catalogConfirmed: document.getElementById("catalog-confirm").checked,
    halls: halls.map((h) => ({ ...h, controlPoints: h.controlPoints.filter((p) => p.map && p.lngLat) })),
  };
  status.textContent = "Saving…";
  const response = await fetch("/api/registration", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(payload),
  });
  const result = await response.json();
  if (!result.ok) {
    status.textContent = `Not saved: ${result.error}`;
    return;
  }
  state.registration = result.registration;
  state.dirty = false;
  status.textContent = `Saved ${result.path}`;
  renderRegistration();
  loadProblems();
}

function renderRegistration() {
  const areaSelect = document.getElementById("reg-area");
  const hallSelect = document.getElementById("reg-hall");
  const catalog = state.config.catalog;
  areaSelect.replaceChildren(new Option(catalog ? "Choose a hall…" : "No catalog: pass --catalog", ""));
  for (const area of catalog?.halls || []) {
    areaSelect.append(new Option(areaLabel(area), area.id));
  }
  areaSelect.value = state.areaId ?? "";
  hallSelect.replaceChildren(new Option("–", ""));
  for (const f of state.baseMap.features.filter((x) => x.properties.class === "hall")) {
    hallSelect.append(new Option(`${f.properties.id} (${displayName(f.properties.name) || f.properties.hall})`, f.properties.id));
  }
  hallSelect.value = currentHall()?.hall || "";
  const loaded = state.config.catalog?.sha256;
  const stored = state.registration.catalogSha256;
  const mismatch = Boolean(loaded && state.config.files.registration.exists && stored !== loaded);
  document.getElementById("catalog-confirm-row").hidden = !mismatch;
  document.getElementById("catalog-confirm").checked = false;
  hallSelect.disabled = state.areaId == null;
  document.getElementById("add-point").disabled = state.areaId == null;
  document.getElementById("add-corners").disabled = state.areaId == null;
  refit();
  renderPoints();
  renderMarkers();
}

// Measuring -------------------------------------------------------------------

function measureData() {
  if (!state.measure) return collection([]);
  return collection([
    { type: "Feature", geometry: { type: "LineString", coordinates: [state.measure.from, state.measure.at] }, properties: {} },
    { type: "Feature", geometry: { type: "Point", coordinates: state.measure.from }, properties: {} },
  ]);
}

function measureAt(lngLat) {
  const onLevel = (f) => (f.properties.levels || []).includes(state.level);
  const candidates = [
    ...state.baseMap.features.filter((f) => onLevel(f) && f.properties.class !== "site"),
    ...state.eventLayer.features.filter((f) => f.geometry && onLevel(f)),
  ];
  const best = nearestEdge(lngLat, candidates);
  const readout = document.getElementById("measure-readout");
  if (!best) {
    readout.textContent = "No vector edge on this level.";
    state.measure = null;
  } else {
    const rings = best.feature.geometry.type === "Polygon" ? best.feature.geometry.coordinates : null;
    const side = rings ? (pointInPolygon(lngLat, rings) ? "inside" : "outside") : "off";
    state.measure = { from: lngLat, at: best.at };
    readout.innerHTML = `<strong>${best.distance.toFixed(2)} m</strong> to the edge of ${escapeHTML(best.feature.properties.id)} ` +
      `(${side}). Clicked ${lngLat[0].toFixed(7)}, ${lngLat[1].toFixed(7)}.`;
  }
  map.getSource("tool-measure")?.setData(measureData());
}

// Checks -----------------------------------------------------------------------

async function loadProblems() {
  const list = document.getElementById("problems");
  list.replaceChildren(Object.assign(document.createElement("li"), { textContent: "Running…" }));
  try {
    const problems = await getJSON("/api/problems");
    list.replaceChildren();
    if (!problems.length) {
      list.append(Object.assign(document.createElement("li"), { className: "ok", textContent: "No problems." }));
    }
    for (const p of problems) {
      const item = document.createElement("li");
      item.className = p.severity;
      item.textContent = `${p.severity}: ${p.where}: ${p.message} (${p.file})`;
      list.append(item);
    }
  } catch (error) {
    list.replaceChildren(Object.assign(document.createElement("li"), { className: "error", textContent: error.message }));
  }
}

// Controls --------------------------------------------------------------------

function escapeHTML(text) {
  return String(text).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
}

function setOpacity(kind, value) {
  state.opacity[kind] = value;
  const input = document.getElementById(`${kind}-opacity`);
  input.value = value;
  input.nextElementSibling.textContent = `${Math.round(value * 100)}%`;
  refreshOpacity();
}

function renderLevelButtons() {
  const group = document.getElementById("levels");
  group.replaceChildren();
  for (const level of LEVELS) {
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = `${level}F`;
    button.setAttribute("aria-pressed", String(level === state.level));
    button.addEventListener("click", () => {
      state.level = level;
      renderLevelButtons();
      refreshFilters();
      if (state.measure) measureAt(state.measure.from);
    });
    group.append(button);
  }
}

function renderFiles() {
  const files = state.config.files;
  const list = document.getElementById("files");
  const item = (label, file, extra = "") => {
    const li = document.createElement("li");
    li.innerHTML = `${label}: ${file ? escapeHTML(file.path) : "<span class=flag>none</span>"}` +
      (file?.fixture ? ' <span class="flag">(fixture)</span>' : "") + extra;
    list.append(li);
  };
  list.replaceChildren();
  item("Base map", files.baseMap);
  item("Event layer", files.eventLayer);
  item("Registration", files.registration, files.registration.exists ? "" : ' <span class="flag">(new)</span>');
  item("Catalog", files.catalog, state.config.catalog ? ` (C${state.config.catalog.comiketNo}, ${state.tables.length} tables)` : "");
  item("Official maps", files.imageDatabase, ` (${state.config.rasters.length} images)`);
  item("Style", { path: files.styles[state.theme] });
}

function setupControls() {
  document.querySelectorAll("#themes button").forEach((button) => {
    button.addEventListener("click", async () => {
      state.theme = button.dataset.theme;
      document.querySelectorAll("#themes button").forEach((b) => b.setAttribute("aria-pressed", String(b === button)));
      document.body.classList.toggle("dark", state.theme === "dark");
      renderFiles();
      applyStyle();
    });
  });
  const daySelect = document.getElementById("day");
  daySelect.append(new Option("All days", ""));
  for (const d of state.eventLayer.days || []) daySelect.append(new Option(`Day ${d.day} (${d.date})`, d.day));
  daySelect.addEventListener("change", async () => {
    state.day = daySelect.value === "" ? null : Number(daySelect.value);
    refreshFilters();
    await refreshRasters();
    if (state.areaId != null) showRasterPane();
  });
  document.getElementById("time").addEventListener("change", (event) => {
    state.time = event.target.value || null;
    refreshFilters();
  });
  document.getElementById("language").addEventListener("change", (event) => {
    state.language = event.target.value;
    refreshData();
  });
  for (const kind of ["aerial", "raster", "fill"]) {
    const input = document.getElementById(`${kind}-opacity`);
    input.nextElementSibling.textContent = `${Math.round(input.value * 100)}%`;
    input.addEventListener("input", () => setOpacity(kind, Number(input.value)));
  }
  document.getElementById("preset-photo").addEventListener("click", () => {
    setOpacity("aerial", 1); setOpacity("raster", 0); setOpacity("fill", 0.15);
  });
  document.getElementById("preset-raster").addEventListener("click", () => {
    setOpacity("aerial", 0.6); setOpacity("raster", 0.8); setOpacity("fill", 0.15);
  });
  document.getElementById("preset-app").addEventListener("click", () => {
    setOpacity("aerial", 0); setOpacity("raster", 0); setOpacity("fill", 1);
  });
  const measure = document.getElementById("measure");
  measure.addEventListener("click", () => {
    state.measuring = !state.measuring;
    measure.setAttribute("aria-pressed", String(state.measuring));
    map.getCanvasContainer().classList.toggle("picking", state.measuring);
    if (state.measuring && (state.opacity.aerial === 0 || state.opacity.fill > 0.5)) document.getElementById("preset-photo").click();
    if (!state.measuring) {
      state.measure = null;
      document.getElementById("measure-readout").textContent = "Turn on, then click a point on the photo.";
      map.getSource("tool-measure")?.setData(measureData());
    }
  });
  document.getElementById("reg-area").addEventListener("change", (event) => {
    state.areaId = event.target.value === "" ? null : Number(event.target.value);
    startPick(null, null);
    renderRegistration();
    showRasterPane();
    const hall = currentHall();
    const base = hall && baseHall(hall.hall);
    if (base) {
      const bounds = new maplibregl.LngLatBounds();
      for (const p of base.geometry.coordinates[0]) bounds.extend(p);
      map.fitBounds(bounds, { padding: { top: 60, bottom: 60, left: 60, right: 480 }, maxZoom: 19 });
    }
  });
  document.getElementById("reg-hall").addEventListener("change", (event) => {
    currentHall().hall = event.target.value;
    state.dirty = true;
    pointsChanged();
  });
  document.getElementById("add-point").addEventListener("click", () => startPick(addPoint(), "map"));
  document.getElementById("add-corners").addEventListener("click", () => {
    const hall = currentHall();
    const used = new Set(hall.controlPoints.map((p) => p.label));
    let first = null;
    for (const label of CORNER_LABELS) {
      if (used.has(label)) continue;
      const index = addPoint(label);
      if (first == null) first = index;
    }
    if (first != null) startPick(first, "map");
  });
  document.getElementById("save").addEventListener("click", saveRegistration);
  document.getElementById("refresh-problems").addEventListener("click", loadProblems);
  window.addEventListener("beforeunload", (event) => {
    if (state.dirty) event.preventDefault();
  });
  window.addEventListener("keydown", (event) => {
    if (event.key === "Escape") startPick(state.activePoint, null);
  });
}

function onMapClick(event) {
  const lngLat = [event.lngLat.lng, event.lngLat.lat];
  if (state.pickTarget === "photo" && state.activePoint != null) {
    const point = currentHall().controlPoints[state.activePoint];
    point.lngLat = [Number(lngLat[0].toFixed(7)), Number(lngLat[1].toFixed(7))];
    // Move to the next point that still needs its official-map position.
    const next = currentHall().controlPoints.findIndex((p) => !p.map);
    startPick(next >= 0 ? next : null, next >= 0 ? "map" : null);
    pointsChanged();
    return;
  }
  if (state.measuring) measureAt(lngLat);
}

async function main() {
  const [config, baseMap, eventLayer, registration, tables, venueLight, venueDark, streetsLight, streetsDark] = await Promise.all([
    getJSON("/api/config"),
    getJSON("/api/basemap"),
    getJSON("/api/event-layer"),
    getJSON("/api/registration"),
    getJSON("/api/tables"),
    getJSON("/styles/venue-light.json"),
    getJSON("/styles/venue-dark.json"),
    getJSON("/styles/streets-light.json"),
    getJSON("/styles/streets-dark.json"),
  ]);
  Object.assign(state, { config, baseMap, eventLayer, registration });
  state.tables = tables.rows.map((row) => Object.fromEntries(tables.columns.map((c, i) => [c, row[i]])));
  state.venueStyles = { light: venueLight, dark: venueDark };
  state.streets = { light: streetsLight, dark: streetsDark };
  if (window.matchMedia("(prefers-color-scheme: dark)").matches) {
    state.theme = "dark";
    document.body.classList.add("dark");
    document.querySelectorAll("#themes button").forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.theme === "dark")));
  }
  document.getElementById("title").textContent = `C${config.event} map preview`;
  document.getElementById("raster-note").textContent = config.rasters.length
    ? "The official map is placed per hall through the registration; a hall without one has no official map underlay."
    : "No official map images: pass --image-database to draw them.";

  await Promise.all([prepareRasters(), prepareFacilityIcons()]);
  map = new maplibregl.Map({
    container: "map",
    style: composeStyle(),
    center: VENUE_CENTER,
    zoom: 16,
    hash: true,
    localIdeographFontFamily: '"Hiragino Sans", "Hiragino Kaku Gothic ProN", "Noto Sans CJK JP", sans-serif',
    attributionControl: { compact: false },
  });
  map.addControl(new maplibregl.NavigationControl({ visualizePitch: true }), "bottom-right");
  map.addControl(new maplibregl.ScaleControl({ maxWidth: 140, unit: "metric" }), "bottom-left");
  map.on("click", onMapClick);
  map.on("styleimagemissing", (event) => {
    if (facilityIcons.has(event.id)) addFacilityIcons();
  });
  window.previewMap = map; // for the browser console and automated checks

  renderFiles();
  renderLevelButtons();
  setupControls();
  setupPane();
  renderRegistration();
  loadProblems();
}

main().catch((error) => {
  document.body.insertAdjacentHTML("afterbegin", `<pre style="color:red;padding:12px">${escapeHTML(error.stack || error)}</pre>`);
});
