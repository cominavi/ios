# Crawl enrichment integration

ComiNavi has one catalog authority for each event: the database downloaded
from Circle.ms or ComiNavi. Collector output is bundled only as an optional
offline fallback for the matching event (currently C109), stripped of all
provenance metadata and XZ-compressed. Once the device stores a server realtime
snapshot for the event, the server snapshot becomes authoritative and only
matching OCR search text (for non-held media) is backfilled from the bundled
sidecar.

| Mode | Catalog and placement | Circle artwork | Tags | Social and shinagaki |
| --- | --- | --- | --- | --- |
| Circle.ms | Live, authoritative database selected from the Circle.ms event API | Live Circle.ms image database | Circle.ms query API | Bundled crawl enrichment when the event matches and no server snapshot is stored |
| Demo data | Frozen C104 Circle.ms-format database for debug and staging | Bundled C104 image database | None | None |

There is no standalone crawl-data catalog mode and no bundled C109 placement or
image database. Matches join the live `ComiketCircleExtend` rows by `WCId`,
which remains stable across Web Catalog database revisions. A crawl match that
cannot resolve through that public identifier is omitted rather than attached
to a mutable local circle ID.

Refresh the bundled enrichment from a verified published snapshot:

```sh
Scripts/prepare-crawl-catalog.sh --from-snapshot <preview.json> <enrichment.json>
```

Or validate and package a raw collector export against its authoritative seed
database:

```sh
Scripts/prepare-crawl-catalog.sh
```

The script publishes XZ-compressed `crawl-c109-shinagaki.json.xz` alongside
the compact `crawl-c109-ocr-search.json.xz` search sidecar. In raw export
mode, all pre-publication provenance, `providerRelationships`, unique WCId
ownership, and `(comiket_no, circle_id, wc_id)` checks run before stripping.
All `provenance`, `providerRelationships`, and `enrichment` fields are
removed from the bundled files before compression. The OCR sidecar includes
text only when the individual OCR line has at least 0.80 confidence and (in
`--from-snapshot` mode) only for posts that still have non-held media. The app
uses that text only as a low-weight local search signal. Shinagaki media stays
at its HTTPS source and is cached by iOS instead of being copied into the
application bundle.

## Items read from the pictures

Under the pictures of an item list post, circle details list the items that a
model read from them: name, price, a New mark, the contents of a set and the
bonuses. The labels come from the service, one post at a time
(`GET /api/v2/events/{eventNumber}/posts/{postID}/shinagaki-analysis`), for
every event that has an import, and are not bundled.

- `ShinagakiAnalysisStore` asks for the posts of the circle that is open. On
  Wi-Fi, `FavoriteItemLists` also asks for those of the open Comiket's
  favorites, one after the other, at most 100 in half an hour. The store
  keeps each answer in Application Support (`ShinagakiAnalyses`, at most 1,000
  files) and asks again after five minutes with the `ETag`. Without a label,
  after an error or without a network, the card shows what it has, or nothing.
- `ShinagakiItemList` decides what is safe to show. An analysis, item or offer
  under 0.75 confidence is left out; that is where the labeling pipeline asks
  for a second review. An offer's `condition` is never shown, because in the
  C108 labels it holds the model's own remarks, but "free" on a condition is
  not called free. A set, a random draw or a price on a condition has a row
  with its own words, and its price never goes to the item in it.
- A label can miss items without a sign of it, so the note under the rows
  always says that the list can be incomplete.
- The pictures of favorites are not stored ahead. Without a network the rows
  can show under "Image unavailable".
- `ComiNaviTests/Fixtures/shinagaki-analyses-c108-v1.json` has six real C108
  answers. The scenario with `-cominavi-scenario-enrichment YES` has invented
  ones for circle 9721.
