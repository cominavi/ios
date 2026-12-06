# Map data schemas and fixtures

The contract for the vector map of Tokyo Big Sight. The design that explains it
is [`docs/design/map-vector.md`](../../docs/design/map-vector.md).

| File | What it is |
|---|---|
| `schema/common.v1.schema.json` | Definitions shared by the other schemas: ids, levels, localized text, sources, geometry. |
| `schema/basemap.v1.schema.json` | The permanent base map (`ComiNavi/Resources/MapData/BigSight/base.geojson`). |
| `schema/registration.v1.schema.json` | Per-Comiket control points and table transforms (`ComiNavi/Resources/MapData/BigSight/registration-c<N>.json`). |
| `schema/event-layer.v1.schema.json` | The per-Comiket event layer served by `cominavi/server`, with a snapshot bundled in the app. `cominavi/server` keeps a verbatim copy of this file and of `common.v1.schema.json`. |
| `fixtures/*` | Small valid examples for tests. They are not real venue data. |

The schemas use JSON Schema draft 2020-12. Load `common.v1.schema.json` first;
the others refer to it by its `$id`.

The preview and registration tool that reads these files is [`Tools/MapPreview`](../MapPreview/README.md); `python3 Tools/MapPreview/check.py` checks them.
