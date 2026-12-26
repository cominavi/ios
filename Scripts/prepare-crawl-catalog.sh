#!/bin/sh

set -eu

script_directory=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
project_directory=$(CDPATH= cd -- "${script_directory}/.." && pwd)

for command in shasum jq python3; do
    if ! command -v "${command}" >/dev/null 2>&1; then
        echo "Missing required command: ${command}" >&2
        exit 1
    fi
done

compress_xz() {
    python3 -c 'import lzma, sys; sys.stdout.buffer.write(lzma.compress(sys.stdin.buffer.read(), format=lzma.FORMAT_XZ, preset=6))'
}

assert_no_provenance() {
    if ! jq -e '[.. | objects | keys[] | select(ascii_downcase | contains("provenance"))] | length == 0' "$1" >/dev/null; then
        echo "Output unexpectedly contains provenance fields: $1" >&2
        exit 1
    fi
}

if [ "${1:-}" = "--from-snapshot" ]; then
    if [ "$#" -ne 3 ]; then
        echo "Usage: $0 --from-snapshot <preview.json> <enrichment.json>" >&2
        exit 1
    fi
    snapshot_source=$2
    ocr_source=$3

    if [ ! -f "${snapshot_source}" ]; then
        echo "Missing snapshot preview JSON: ${snapshot_source}" >&2
        exit 1
    fi
    if [ ! -f "${ocr_source}" ]; then
        echo "Missing OCR enrichment archive: ${ocr_source}" >&2
        exit 1
    fi

    event_number=$(jq -r 'if (.snapshot.eventNumber | type == "number" and . == floor and . >= 1) then .snapshot.eventNumber else empty end' "${snapshot_source}")
    if [ -z "${event_number}" ]; then
        echo "Invalid or missing .snapshot.eventNumber in: ${snapshot_source}" >&2
        exit 1
    fi

    destination="${project_directory}/ComiNavi/Resources/CrawlCatalogs/C${event_number}"
    mkdir -p "${destination}"
    staging_directory=$(mktemp -d "${destination}/.prepare-crawl-enrichment.XXXXXX")
    cleanup() {
        if [ -n "${staging_directory:-}" ] && [ -d "${staging_directory}" ]; then
            rm -rf "${staging_directory}"
        fi
    }
    trap cleanup 0
    trap 'exit 1' 1 2 3 15

    staged_enrichment="${staging_directory}/crawl-c${event_number}-shinagaki.json"
    staged_ocr_search="${staging_directory}/crawl-c${event_number}-ocr-search.json"

    python3 - "${snapshot_source}" "${ocr_source}" "${staged_enrichment}" "${staged_ocr_search}" <<'PY'
import json
import sys
from collections import defaultdict
from datetime import datetime, timezone

snapshot_path, ocr_path, out_posts_path, out_ocr_path = sys.argv[1:5]

with open(snapshot_path, "rb") as f:
    snapshot_doc = json.load(f)

snapshot = snapshot_doc["snapshot"]
event_number = int(snapshot["eventNumber"])
events = snapshot["events"]


def parse_timestamp(value: str | None) -> float:
    if not value:
        return float("-inf")
    normalized = value[:-1] + "+00:00" if value.endswith("Z") else value
    dt = datetime.fromisoformat(normalized)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.timestamp()


def is_newer(incoming: dict, current: dict) -> bool:
    inc_ts = parse_timestamp(incoming.get("occurredAt") or (incoming.get("post") or {}).get("occurredAt"))
    cur_ts = parse_timestamp(current.get("occurredAt") or (current.get("post") or {}).get("occurredAt"))
    if inc_ts != cur_ts:
        return inc_ts > cur_ts
    inc_rev = int(incoming.get("sourceRevision") or 0)
    cur_rev = int(current.get("sourceRevision") or 0)
    if inc_rev != cur_rev:
        return inc_rev > cur_rev
    return str(incoming.get("eventKey") or "") > str(current.get("eventKey") or "")


# Match CominaviRealtimeStore.merging: keep the newest head per (wcID, stateKind).
heads: dict[tuple[int, str], dict] = {}
for ev in events:
    state_kind = ev.get("stateKind")
    if state_kind not in ("shinagaki", "cover", "attendance"):
        continue
    for circle in ev.get("circles") or []:
        circle_event = circle.get("comiketNo")
        if circle_event is None:
            circle_event = circle.get("eventNumber")
        if circle_event != event_number:
            continue
        wc_id = circle.get("wcID")
        if not isinstance(wc_id, int) or wc_id <= 0:
            continue
        key = (wc_id, state_kind)
        cur = heads.get(key)
        if cur is None or is_newer(ev, cur):
            heads[key] = ev

# Group winning (wcID, stateKind) pairs by (stateKind, post.id, stateValue, eventKey).
grouped_targets: dict[tuple[str, str, str, str], tuple[dict, list[int]]] = {}
non_held_post_ids: set[str] = set()

for (wc_id, state_kind), ev in heads.items():
    post = ev.get("post") or {}
    post_id = str(post.get("id") or "")
    state_value = str(ev.get("stateValue") or "")
    event_key = str(ev.get("eventKey") or "")
    confidence = str(ev.get("confidence") or "")
    if not post_id or confidence not in ("high", "medium"):
        continue

    if state_kind in ("shinagaki", "cover"):
        media = post.get("media") or []
        if not media:
            continue
        post_url = post.get("url") or ""
        if any((m.get("url") or "") != post_url for m in media):
            non_held_post_ids.add(post_id)
    elif state_kind == "attendance":
        if state_value not in ("absent", "attending"):
            continue

    group_key = (state_kind, post_id, state_value, event_key)
    if group_key not in grouped_targets:
        grouped_targets[group_key] = (ev, [])
    grouped_targets[group_key][1].append(wc_id)

output_posts: list[dict] = []
for group_key in sorted(grouped_targets.keys()):
    state_kind, post_id, state_value, _event_key = group_key
    ev, wc_ids = grouped_targets[group_key]
    wc_ids = sorted(set(wc_ids))
    post = ev["post"]
    author = post.get("author") or {}
    author_handle = str(author.get("handle") or "")
    author_name = author.get("name")
    author_profile_url = author.get("profileImageURL")
    post_url = post.get("url")
    created_at = post.get("occurredAt") or ev.get("occurredAt")
    update_kind = str(ev.get("updateKind") or state_kind)
    confidence = str(ev["confidence"])

    author_obj: dict = {}
    if author_name is not None:
        author_obj["name"] = author_name
    if author_profile_url is not None:
        author_obj["profile_picture"] = author_profile_url

    targets = [
        {
            "comiket_no": event_number,
            "circle_id": 0,
            "wc_id": wc_id,
            "score": 100,
            "reasons": ["realtime_wcid"],
        }
        for wc_id in wc_ids
    ]

    entry: dict = {
        "tweet_id": post_id,
        "text": str(post.get("text") or ""),
        "author_handle": author_handle,
    }
    if post_url is not None:
        entry["tweet_url"] = post_url
    if created_at is not None:
        entry["created_at"] = created_at
    if author_name is not None:
        entry["author_name"] = author_name
    if author_obj:
        entry["author"] = author_obj

    if state_kind in ("shinagaki", "cover"):
        media_items = []
        for m in post.get("media") or []:
            media_entry = {
                "kind": str(m.get("type") or "unknown"),
                "url": str(m["url"]),
            }
            if m.get("previewURL") is not None:
                media_entry["preview_url"] = m["previewURL"]
            media_items.append(media_entry)
        entry["media"] = media_items
        entry["post_reasons"] = [update_kind]
        entry["post_confidence"] = confidence
        entry["placement_confidence"] = "high"
        entry["matched_circles"] = targets
        entry["attendance_targets"] = []
    else:
        mapped_status = "withdrawn" if state_value == "absent" else "attending"
        entry["media"] = []
        entry["post_reasons"] = [update_kind]
        entry["post_confidence"] = "low"
        entry["placement_confidence"] = "unmatched"
        entry["matched_circles"] = []
        entry["attendance_targets"] = targets
        entry["attendance"] = {
            "status": mapped_status,
            "confidence": confidence,
            "reasons": [update_kind],
        }

    output_posts.append(entry)

if not output_posts:
    raise SystemExit(f"No publishable events found in snapshot: {snapshot_path}")

with open(ocr_path, "rb") as f:
    ocr_doc = json.load(f)

ocr_posts: dict[str, str] = {}
for post in ocr_doc.get("posts") or []:
    tweet_id = str(post.get("tweetId") or "")
    if tweet_id not in non_held_post_ids:
        continue
    lines: list[str] = []
    seen: set[str] = set()
    for ocr_item in post.get("ocr") or []:
        for line in ocr_item.get("lines") or []:
            conf = line.get("confidence")
            raw_text = line.get("rawText")
            if isinstance(conf, (int, float)) and conf >= 0.80 and isinstance(raw_text, str) and raw_text:
                if raw_text not in seen:
                    seen.add(raw_text)
                    lines.append(raw_text)
    lines.sort()
    if lines:
        ocr_posts[tweet_id] = "\n".join(lines)

with open(out_posts_path, "w", encoding="utf-8") as f:
    json.dump(output_posts, f, ensure_ascii=False, separators=(",", ":"))

with open(out_ocr_path, "w", encoding="utf-8") as f:
    json.dump(
        {
            "schema_version": 1,
            "minimum_confidence": 0.80,
            "posts": ocr_posts,
        },
        f,
        ensure_ascii=False,
        separators=(",", ":"),
    )
PY

    assert_no_provenance "${staged_enrichment}"
    assert_no_provenance "${staged_ocr_search}"

    compress_xz <"${staged_enrichment}" >"${staged_enrichment}.xz"
    compress_xz <"${staged_ocr_search}" >"${staged_ocr_search}.xz"
    chmod 0644 "${staged_enrichment}.xz" "${staged_ocr_search}.xz"
    rm -f "${destination}/crawl-c${event_number}-shinagaki.json" "${destination}/crawl-c${event_number}-ocr-search.json"
    mv -f "${staged_enrichment}.xz" "${destination}/crawl-c${event_number}-shinagaki.json.xz"
    mv -f "${staged_ocr_search}.xz" "${destination}/crawl-c${event_number}-ocr-search.json.xz"
    rm -f "${staged_enrichment}" "${staged_ocr_search}"
    rmdir "${staging_directory}"
    staging_directory=
    echo "Prepared C${event_number} crawl enrichment from snapshot in ${destination}"
    exit 0
fi

collector_directory=${1:-"${project_directory}/../collector"}

if [ -f "${collector_directory}/out/catalog-seed/webcatalog109.db" ]; then
    comiket_no=109
elif [ -f "${collector_directory}/out/catalog-seed/webcatalog108.db" ]; then
    comiket_no=108
else
    comiket_no=109
fi

shinagaki_input=${2:-"${collector_directory}/out/c${comiket_no}-enriched/selected-posts.json"}
destination="${project_directory}/ComiNavi/Resources/CrawlCatalogs/C${comiket_no}"
catalog_source="${collector_directory}/out/catalog-seed/webcatalog${comiket_no}.db"
matching_policy_source="${collector_directory}/src/matcher.rs"

if [ -d "${shinagaki_input}" ]; then
    shinagaki_source="${shinagaki_input}/selected-posts.json"
else
    shinagaki_source="${shinagaki_input}"
fi
ocr_source=${3:-"$(dirname -- "${shinagaki_source}")/enrichment.json"}

if [ ! -f "${catalog_source}" ]; then
    echo "Missing authoritative catalog used to validate crawl enrichment: ${catalog_source}" >&2
    exit 1
fi

if [ ! -f "${shinagaki_source}" ]; then
    echo "Missing crawl enrichment: ${shinagaki_source}" >&2
    exit 1
fi

if [ ! -f "${ocr_source}" ]; then
    echo "Missing OCR enrichment archive: ${ocr_source}" >&2
    exit 1
fi

if [ ! -f "${matching_policy_source}" ]; then
    echo "Missing collector matching-policy source: ${matching_policy_source}" >&2
    exit 1
fi

expected_matching_policy_id=$(sed -n 's/^pub const MATCHING_POLICY_ID: &str = "\([^"]*\)";$/\1/p' "${matching_policy_source}")
if [ -z "${expected_matching_policy_id}" ]; then
    echo "Could not resolve the collector matching policy from: ${matching_policy_source}" >&2
    exit 1
fi

if ! command -v sqlite3 >/dev/null 2>&1; then
    echo "Missing required command: sqlite3" >&2
    exit 1
fi

catalog_digest_output=$(shasum -a 256 "${catalog_source}")
catalog_source_digest=${catalog_digest_output%% *}
catalog_integrity=$(sqlite3 "${catalog_source}" "PRAGMA integrity_check;")
if [ "${catalog_integrity}" != "ok" ]; then
    echo "Authoritative catalog failed SQLite integrity_check: ${catalog_integrity}" >&2
    exit 1
fi

mkdir -p "${destination}"
staging_directory=$(mktemp -d "${destination}/.prepare-crawl-enrichment.XXXXXX")
cleanup() {
    if [ -n "${staging_directory:-}" ] && [ -d "${staging_directory}" ]; then
        rm -rf "${staging_directory}"
    fi
}
trap cleanup 0
trap 'exit 1' 1 2 3 15

staged_enrichment="${staging_directory}/crawl-c${comiket_no}-shinagaki.json"
staged_stripped="${staging_directory}/crawl-c${comiket_no}-shinagaki.stripped.json"
staged_ocr_search="${staging_directory}/crawl-c${comiket_no}-ocr-search.json"
cp "${shinagaki_source}" "${staged_enrichment}"
jq -c --slurpfile selected "${shinagaki_source}" '
    ($selected[0] | INDEX(.tweet_id)) as $selected_post_ids |
    {
        schema_version: 1,
        minimum_confidence: 0.80,
        posts: (
            reduce .posts[] as $post ({};
                (
                    $post.ocr // [] |
                    [
                        .[].lines[]? |
                        select(
                            (.confidence | type == "number") and
                            .confidence >= 0.80 and
                            (.rawText | type == "string" and length > 0)
                        ) |
                        .rawText
                    ] |
                    unique |
                    join("\n")
                ) as $text |
                if $selected_post_ids[$post.tweetId] != null and ($text | length) > 0 then
                    .[$post.tweetId] = $text
                else
                    .
                end
            )
        )
    }
' "${ocr_source}" >"${staged_ocr_search}"
chmod 0644 "${staged_enrichment}"
chmod 0644 "${staged_ocr_search}"

if [ ! -s "${staged_enrichment}" ]; then
    echo "Crawl enrichment is empty: ${shinagaki_source}" >&2
    exit 1
fi

if ! jq -e \
    --argjson comiket_no "${comiket_no}" \
    --arg catalog_digest "${catalog_source_digest}" \
    --arg matching_policy_id "${expected_matching_policy_id}" '
    def is_integer: type == "number" and . == floor;
    def reportable_attendance:
        ((.attendance.status // "unknown") != "unknown") and
        ((.attendance.confidence // "unmatched") | IN("high", "medium"));
    def valid_circle($catalog_digest; $comiket_no):
        . as $circle |
        ($circle.comiket_no | is_integer and . == $comiket_no) and
        ($circle.circle_id | is_integer) and
        ($circle.wc_id | is_integer) and
        any($circle.provenance[]?;
            .sourceId == "circlems_webcatalog" and
            .payloadSha256 == $catalog_digest and
            (.recordId |
                type == "string" and
                (
                    . == (($comiket_no | tostring) + ":" + ($circle.circle_id | tostring)) or
                    startswith(($comiket_no | tostring) + ":" + ($circle.circle_id | tostring) + ":")
                )
            ) and
            (.fields | type == "array" and length > 0)
        );

    type == "array" and length > 0 and
    all(.[];
        (.tweet_id | type == "string" and length > 0) and
        (.matching_policy_id == $matching_policy_id) and
        (
            .providerRelationships as $relationships |
            ($relationships | type == "object") and
            $relationships.decision == "eligible" and
            $relationships.metadataComplete == true and
            (($relationships | has("retweetedPostId")) | not) and
            (
                if (($relationships | has("quotedPostId")) or
                    ($relationships | has("quotedAuthorId"))) then
                    ($relationships.quotedPostId | type == "string" and length > 0) and
                    ($relationships.quotedAuthorId | type == "string" and length > 0) and
                    ($relationships.authorId | type == "string" and length > 0) and
                    $relationships.authorId == $relationships.quotedAuthorId
                else
                    (($relationships | has("quotedPostId")) | not) and
                    (($relationships | has("quotedAuthorId")) | not)
                end
            )
        ) and
        (
            [.post_reasons[]?] |
            all(.[];
                . != "native_retweet" and
                . != "cross_author_quote" and
                . != "unverifiable_quote_author"
            )
        ) and
        (
            (
                .post_confidence == "high" and
                .placement_confidence == "high" and
                (.media | type == "array" and length > 0) and
                (.matched_circles | type == "array" and length > 0) and
                ([.matched_circles[].score] | min) == ([.matched_circles[].score] | max)
            ) or
            (
                .post_confidence == "low" and
                reportable_attendance and
                (.matched_circles | type == "array" and length == 0)
            )
        ) and
        any(.provenance[]?;
            (.sourceId | type == "string" and length > 0) and
            (.sourceKind | type == "string" and length > 0) and
            ((.payloadSha256 // "") | test("^[0-9a-f]{64}$")) and
            ((.observationKey // "") | test("^[0-9a-f]{64}$"))
        ) and
        (.matched_circles | type == "array") and
        all(.matched_circles[]; valid_circle($catalog_digest; $comiket_no)) and
        (.attendance_targets | type == "array") and
        (
            if reportable_attendance then
                (.attendance_targets | length > 0)
            else
                (.attendance_targets | length == 0)
            end
        ) and
        all(.attendance_targets[]; valid_circle($catalog_digest; $comiket_no))
    )
' "${staged_enrichment}" >/dev/null; then
    echo "Crawl enrichment is missing publishable confidence, complete post, or authoritative Circle.ms provenance." >&2
    exit 1
fi

duplicate_wcid_ownership_count=$(
    sqlite3 -bail "${catalog_source}" '
        SELECT COUNT(*)
        FROM (
            SELECT comiketNo, WCId
            FROM ComiketCircleExtend
            GROUP BY comiketNo, WCId
            HAVING COUNT(*) > 1
        );
    '
)
if [ "${duplicate_wcid_ownership_count}" -ne 0 ]; then
    echo "Authoritative catalog contains ${duplicate_wcid_ownership_count} duplicate (comiketNo, WCId) ownership pair(s)." >&2
    exit 1
fi

expected_circles="${staging_directory}/expected-circles.tsv"
jq -r '.[] | (.matched_circles + .attendance_targets)[] | [.comiket_no, .circle_id, .wc_id] | @tsv' \
    "${staged_enrichment}" >"${expected_circles}"
if [ ! -s "${expected_circles}" ]; then
    echo "Crawl enrichment did not contain any matched Circle.ms circles." >&2
    exit 1
fi

unresolved_circle_count=$(
    sqlite3 -bail "${catalog_source}" <<SQL
CREATE TEMP TABLE expected_circles (
    comiket_no INTEGER NOT NULL,
    circle_id INTEGER NOT NULL,
    wc_id INTEGER NOT NULL
);
.mode tabs
.import "${expected_circles}" expected_circles
SELECT COUNT(*)
FROM expected_circles AS expected
WHERE (
    SELECT COUNT(*)
    FROM ComiketCircleExtend AS circle
    WHERE circle.comiketNo = expected.comiket_no
      AND circle.id = expected.circle_id
      AND circle.WCId = expected.wc_id
) != 1;
SQL
)
if [ "${unresolved_circle_count}" -ne 0 ]; then
    echo "Crawl enrichment contains ${unresolved_circle_count} matched circle(s) without exactly one authoritative ComiketCircleExtend row matching comiket_no, circle_id, and wc_id." >&2
    exit 1
fi

jq -c '
    map(
        del(.provenance, .providerRelationships, .enrichment) |
        if has("matched_circles") then .matched_circles |= map(del(.provenance)) else . end |
        if has("attendance_targets") then .attendance_targets |= map(del(.provenance)) else . end |
        if (.attendance | type) == "object" then .attendance |= del(.provenance) else . end
    )
' "${staged_enrichment}" >"${staged_stripped}"

assert_no_provenance "${staged_stripped}"
assert_no_provenance "${staged_ocr_search}"

compress_xz <"${staged_stripped}" >"${staged_enrichment}.xz"
compress_xz <"${staged_ocr_search}" >"${staged_ocr_search}.xz"
chmod 0644 "${staged_enrichment}.xz" "${staged_ocr_search}.xz"
rm -f "${destination}/crawl-c${comiket_no}-shinagaki.json" "${destination}/crawl-c${comiket_no}-ocr-search.json"
mv -f "${staged_enrichment}.xz" "${destination}/crawl-c${comiket_no}-shinagaki.json.xz"
mv -f "${staged_ocr_search}.xz" "${destination}/crawl-c${comiket_no}-ocr-search.json.xz"
rm -f "${expected_circles}" "${staged_enrichment}" "${staged_stripped}" "${staged_ocr_search}"
rmdir "${staging_directory}"
staging_directory=
echo "Prepared C${comiket_no} crawl enrichment in ${destination}"
