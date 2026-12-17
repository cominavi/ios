"""Tests for the map data checks. Standard library only; `Scripts/check` runs

    python3 -m unittest discover -s Tools/MapPreview/tests
"""

from __future__ import annotations

import copy
import io
import json
import math as mathlib
import sqlite3
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import check  # noqa: E402
import checks  # noqa: E402
import make_styles  # noqa: E402
import mapdata  # noqa: E402
import serve  # noqa: E402


def load(path: Path) -> dict:
    return mapdata.load_json(path)


def feature(document: dict, feature_id: str) -> dict:
    return next(f for f in document["features"] if f["properties"]["id"] == feature_id)


def messages(problems: list[checks.Problem], severity: str = "error") -> list[str]:
    return [f"{p.where}: {p.message}" for p in problems if p.severity == severity]


def join_by_partition(base: dict[str, Any]) -> list[dict[str, Any]]:
    """Add hall.w2 east of the fixture's hall.w1, with a partition between them."""
    by_id = {f["properties"]["id"]: f for f in base["features"]}
    first, wall = by_id["hall.w1"], by_id["wall.w1-1"]
    ring = first["geometry"]["coordinates"][0]
    (west, south), (east, north) = ring[0], ring[2]
    width = east - west
    second = copy.deepcopy(first)
    second["properties"].update(id="hall.w2", hall="W2")
    second["geometry"]["coordinates"] = [[[round(x + width, 7), y] for x, y in ring]]
    far = round(east + width, 7)
    second_wall = copy.deepcopy(wall)
    second_wall["properties"].update(id="wall.w2-1", hall="hall.w2")
    second_wall["geometry"]["coordinates"] = [[east, south], [far, south], [far, north], [east, north]]
    wall["geometry"]["coordinates"] = [[east, north], [west, north], [west, south], [east, south]]
    partition = copy.deepcopy(wall)
    del partition["properties"]["hall"]
    partition["properties"].update({"id": "partition.w1-w2", "class": "partition", "halls": ["hall.w1", "hall.w2"], "coveredOn": []})
    partition["geometry"]["coordinates"] = [[east, south], [east, north]]
    # check_basemap wants each hall's corners as the ring gives them.
    second["geometry"]["coordinates"][0] = [[east, south], [far, south], [far, north], [east, north], [east, south]]
    base["features"] += [second, second_wall, partition]
    return [first, second]


class BaseMapTests(unittest.TestCase):
    def setUp(self) -> None:
        self.base = load(mapdata.FIXTURE_BASE_MAP)

    def test_fixture_is_valid(self) -> None:
        self.assertEqual(messages(checks.check_basemap(self.base)), [])

    def test_hall_without_its_walls_fails(self) -> None:
        wall = next(f for f in self.base["features"] if f["properties"]["id"] == "wall.w1-1")
        del wall["geometry"]["coordinates"][-1]
        self.assertEqual(messages(checks.check_basemap(self.base)), ["hall.w1: its walls and partitions are not its outline"])

    def test_partition_draws_the_edge_of_both_halls(self) -> None:
        halls = join_by_partition(self.base)
        self.assertEqual([m for m in messages(checks.check_basemap(self.base)) if "outline" in m], [])
        # The same edge as a wall too would draw a wall over an open partition.
        wall = next(f for f in self.base["features"] if f["properties"]["id"] == "wall.w1-1")
        wall["geometry"]["coordinates"] = halls[0]["geometry"]["coordinates"][0]
        self.assertIn("hall.w1: its walls and partitions are not its outline", messages(checks.check_basemap(self.base)))

    def test_hall_with_a_sheared_corner_fails(self) -> None:
        # Move the NE corner 3 m east: the hall becomes a parallelogram-like
        # quadrilateral, and its corners are about 0.16° and 2.3° off square.
        ring = feature(self.base, "hall.w1")["geometry"]["coordinates"][0]
        frame = mapdata.LocalFrame(*ring[2])
        ring[2] = list(frame.to_degrees(3.0, 0.0))
        errors = messages(checks.check_basemap(self.base))
        self.assertTrue(any(e.startswith("hall.w1: corner") and "not square" in e for e in errors), errors)

    def test_small_corner_error_passes(self) -> None:
        # 0.1 m over a 122 m wall is about 0.05°, inside the 0.3° tolerance.
        ring = feature(self.base, "hall.w1")["geometry"]["coordinates"][0]
        frame = mapdata.LocalFrame(*ring[2])
        ring[2] = list(frame.to_degrees(0.1, 0.0))
        self.assertFalse(any("not square" in e for e in messages(checks.check_basemap(self.base))))

    def test_hall_with_a_diagonal_wall_is_an_exception(self) -> None:
        hall = feature(self.base, "hall.w1")
        hall["properties"]["id"] = "hall.e7"
        ring = hall["geometry"]["coordinates"][0]
        ring[2] = [ring[2][0] + 0.0002, ring[2][1]]
        self.assertFalse(any("not square" in e for e in messages(checks.check_basemap(self.base))))

    def test_corner_angles_of_a_rectangle(self) -> None:
        ring = feature(self.base, "hall.w1")["geometry"]["coordinates"][0]
        for angle in checks.corner_angles(ring):
            self.assertAlmostEqual(min(abs(angle - 90), abs(angle - 270)), 0.0, places=6)

    def test_doorway_away_from_its_hall_fails(self) -> None:
        feature(self.base, "doorway.w1-atrium-1")["geometry"]["coordinates"] = [139.7951, 35.6288]
        self.assertIn("doorway.w1-atrium-1: is 9.0 m from 'hall.w1', which it connects",
                      messages(checks.check_basemap(self.base)))

    def test_hall_without_doorway_is_not_reached(self) -> None:
        self.base["features"] = [f for f in self.base["features"] if f["properties"]["id"] != "doorway.w1-atrium-1"]
        warnings = messages(checks.check_basemap(self.base), "warning")
        self.assertTrue(any("not reached from the main network" in w and "hall.w1 (1F)" in w for w in warnings), warnings)

    def test_doorway_joins_hall_and_walkway(self) -> None:
        warnings = messages(checks.check_basemap(self.base), "warning")
        self.assertFalse(any("hall.w1 (1F)" in w for w in warnings), warnings)

    def test_way_up_joins_levels(self) -> None:
        # The plaza stairs stand on nothing; put them on the plaza (2F) and the atrium (1F).
        for f in self.base["features"]:
            if f["properties"]["id"] == "walkway.entrance-plaza":
                f["geometry"]["coordinates"] = [[[139.7945, 35.6286], [139.7955, 35.6286], [139.7955, 35.6292],
                                                  [139.7945, 35.6292], [139.7945, 35.6286]]]
        feature(self.base, "vertical.plaza-stairs-1")["geometry"]["coordinates"] = [139.7952, 35.6289]
        warnings = messages(checks.check_basemap(self.base), "warning")
        self.assertFalse(any("walkway.entrance-plaza (2F)" in w for w in warnings), warnings)

    def test_way_up_with_one_landing_does_not_join_its_floor(self) -> None:
        self.base["features"] = [f for f in self.base["features"] if f["properties"]["id"] != "doorway.w1-atrium-1"]
        feature(self.base, "vertical.plaza-stairs-1")["geometry"]["coordinates"] = [139.795, 35.6288]
        warnings = messages(checks.check_basemap(self.base), "warning")
        self.assertTrue(any("not reached from the main network" in w and "hall.w1 (1F)" in w for w in warnings), warnings)

    def test_landings_join_levels_where_the_point_does_not(self) -> None:
        # The plaza (2F) moves next to the atrium (1F), about 45 m west of it. The
        # point stays far from both; each floor's landing is on its own floor only.
        for f in self.base["features"]:
            if f["properties"]["id"] == "walkway.entrance-plaza":
                f["geometry"]["coordinates"] = [[[139.794, 35.6286], [139.7945, 35.6286], [139.7945, 35.6292],
                                                  [139.794, 35.6292], [139.794, 35.6286]]]
        stairs = feature(self.base, "vertical.plaza-stairs-1")
        stairs["geometry"]["coordinates"] = [139.7931, 35.6299]
        stairs["properties"]["landings"] = {"1": [139.7953, 35.6289], "2": [139.7942, 35.6289]}
        warnings = messages(checks.check_basemap(self.base), "warning")
        self.assertFalse(any("vertical.plaza-stairs-1" in w for w in warnings), warnings)
        self.assertFalse(any("walkway.entrance-plaza (2F)" in w for w in warnings), warnings)
        # Swapped, neither landing stands on its floor.
        stairs["properties"]["landings"] = {"1": [139.7942, 35.6289], "2": [139.7953, 35.6289]}
        warnings = messages(checks.check_basemap(self.base), "warning")
        self.assertIn("vertical.plaza-stairs-1: has no walkway or hall within 5 m on level 1", warnings)
        self.assertIn("vertical.plaza-stairs-1: has no walkway or hall within 5 m on level 2", warnings)

    def test_landing_key_matches_a_decimal_level(self) -> None:
        stairs = feature(self.base, "vertical.plaza-stairs-1")
        stairs["properties"]["levels"] = [1.0, 2.0]
        stairs["properties"]["landings"] = {"1": [139.7952, 35.6289]}
        problems = checks.check_basemap(self.base)
        self.assertFalse(any("plaza-stairs-1" in e for e in messages(problems)))
        # The landing in the atrium is used on level 1.0: no warning for level 1.
        self.assertFalse(any("plaza-stairs-1" in w and "level 1" in w for w in messages(problems, "warning")),
                         messages(problems, "warning"))

    def test_landing_on_a_level_the_way_up_lacks_fails(self) -> None:
        feature(self.base, "vertical.plaza-stairs-1")["properties"]["landings"] = {"4": [139.7952, 35.6289]}
        self.assertIn("vertical.plaza-stairs-1: has landings on level ['4'], which are not in its levels",
                      messages(checks.check_basemap(self.base)))

    def test_landing_with_too_many_decimals_fails(self) -> None:
        feature(self.base, "vertical.plaza-stairs-1")["properties"]["landings"] = {"1": [139.79521234, 35.6289]}
        self.assertTrue(any("vertical.plaza-stairs-1: position" in e and "decimals" in e
                            for e in messages(checks.check_basemap(self.base))))

    def test_main_network_is_the_halls_not_the_largest(self) -> None:
        # A chain of street paths, more spaces than the halls' network, that joins nothing.
        template = feature(self.base, "walkway.entrance-plaza")
        for n in range(12):
            path = copy.deepcopy(template)
            path["geometry"] = {"type": "LineString",
                                "coordinates": [[139.80 + n * 0.0001, 35.64], [139.80 + (n + 1) * 0.0001, 35.64]]}
            path["properties"].update(id=f"walkway.path-{n}", kind="path", levels=[1])
            self.base["features"].append(path)
        warnings = messages(checks.check_basemap(self.base), "warning")
        self.assertTrue(any("not reached from the main network" in w and "walkway.path-0 (1F)" in w for w in warnings),
                        warnings)
        self.assertFalse(any("hall.w1 (1F)" in w for w in warnings), warnings)

    def test_doorway_on_a_level_its_target_lacks_fails(self) -> None:
        feature(self.base, "doorway.w1-atrium-1")["properties"]["levels"] = [1, 2]
        self.assertIn("doorway.w1-atrium-1: is on level [2], but 'hall.w1' is not", messages(checks.check_basemap(self.base)))

    def test_unknown_class_fails(self) -> None:
        feature(self.base, "facility.west-2f-toilet-1")["properties"]["class"] = "pharmacy"
        self.assertTrue(any("pharmacy" in m for m in messages(checks.check_basemap(self.base))))

    def test_unknown_facility_kind_fails(self) -> None:
        feature(self.base, "facility.west-2f-toilet-1")["properties"]["kind"] = "pharmacy"
        self.assertTrue(any("pharmacy" in m for m in messages(checks.check_basemap(self.base))))

    def test_level_three_fails(self) -> None:
        feature(self.base, "hall.w1")["properties"]["levels"] = [3]
        self.assertTrue(any(m.startswith("hall.w1 (properties.levels[0])") for m in messages(checks.check_basemap(self.base))))

    def test_duplicate_id_fails(self) -> None:
        copy_of_hall = copy.deepcopy(feature(self.base, "hall.w1"))
        self.base["features"].append(copy_of_hall)
        self.assertIn("hall.w1: id is used 2 times", messages(checks.check_basemap(self.base)))

    def test_doorway_to_missing_feature_fails(self) -> None:
        feature(self.base, "doorway.w1-atrium-1")["properties"]["connects"] = ["hall.w1", "walkway.nowhere"]
        self.assertIn(
            "doorway.w1-atrium-1: connects 'walkway.nowhere', which is not in the base map",
            messages(checks.check_basemap(self.base)),
        )

    def test_label_for_missing_feature_fails(self) -> None:
        feature(self.base, "label.hall-w1")["properties"]["labelFor"] = "hall.w9"
        self.assertIn("label.hall-w1: labelFor 'hall.w9' is not in the base map", messages(checks.check_basemap(self.base)))

    def test_clockwise_ring_fails(self) -> None:
        ring = feature(self.base, "hall.w1")["geometry"]["coordinates"][0]
        ring.reverse()
        self.assertTrue(any("clockwise" in m for m in messages(checks.check_basemap(self.base))))

    def test_open_ring_fails(self) -> None:
        feature(self.base, "hall.w1")["geometry"]["coordinates"][0].pop()
        self.assertIn("hall.w1: ring 0 is not closed", messages(checks.check_basemap(self.base)))

    def test_eight_decimals_fails(self) -> None:
        feature(self.base, "doorway.w1-atrium-1")["geometry"]["coordinates"] = [139.79510001, 35.6288]
        self.assertTrue(any("more than 7 decimals" in m for m in messages(checks.check_basemap(self.base))))

    def test_array_id_reports_the_schema_error(self) -> None:
        feature(self.base, "hall.w1")["properties"]["id"] = ["hall", "w1"]
        self.assertTrue(any("must be of type string" in m for m in messages(checks.check_basemap(self.base))))
        layer = load(mapdata.FIXTURE_EVENT_LAYER)
        # The event layer check reads the broken base map without crashing.
        self.assertIn(
            "hall-use.w1-day1: hall 'hall.w1' is not a hall in the base map",
            messages(checks.check_event_layer(layer, "event layer", self.base)),
        )

    def test_source_without_url_or_page_fails(self) -> None:
        feature(self.base, "hall.w1")["properties"]["source"] = {"kind": "official", "document": "Floor map"}
        self.assertTrue(any(m.startswith("hall.w1 (properties.source)") for m in messages(checks.check_basemap(self.base))))


class EventLayerTests(unittest.TestCase):
    def setUp(self) -> None:
        self.base = load(mapdata.FIXTURE_BASE_MAP)
        self.layer = load(mapdata.FIXTURE_EVENT_LAYER)

    def check(self) -> list[str]:
        return messages(checks.check_event_layer(self.layer, "event layer", self.base))

    def test_fixture_is_valid(self) -> None:
        self.assertEqual(self.check(), [])

    def test_entrance_inside_a_hall_fails(self) -> None:
        entrance = feature(self.layer, "entrance.west-main")
        entrance["properties"]["levels"] = [1]
        entrance["geometry"]["coordinates"] = [139.7946, 35.6288]
        self.assertTrue(any("entrance.west-main: is inside 'hall.w1' on level 1" in m for m in self.check()), self.check())

    def test_entrance_in_open_ground_warns(self) -> None:
        feature(self.layer, "entrance.west-main")["geometry"]["coordinates"] = [139.7990, 35.6330]
        layer_problems = checks.check_event_layer(self.layer, "event layer", self.base)
        self.assertEqual(messages(layer_problems), [])
        self.assertTrue(any("is in open ground on level 2" in m for m in messages(layer_problems, "warning")))

    def test_queue_area_in_a_hall_fails(self) -> None:
        feature(self.layer, "queue.am-day1")["geometry"]["coordinates"] = [
            [[139.7944, 35.6285], [139.7948, 35.6285], [139.7948, 35.6290], [139.7944, 35.6290], [139.7944, 35.6285]]
        ]
        self.assertTrue(any(m.startswith("queue.am-day1: reaches") and "'hall.w1' on level 1" in m for m in self.check()),
                        self.check())

    def test_queue_area_one_metre_over_a_hall_wall_passes(self) -> None:
        # Hall W1's east wall is at 139.795; 0.000005 degrees is about 0.45 m.
        feature(self.layer, "queue.am-day1")["geometry"]["coordinates"] = [
            [[139.794995, 35.6286], [139.7953, 35.6286], [139.7953, 35.6290], [139.794995, 35.6290], [139.794995, 35.6286]]
        ]
        self.assertEqual(self.check(), [])

    def test_route_vertex_in_a_hall_fails(self) -> None:
        feature(self.layer, "route.am-queue-to-west.1f")["geometry"]["coordinates"][1] = [139.7946, 35.6288]
        self.assertTrue(any("route.am-queue-to-west.1f: vertex 1 is" in m and "'hall.w1' on level 1" in m
                            for m in self.check()), self.check())

    def test_route_segment_through_a_hall_fails(self) -> None:
        # Both vertices are allowed (open ground, then the Atrium); the segment crosses W1.
        feature(self.layer, "route.am-queue-to-west.1f")["geometry"]["coordinates"] = [
            [139.7935, 35.6288], [139.7952, 35.6288]]
        self.assertTrue(any("route.am-queue-to-west.1f: the segment after vertex 0 is" in m and "'hall.w1'" in m
                            for m in self.check()), self.check())

    def test_queue_area_edge_into_a_hall_fails(self) -> None:
        # Corners outside W1; the east edge runs 1.45 m inside its west wall (139.7943).
        feature(self.layer, "queue.am-day1")["geometry"]["coordinates"] = [
            [[139.7930, 35.6280], [139.794316, 35.6280], [139.794316, 35.6297], [139.7930, 35.6297], [139.7930, 35.6280]]
        ]
        self.assertTrue(any(m.startswith("queue.am-day1: reaches") and "'hall.w1'" in m for m in self.check()), self.check())

    def test_queue_area_just_past_a_building_wall_passes(self) -> None:
        # Building West's west wall is at 139.7941; 0.000008 degrees is about 0.7 m.
        feature(self.layer, "queue.am-day1")["geometry"]["coordinates"] = [
            [[139.7930, 35.6285], [139.794108, 35.6285], [139.794108, 35.6290], [139.7930, 35.6290], [139.7930, 35.6285]]
        ]
        self.assertEqual(self.check(), [])

    def test_cosplay_area_in_a_hall_fails(self) -> None:
        feature(self.layer, "area.cosplay-plaza")["geometry"]["coordinates"] = [
            [[139.7944, 35.6285], [139.7948, 35.6285], [139.7948, 35.6290], [139.7944, 35.6290], [139.7944, 35.6285]]
        ]
        self.assertTrue(any(m.startswith("area.cosplay-plaza: reaches") and "'hall.w1' on level 1" in m
                            for m in self.check()), self.check())

    def test_closed_area_outside_the_buildings_fails(self) -> None:
        # Open ground west of Building West (139.7941), in the site: an indoor kind must be in a building.
        feature(self.layer, "area.closed-plaza-corner")["geometry"]["coordinates"] = [
            [[139.7930, 35.6286], [139.7934, 35.6286], [139.7934, 35.6290], [139.7930, 35.6290], [139.7930, 35.6286]]
        ]
        self.assertTrue(any(m.startswith("area.closed-plaza-corner: reaches") and "outside the halls, buildings and "
                            "walkways on level 2" in m for m in self.check()), self.check())

    def test_first_aid_area_outside_the_buildings_fails(self) -> None:
        # A first-aid room is an indoor kind: open ground west of Building West (139.7941) fails.
        feature(self.layer, "area.first-aid-west-2f")["geometry"]["coordinates"] = [
            [[139.7930, 35.6286], [139.7934, 35.6286], [139.7934, 35.6290], [139.7930, 35.6290], [139.7930, 35.6286]]
        ]
        self.assertTrue(any(m.startswith("area.first-aid-west-2f: reaches") and "outside the halls, buildings and "
                            "walkways on level 2" in m for m in self.check()), self.check())

    def test_closed_area_just_past_a_building_wall_passes(self) -> None:
        # Building West's west wall is at 139.7941; 0.000008 degrees is about 0.7 m.
        feature(self.layer, "area.closed-plaza-corner")["geometry"]["coordinates"] = [
            [[139.794092, 35.6286], [139.7945, 35.6286], [139.7945, 35.629], [139.794092, 35.629], [139.794092, 35.6286]]
        ]
        self.assertEqual(self.check(), [])

    def test_closed_area_on_a_walkway_passes(self) -> None:
        # The Entrance Plaza is a walkway outside Building West.
        feature(self.layer, "area.closed-plaza-corner")["geometry"]["coordinates"] = [
            [[139.7936, 35.6296], [139.7939, 35.6296], [139.7939, 35.6298], [139.7936, 35.6298], [139.7936, 35.6296]]
        ]
        self.assertEqual(self.check(), [])

    def test_changing_room_far_from_every_building_warns(self) -> None:
        area = feature(self.layer, "area.closed-plaza-corner")
        area["properties"]["kind"] = "changingRoom"
        area["geometry"]["coordinates"] = [
            [[139.8030, 35.6286], [139.8034, 35.6286], [139.8034, 35.6290], [139.8030, 35.6290], [139.8030, 35.6286]]
        ]
        layer_problems = checks.check_event_layer(self.layer, "event layer", self.base)
        self.assertEqual(messages(layer_problems), [])
        self.assertTrue(any(m.startswith("area.closed-plaza-corner: is") and "a building that the base map does not "
                            "draw" in m for m in messages(layer_problems, "warning")), messages(layer_problems, "warning"))

    def test_broken_base_map_skips_the_fit(self) -> None:
        del feature(self.base, "doorway.w1-atrium-1")["geometry"]["coordinates"]
        self.assertEqual(self.check(), [])

    def test_entrance_on_a_line_walkway_passes(self) -> None:
        feature(self.layer, "entrance.west-main")["geometry"]["coordinates"] = [139.793, 35.63]
        self.assertEqual(messages(checks.check_event_layer(self.layer, "event layer", self.base), "warning"), [])

    def test_feature_without_source_fails(self) -> None:
        del feature(self.layer, "entrance.west-main")["properties"]["source"]
        self.assertIn("entrance.west-main: has no source", self.check())

    def test_source_without_url_or_document_page_fails(self) -> None:
        feature(self.layer, "entrance.west-main")["properties"]["source"] = {"kind": "official", "note": "a poster"}
        self.assertIn("entrance.west-main: source needs a url, or a document and a page", self.check())

    def test_source_with_document_and_page_passes(self) -> None:
        feature(self.layer, "entrance.west-main")["properties"]["source"] = {
            "kind": "official",
            "document": "C109 Catalog",
            "page": 12,
        }
        self.assertEqual(self.check(), [])

    def test_unofficial_source_fails(self) -> None:
        feature(self.layer, "entrance.west-main")["properties"]["source"] = {
            "kind": "osm",
            "osm": "way/1",
            "url": "https://www.openstreetmap.org/way/1",
        }
        self.assertTrue(any(m.startswith("entrance.west-main (properties.source.kind)") for m in self.check()))

    def test_missing_checked_on_fails(self) -> None:
        del feature(self.layer, "queue.am-day1")["properties"]["checkedOn"]
        self.assertIn("queue.am-day1: has no checkedOn date", self.check())

    def test_ticket_without_source_fails(self) -> None:
        del self.layer["tickets"][0]["source"]
        self.assertIn("tickets[0] (am): has no source", self.check())

    def test_via_that_is_not_a_vertical_fails(self) -> None:
        feature(self.layer, "route.am-queue-to-west.1f")["properties"]["via"] = "doorway.w1-atrium-1"
        self.assertIn(
            "route.am-queue-to-west.1f: via 'doorway.w1-atrium-1' is not a vertical in the base map",
            self.check(),
        )

    def test_via_that_does_not_join_the_levels_fails(self) -> None:
        feature(self.layer, "route.am-queue-to-west.1f")["properties"]["via"] = "vertical.west-atrium-escalator-1"
        self.assertTrue(any("does not join levels [1, 2]" in m for m in self.check()))

    def test_route_that_misses_the_landing_of_its_via_fails(self) -> None:
        # The app draws "Stairs to 2F" at the landing: the route runs into it.
        stairs = feature(self.base, "vertical.plaza-stairs-1")["properties"]
        stairs["landings"] = {"1": [139.7931, 35.6299], "2": [139.7931, 35.6299]}
        self.assertFalse(any("from the landing" in m for m in self.check()))
        stairs["landings"]["2"] = [139.7932, 35.6299]
        self.assertIn(
            "route.am-queue-to-west.2f: starts 9.0 m from the landing of 'vertical.plaza-stairs-1' on level 2, "
            "where the map draws its floor-change mark",
            self.check(),
        )

    def test_continues_to_missing_route_fails(self) -> None:
        feature(self.layer, "route.am-queue-to-west.1f")["properties"]["continuesTo"] = "route.nowhere"
        self.assertIn("route.am-queue-to-west.1f: continuesTo 'route.nowhere' is not a route in this file", self.check())

    def test_hall_use_of_missing_hall_fails(self) -> None:
        feature(self.layer, "hall-use.w1-day1")["properties"]["hall"] = "hall.e9"
        self.assertIn("hall-use.w1-day1: hall 'hall.e9' is not a hall in the base map", self.check())

    def test_unknown_ticket_fails(self) -> None:
        feature(self.layer, "queue.am-day1")["properties"]["tickets"] = ["pm"]
        self.assertIn("queue.am-day1: ticket 'pm' is not in tickets", self.check())

    def test_window_that_ends_before_it_starts_fails(self) -> None:
        props = feature(self.layer, "area.ticket-exchange-rinkai")["properties"]
        props["from"] = "13:00"
        self.assertIn("area.ticket-exchange-rinkai: from 13:00 is not before until 12:30", self.check())


def offset(origin: list[float], east: float, north: float) -> list[float]:
    """A point `east` and `north` metres from `origin`, rounded to 7 decimals."""
    frame = mapdata.LocalFrame(origin[0], origin[1])
    lng, lat = frame.to_degrees(east, north)
    return [round(lng, 7), round(lat, 7)]


class RouteShapeTests(unittest.TestCase):
    """`checks.route_shape_problems`: duplicates, spikes and zigzags."""

    ORIGIN = [139.7915, 35.6305]

    def setUp(self) -> None:
        self.layer = load(mapdata.FIXTURE_EVENT_LAYER)
        self.base = load(mapdata.FIXTURE_BASE_MAP)

    def shape(self, *points: tuple[float, float]) -> list[str]:
        route = feature(self.layer, "route.am-queue-to-west.1f")
        route["geometry"]["coordinates"] = [offset(self.ORIGIN, e, n) for e, n in points]
        return messages(checks.route_shape_problems(self.layer, "event layer"))

    def test_a_clean_corner_passes(self) -> None:
        self.assertEqual(self.shape((0, 0), (40, 0), (40, 40)), [])

    def test_duplicate_vertex_fails(self) -> None:
        found = self.shape((0, 0), (40, 0), (40.1, 0.1), (40, 40))
        self.assertTrue(any("vertex 2 repeats vertex 1" in m for m in found), found)

    def test_spike_fails(self) -> None:
        # East 1.7 m, then back south-west: the start of the C109 r03 routes.
        found = self.shape((0, 0), (1.7, 0), (-30, -30))
        self.assertTrue(any("doubles back at vertex 1" in m for m in found), found)

    def test_sharp_turn_after_long_legs_passes(self) -> None:
        # A turn of 120° with long legs is a real corner, not a spike.
        self.assertEqual(self.shape((0, 0), (40, 0), (20, 35)), [])

    def test_u_turn_fails(self) -> None:
        found = self.shape((0, 0), (40, 0), (0, 5))
        self.assertTrue(any("doubles back at vertex 1: it turns 173°" in m for m in found), found)

    def test_zigzag_fails(self) -> None:
        found = self.shape((0, 0), (0, -20), (-8, -30), (0, -40), (-8, -50), (0, -60), (0, -90))
        self.assertTrue(any("zigzags from vertex" in m for m in found), found)

    def test_street_crossing_passes(self) -> None:
        # Along the sidewalk, across the street, along the other sidewalk.
        self.assertEqual(self.shape((0, 0), (50, 0), (50, -15), (100, -15)), [])

    def test_spike_at_the_stairs_fails(self) -> None:
        stairs = next(f for f in self.base["features"] if f["properties"]["id"] == "vertical.plaza-stairs-1")
        foot = stairs["geometry"]["coordinates"]
        stairs["properties"]["landings"] = {"1": foot, "2": offset(foot, 10, -10)}
        upper = feature(self.layer, "route.am-queue-to-west.2f")
        # From the top of the stairs (heading south-east) back north-east 5 m, then on.
        top = offset(foot, 10, -10)
        upper["geometry"]["coordinates"] = [top, offset(top, 3, 5), offset(top, 40, -40)]
        found = messages(checks.route_shape_problems(self.layer, "event layer", self.base))
        self.assertTrue(any("doubles back where 'vertical.plaza-stairs-1' meets" in m for m in found), found)
        self.assertTrue(any("route.am-queue-to-west.2f: doubles back at vertex 1" in m for m in found), found)

    def test_fixture_routes_are_clean(self) -> None:
        self.assertEqual(messages(checks.route_shape_problems(self.layer, "event layer", self.base)), [])


class SurroundingsTests(unittest.TestCase):
    """`checks.surroundings_problems` with a small made-up street map."""

    ORIGIN = (139.7915, 35.6305)

    def setUp(self) -> None:
        self.layer = load(mapdata.FIXTURE_EVENT_LAYER)
        self.base = load(mapdata.FIXTURE_BASE_MAP)
        frame = mapdata.LocalFrame(*self.ORIGIN)
        # A street running north-east (bearing 56°, as around Big Sight) 6 m
        # half-width, through the origin; a 20 m square building, turned the
        # same way, 60 m south-east of it.
        along = (mathlib.sin(mathlib.radians(56)), mathlib.cos(mathlib.radians(56)))
        across = (along[1], -along[0])
        street = [(-200 * along[0], -200 * along[1]), (200 * along[0], 200 * along[1])]
        corner = (60 * across[0], 60 * across[1])
        building = [corner,
                    (corner[0] + 20 * along[0], corner[1] + 20 * along[1]),
                    (corner[0] + 20 * along[0] + 20 * across[0], corner[1] + 20 * along[1] + 20 * across[1]),
                    (corner[0] + 20 * across[0], corner[1] + 20 * across[1]),
                    corner]
        edges = [(a, b, mathlib.degrees(mathlib.atan2(b[0] - a[0], b[1] - a[1])) % 180)
                 for line in (street, building) for a, b in zip(line, line[1:])]
        self.surroundings = checks.Surroundings(frame, [("tertiary (OSM way 1)", 6.0, street)],
                                                [("building (OSM way 2)", building)], edges)
        self.along, self.across = along, across

    def area(self, center: tuple[float, float], length: float, width: float, turned: bool = True) -> list[str]:
        """Put the fixture's queue area as a box around `center` (metres east,
        north of the origin), along the street, or along the axes."""
        a = self.along if turned else (0.0, 1.0)
        c = self.across if turned else (1.0, 0.0)
        corners = [(-length / 2, -width / 2), (length / 2, -width / 2), (length / 2, width / 2), (-length / 2, width / 2)]
        # Counter-clockwise in east/north: along, then across.
        ring = [offset(list(self.ORIGIN), center[0] + u * a[0] + v * c[0], center[1] + u * a[1] + v * c[1])
                for u, v in corners]
        if mapdata.signed_area(ring + [ring[0]]) < 0:
            ring.reverse()
        feature(self.layer, "queue.am-day1")["geometry"]["coordinates"] = [ring + [ring[0]]]
        found = checks.surroundings_problems(self.layer, "event layer", None, self.surroundings)
        return [m for m in messages(found, "warning") if m.startswith("queue.am-day1")]

    def beside_street(self, distance: float) -> tuple[float, float]:
        return (distance * self.across[0], distance * self.across[1])

    def test_area_on_the_sidewalk_passes(self) -> None:
        self.assertEqual(self.area(self.beside_street(15), 40, 8), [])

    def test_area_on_the_road_warns(self) -> None:
        found = self.area(self.beside_street(3), 40, 8)
        self.assertTrue(any("stands on the tertiary (OSM way 1)" in m for m in found), found)

    def test_area_in_a_building_warns(self) -> None:
        # The middle of the building: 70 m from the street, 10 m along it.
        middle = (70 * self.across[0] + 10 * self.along[0], 70 * self.across[1] + 10 * self.along[1])
        found = self.area(middle, 10, 10)
        self.assertTrue(any("into the building (OSM way 2)" in m for m in found), found)

    def test_area_around_a_whole_building_passes(self) -> None:
        # A 40 m box around the 20 m building: people stand around a kiosk.
        middle = (70 * self.across[0] + 10 * self.along[0], 70 * self.across[1] + 10 * self.along[1])
        found = self.area(middle, 40, 40)
        self.assertFalse(any("into the building" in m for m in found), found)

    def test_box_along_the_axes_warns(self) -> None:
        found = self.area(self.beside_street(20), 20, 10, turned=False)
        self.assertTrue(any("runs along a longitude or latitude line" in m for m in found), found)

    def test_edge_off_the_street_bearing_warns(self) -> None:
        # Turned 20° from the street: not on the axes, not along or across the street.
        self.along = (mathlib.sin(mathlib.radians(76)), mathlib.cos(mathlib.radians(76)))
        self.across = (self.along[1], -self.along[0])
        found = self.area((15 * mathlib.sin(mathlib.radians(146)), 15 * mathlib.cos(mathlib.radians(146))), 20, 8)
        self.assertTrue(any("off the lines of every street, wall and shore" in m for m in found), found)

    def test_osm_snapshot_loads(self) -> None:
        surroundings = checks.Surroundings.load()
        self.assertGreater(len(surroundings.roads), 100)
        self.assertGreater(len(surroundings.buildings), 100)


class StyleSizeTests(unittest.TestCase):
    SIZE = ["*", ["get", "size"], 2]

    def problems(self, name: str, value: object) -> list[str]:
        section = "layout" if name in ("text-size", "icon-size") else "paint"
        return messages(checks.style_size_problems({"layers": [{"id": "layer", section: {name: value}}]}, "style"))

    def test_fractional_stop_in_a_size_from_the_feature_fails(self) -> None:
        for name in ("text-size", "icon-size", "line-width", "circle-radius"):
            found = self.problems(name, ["interpolate", ["linear"], ["zoom"], 15, self.SIZE, 19.5, self.SIZE, 24, 30])
            self.assertEqual(len(found), 1, name)
            self.assertIn("19.5", found[0])
        self.assertEqual(len(self.problems("text-size", ["step", ["zoom"], self.SIZE, 16.5, 12])), 1)

    def test_whole_stops_pass(self) -> None:
        self.assertEqual(self.problems("text-size", ["interpolate", ["linear"], ["zoom"], 15, self.SIZE, 20.0, 12]), [])

    def test_fractional_stop_in_a_size_for_every_feature_passes(self) -> None:
        self.assertEqual(self.problems("line-width", ["interpolate", ["linear"], ["zoom"], 15.5, 1, 19, 3]), [])

    def test_bend_in_a_symbol_size_for_every_feature_fails(self) -> None:
        for name in ("text-size", "icon-size"):
            self.assertEqual(len(self.problems(name, ["interpolate", ["linear"], ["zoom"], 15, 8, 19.5, 20, 24, 20])), 1)
            self.assertEqual(self.problems(name, ["interpolate", ["linear"], ["zoom"], 16.5, 8, 18.5, 20]), [])

    def test_literal_data_is_not_an_expression(self) -> None:
        for data in (["step"], ["interpolate"], ["get"]):
            size = ["*", ["get", "size"], ["length", ["literal", data]]]
            self.assertEqual(self.problems("text-size", ["interpolate", ["linear"], ["zoom"], 15, size, 19, size]), [])

    def test_what_depends_on_the_feature(self) -> None:
        def width(value: object) -> object:
            return ["interpolate", ["linear"], ["zoom"], 15, value, 18.5, value, 20, value]

        inside = ["case", ["within", {"type": "Polygon", "coordinates": []}], 2, 1]
        self.assertEqual(len(self.problems("line-width", width(inside))), 1)
        self.assertEqual(self.problems("line-width", width(["get", "size", ["literal", {"size": 12}]])), [])

    def test_label_size_grows_with_the_map_to_zoom_19(self) -> None:
        for size in (make_styles.geo_text_size(), make_styles.geo_text_size(cap_points=22)):
            stops = size[3::2]
            self.assertEqual(stops, sorted(stops))
            self.assertTrue({15, 19, 20} <= set(stops), stops)
            self.assertEqual(size[-1], size[size.index(20) + 1])


class FitTests(unittest.TestCase):
    def test_fit_reproduces_the_fixture(self) -> None:
        hall = load(mapdata.FIXTURE_REGISTRATION)["halls"][0]
        points = hall["controlPoints"]
        fit = mapdata.fit_orthogonal([p["map"] for p in points], [p["lngLat"] for p in points])
        for point in points:
            stored = mapdata.apply_transform(hall["transform"], *point["map"])
            fitted = mapdata.apply_transform(fit["transform"], *point["map"])
            self.assertLess(mapdata.distance_meters(stored, fitted), 0.001)
        self.assertAlmostEqual(fit["rmsMeters"], hall["rmsMeters"], places=2)

    def test_exact_points_have_zero_residuals(self) -> None:
        transform = [4e-7, 1e-8, 139.794, -1e-8, -4e-7, 35.629]
        corners = [(0, 0), (1800, 0), (1800, 2680), (0, 2680), (900, 1340)]
        fit = mapdata.fit_affine(corners, [mapdata.apply_transform(transform, *c) for c in corners])
        self.assertLess(max(fit["residualsMeters"]), 1e-6)
        for got, want in zip(fit["transform"], transform):
            self.assertAlmostEqual(got, want, places=12)

    def test_moved_point_reports_its_residual_in_meters(self) -> None:
        transform = [4e-7, 0, 139.794, 0, -4e-7, 35.629]
        corners = [(0, 0), (1800, 0), (1800, 2680), (0, 2680)]
        lng_lats = [list(mapdata.apply_transform(transform, *c)) for c in corners]
        # Move one corner of a rectangle 2 m east. An affine fit of four
        # corners spreads the error evenly: each point is off by 2/4 m.
        frame = mapdata.LocalFrame(*lng_lats[0])
        lng_lats[0] = list(frame.to_degrees(2.0, 0.0))
        fit = mapdata.fit_affine(corners, lng_lats)
        for residual in fit["residualsMeters"]:
            self.assertAlmostEqual(residual, 0.5, places=3)
        self.assertAlmostEqual(fit["rmsMeters"], 0.5, places=3)

    def test_orthogonal_fit_recovers_a_transform_without_shear(self) -> None:
        # Turn 30°, 0.035 m per unit across and 0.038 m per unit down: the
        # fit returns it exactly, with the map's axes still square.
        frame = mapdata.LocalFrame(139.794, 35.629)
        t = mathlib.radians(30)
        def ground(x: float, y: float) -> tuple[float, float]:
            return frame.to_degrees(0.035 * x * mathlib.cos(t) + 0.038 * y * mathlib.sin(t),
                                    0.035 * x * mathlib.sin(t) - 0.038 * y * mathlib.cos(t))
        corners = [(0, 0), (1800, 0), (1800, 2680), (0, 2680)]
        fit = mapdata.fit_orthogonal(corners, [ground(*c) for c in corners])
        # LocalFrame is flat; two frames 50 m apart differ by well under 1 mm.
        self.assertLess(max(fit["residualsMeters"]), 1e-3)
        self.assertLess(mapdata.shear_degrees(fit["transform"]), 1e-3)
        self.assertLess(mapdata.distance_meters(mapdata.apply_transform(fit["transform"], 900, 1340), ground(900, 1340)), 1e-3)

    def test_orthogonal_fit_does_not_take_up_a_shear(self) -> None:
        # Corners read off a drawing with a 2° shear: the affine fit copies the
        # shear; the orthogonal fit keeps a right angle and reports residuals.
        frame = mapdata.LocalFrame(139.794, 35.629)
        k = mathlib.tan(mathlib.radians(2))
        corners = [(0, 0), (1800, 0), (1800, 2680), (0, 2680)]
        lng_lats = [frame.to_degrees(0.035 * x + k * 0.038 * y, -0.038 * y) for x, y in corners]
        self.assertAlmostEqual(mapdata.shear_degrees(mapdata.fit_affine(corners, lng_lats)["transform"]), 2.0, places=2)
        fit = mapdata.fit_orthogonal(corners, lng_lats)
        self.assertLess(mapdata.shear_degrees(fit["transform"]), 1e-3)
        self.assertGreater(fit["rmsMeters"], 0.5)

    def test_orthogonal_fit_refuses_collinear_points(self) -> None:
        with self.assertRaises(ValueError):
            mapdata.fit_orthogonal([(0, 0), (1, 1), (2, 2)], [(139.79, 35.63), (139.791, 35.631), (139.792, 35.632)])

    def test_collinear_points_are_refused(self) -> None:
        with self.assertRaises(ValueError):
            mapdata.fit_affine([(0, 0), (1, 1), (2, 2)], [(139.79, 35.63), (139.791, 35.631), (139.792, 35.632)])


class RegistrationTests(unittest.TestCase):
    def setUp(self) -> None:
        self.base = load(mapdata.FIXTURE_BASE_MAP)
        self.registration = load(mapdata.FIXTURE_REGISTRATION)

    def check(self) -> list[str]:
        return messages(checks.check_registration(self.registration, "registration", self.base))

    def test_fixture_is_valid(self) -> None:
        self.assertEqual(self.check(), [])

    def test_stale_residual_fails(self) -> None:
        self.registration["halls"][0]["controlPoints"][0]["residualMeters"] = 0.0
        self.assertTrue(any("stores residual 0.0 m" in m for m in self.check()))

    def test_transform_that_is_not_the_fit_fails(self) -> None:
        self.registration["halls"][0]["transform"][2] += 0.00001
        self.assertTrue(any("not the least-squares fit" in m for m in self.check()))

    def test_sheared_transform_fails(self) -> None:
        # Shear the stored matrix by about 1°: x stays, y leans east.
        transform = self.registration["halls"][0]["transform"]
        transform[1] += 0.0175 * transform[4] / mathlib.cos(mathlib.radians(transform[5]))
        errors = self.check()
        self.assertTrue(any("shears the map by 1.0" in m for m in errors), errors)

    def test_unknown_hall_fails(self) -> None:
        self.registration["halls"][0]["hall"] = "hall.w2"
        self.assertTrue(any("'hall.w2' is not a hall in the base map" in m for m in self.check()))

    def test_three_points_fail(self) -> None:
        self.registration["halls"][0]["controlPoints"].pop()
        self.assertTrue(any("at least 4 items" in m for m in self.check()))

    def test_region_with_three_points_is_valid(self) -> None:
        self.assertEqual(len(self.registration["halls"][0]["regions"][0]["controlPoints"]), 3)
        self.assertEqual(self.check(), [])

    def test_region_with_two_points_fails(self) -> None:
        self.registration["halls"][0]["regions"][0]["controlPoints"].pop()
        self.assertTrue(any("at least 3 items" in m for m in self.check()))

    def test_region_transform_that_is_not_the_fit_fails(self) -> None:
        self.registration["halls"][0]["regions"][0]["transform"][2] += 0.00001
        errors = self.check()
        self.assertTrue(any("region 1" in m and "not the least-squares fit" in m for m in errors), errors)

    def test_region_with_reversed_spaces_fails(self) -> None:
        self.registration["halls"][0]["regions"][0]["spaces"] = [73, 58]
        self.assertTrue(any("runs backwards" in m for m in self.check()))

    def test_region_without_blocks_fails(self) -> None:
        self.registration["halls"][0]["regions"][0]["blocks"] = []
        self.assertNotEqual(self.check(), [])


class RegionTests(unittest.TestCase):
    def setUp(self) -> None:
        self.hall = {
            "transform": [1, 0, 0, 0, 1, 0],
            "regions": [
                {"blocks": ["め"], "spaces": [58, 73], "transform": [2, 0, 0, 0, 2, 0]},
                {"blocks": ["め", "あ"], "transform": [3, 0, 0, 0, 3, 0]},
            ],
        }

    def test_first_matching_region_wins(self) -> None:
        self.assertEqual(mapdata.table_transform(self.hall, "め", 60)[0], 2)
        self.assertEqual(mapdata.table_transform(self.hall, "め", 74)[0], 3)
        self.assertEqual(mapdata.table_transform(self.hall, "あ", 60)[0], 3)

    def test_other_blocks_use_the_hall_transform(self) -> None:
        self.assertEqual(mapdata.table_transform(self.hall, "ふ", 60)[0], 1)
        self.assertEqual(mapdata.table_transform({"transform": [1, 0, 0, 0, 1, 0]}, "め", 1)[0], 1)

    def test_a_save_refits_a_region(self) -> None:
        region = load(mapdata.FIXTURE_REGISTRATION)["halls"][0]["regions"][0]
        fitted = serve._fitted(region)
        self.assertEqual(len(fitted["controlPoints"]), 3)
        for a, b in zip(fitted["transform"], region["transform"]):
            self.assertAlmostEqual(a, b, places=9)


def make_catalog(path: Path, tables: list[tuple[int, int]], comiket_no: int = 108) -> None:
    """A tiny Circle.ms main database: one map, the hall 西１ (areaId 9), block ア."""
    connection = sqlite3.connect(path)
    connection.executescript(
        """
        CREATE TABLE ComiketInfoWC (comiketNo INTEGER, mapSizeW INTEGER, mapSizeH INTEGER,
                                    map2SizeW INTEGER, map2SizeH INTEGER);
        CREATE TABLE ComiketMapWC (id INTEGER, name TEXT, filename TEXT, w INTEGER, h INTEGER,
                                   w2 INTEGER, h2 INTEGER, rotate INTEGER);
        CREATE TABLE ComiketAreaWC (id INTEGER, name TEXT, mapId INTEGER, x INTEGER, y INTEGER,
                                    w INTEGER, h INTEGER, x2 INTEGER, y2 INTEGER, w2 INTEGER,
                                    h2 INTEGER, allFilename TEXT);
        CREATE TABLE ComiketBlockWC (id INTEGER, name TEXT, areaId INTEGER);
        CREATE TABLE ComiketLayoutWC (blockId INTEGER, spaceNo INTEGER, xpos2 INTEGER, ypos2 INTEGER,
                                      layout INTEGER, mapId INTEGER, hallId INTEGER);
        """
    )
    connection.execute("INSERT INTO ComiketInfoWC VALUES (?, 20, 20, 40, 40)", (comiket_no,))
    connection.execute("INSERT INTO ComiketMapWC VALUES (3, '西12', 'W12', 1800, 1340, 3600, 2680, 0)")
    connection.execute("INSERT INTO ComiketAreaWC VALUES (9, '西１', 3, 0, 0, 900, 1340, 0, 0, 1800, 2680, 'W1')")
    connection.execute("INSERT INTO ComiketAreaWC VALUES (10, '西１壁', 3, 0, 0, 0, 0, 0, 0, 0, 0, '')")
    connection.execute("INSERT INTO ComiketBlockWC VALUES (1, 'ア', 9)")
    connection.executemany(
        "INSERT INTO ComiketLayoutWC VALUES (1, ?, ?, ?, 1, 3, 9)",
        [(index + 1, x, y) for index, (x, y) in enumerate(tables)],
    )
    connection.commit()
    connection.close()


class ReuseTests(unittest.TestCase):
    """`build_registration.py --like`: an earlier event's points apply only to the same layout."""

    def setUp(self) -> None:
        sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "MapData" / "basemap"))
        import build_registration

        self.build = build_registration
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.path = Path(self.directory.name) / "main.sqlite"
        make_catalog(self.path, [(100, 100)], comiket_no=109)

    def add(self, sql: str, *rows: tuple) -> None:
        connection = sqlite3.connect(self.path)
        connection.executemany(sql, rows or [()])
        connection.commit()
        connection.close()

    def test_the_same_layout_matches(self) -> None:
        self.assertEqual(self.build.layout_differences(mapdata.open_catalog(self.path), 108), [])

    def test_a_map_drawn_at_another_size_differs(self) -> None:
        self.add("UPDATE ComiketMapWC SET h2 = 2560")
        differences = self.build.layout_differences(mapdata.open_catalog(self.path), 108)
        self.assertTrue(any(d.startswith("map W12 is (3600, 2560, 0)") for d in differences), differences)

    def test_the_blocks_across_a_partition_come_with_the_points(self) -> None:
        path = Path(self.directory.name) / "c110.sqlite"
        make_catalog(path, [(100, 100)], comiket_no=110)
        with sqlite3.connect(path) as connection:
            connection.execute("ALTER TABLE ComiketAreaWC ADD COLUMN comiketNo INTEGER DEFAULT 110")
        with mock.patch.dict(self.build.REGIONS, {108: {}}), mock.patch.dict(
            self.build.ACROSS_PARTITION, {108: {"W1": [("ア", "W2", "open partition")]}}
        ):
            registration, _ = self.build.build(110, path, like=108)
        self.assertEqual(
            registration["halls"][0]["acrossPartition"],
            [{"blocks": ["ア"], "hall": "hall.w2", "note": "open partition"}],
        )

    def test_a_region_block_in_another_hall_does_not_count(self) -> None:
        # Block ふ has tables in 西２ only; a 西１ region that names it is missing them.
        self.add("INSERT INTO ComiketAreaWC VALUES (?, ?, 3, 900, 0, 900, 1340, 1800, 0, 1800, 2680, 'W2')", (8, "西２"))
        self.add("INSERT INTO ComiketBlockWC VALUES (?, ?, 8)", (2, "ふ"))
        self.add("INSERT INTO ComiketLayoutWC VALUES (2, ?, ?, 100, 1, 3, 8)", (1, 2000), (2, 2100))
        catalog = mapdata.open_catalog(self.path)
        self.assertEqual(self.build.missing_region_tables(catalog, "W1", [{"blocks": ["ふ"]}]), ["W1: block ふ"])
        self.assertEqual(self.build.missing_region_tables(catalog, "W2", [{"blocks": ["ふ"], "spaces": [1, 2]}]), [])
        self.assertEqual(self.build.missing_region_tables(catalog, "W2", [{"blocks": ["ふ"], "spaces": [1, 3]}]),
                         ["W2: ふ01-03"])


class TableTests(unittest.TestCase):
    """The acceptance criterion: the check fails when a table lies outside its hall."""

    def setUp(self) -> None:
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.base = load(mapdata.FIXTURE_BASE_MAP)
        self.registration = load(mapdata.FIXTURE_REGISTRATION)
        self.path = Path(self.directory.name) / "main.sqlite"

    def run_check(self, tables: list[tuple[int, int]]) -> list[checks.Problem]:
        make_catalog(self.path, tables)
        self.registration["catalogSha256"] = mapdata.sha256_file(self.path)
        return checks.check_tables(self.registration, self.base, mapdata.open_catalog(self.path))

    def test_tables_inside_the_hall_pass(self) -> None:
        self.assertEqual(self.run_check([(100, 100), (1600, 2400), (800, 1300)]), [])

    def test_table_outside_the_hall_fails(self) -> None:
        # x = 2000 is past the hall's east wall (1800 units, about 63 m wide).
        problems = self.run_check([(100, 100), (2000, 100)])
        errors = messages(problems)
        self.assertEqual(len(errors), 1)
        self.assertRegex(errors[0], r"^西１ \(hall\.w1\): table ア02 lies \d+\.\d\d m outside the hall$")

    def _across_to(self, hall_id: str, shift: float = 0.0007, levels: tuple[int, ...] = (1,)) -> None:
        """A second hall `shift` degrees east of hall.w1 (0.0007: they share a
        wall), and block ア of 西１ allowed into it."""
        hall = copy.deepcopy(feature(self.base, "hall.w1"))
        hall["properties"].update(id=hall_id, hall="W2", levels=list(levels))
        hall["geometry"]["coordinates"] = [[[x + shift, y] for x, y in hall["geometry"]["coordinates"][0]]]
        self.base["features"].append(hall)
        self.registration["halls"][0]["acrossPartition"] = [{"blocks": ["ア"], "hall": hall_id, "note": "open partition"}]

    def test_listed_block_may_cross_the_open_partition(self) -> None:
        self._across_to("hall.w2")
        # One table across the wall (x 1800) and one past it.
        self.assertEqual(self.run_check([(100, 100), (1790, 100), (2000, 100)]), [])

    def test_unlisted_block_may_not_cross(self) -> None:
        self._across_to("hall.w2")
        self.registration["halls"][0]["acrossPartition"][0]["blocks"] = ["イ"]
        errors = messages(self.run_check([(100, 100), (2000, 100)]))
        self.assertTrue(any("ア02 lies" in e for e in errors), errors)

    def test_listed_block_outside_both_halls_fails(self) -> None:
        self._across_to("hall.w2")
        errors = messages(self.run_check([(2000, 100), (4000, 100)]))
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("table ア02 lies", errors[0])

    def test_crossing_needs_a_shared_partition(self) -> None:
        for shift, levels in ((0.0008, (1,)), (0.0007, (4,))):
            with self.subTest(shift=shift, levels=levels):
                self.base = load(mapdata.FIXTURE_BASE_MAP)
                self._across_to("hall.w2", shift, levels)
                self.path.unlink(missing_ok=True)
                errors = messages(self.run_check([(2000, 100)]))
                self.assertTrue(any("shares no partition" in e for e in errors), errors)
                self.assertTrue(any("ア01 lies" in e for e in errors), errors)

    def test_crossing_that_no_table_needs_fails(self) -> None:
        self._across_to("hall.w2")
        errors = messages(self.run_check([(100, 100)]))
        self.assertTrue(any("remove it from acrossPartition" in e for e in errors), errors)

    def _region_for_table_two(self) -> None:
        # Table ア02's region halves its map units, so x = 2000 lands at 1000.
        hall = self.registration["halls"][0]
        points = [dict(p, map=[p["map"][0] * 2, p["map"][1] * 2]) for p in hall["controlPoints"][:3]]
        fit = mapdata.fit_orthogonal([p["map"] for p in points], [p["lngLat"] for p in points])
        hall["regions"] = [
            {"blocks": ["ア"], "spaces": [2, 2], "controlPoints": points, "transform": fit["transform"], "rmsMeters": 0.0}
        ]

    def test_table_inside_by_its_region_passes(self) -> None:
        self._region_for_table_two()
        self.assertEqual(messages(self.run_check([(100, 100), (2000, 100)])), [])

    def test_region_does_not_move_other_tables(self) -> None:
        self._region_for_table_two()
        errors = messages(self.run_check([(100, 100), (1000, 100), (2000, 100)]))
        self.assertEqual(len(errors), 1)
        self.assertIn("ア03", errors[0])

    def test_region_with_no_tables_warns(self) -> None:
        self.registration["halls"][0]["regions"][0]["blocks"] = ["ン"]
        problems = self.run_check([(100, 100)])
        self.assertTrue(any("holds none" in m for m in messages(problems, "warning")))

    def test_table_past_the_wall_by_a_few_units_fails(self) -> None:
        # The table's east edge at 1810 is 10 units (about 35 cm) past the wall.
        self.assertEqual(len(messages(self.run_check([(1770, 100)]))), 1)

    def test_overlapping_tables_fail(self) -> None:
        # ア02 starts halfway across ア01 (20 of its 40 units, about 70 cm).
        errors = messages(self.run_check([(100, 100), (120, 100)]))
        self.assertEqual(len(errors), 1)
        self.assertRegex(errors[0], r"^西１ \(hall\.w1\): tables ア01 and ア02 overlap by 0\.\d\d m$")

    def test_tables_that_share_an_edge_pass(self) -> None:
        self.assertEqual(messages(self.run_check([(100, 100), (140, 100), (100, 140)])), [])

    def test_region_that_moves_a_table_onto_another_fails(self) -> None:
        # The region halves ア02's units: (2000, 100) lands at (1000, 50), onto ア03.
        self._region_for_table_two()
        errors = messages(self.run_check([(100, 100), (2000, 100), (1005, 50)]))
        self.assertEqual(len(errors), 1)
        self.assertIn("tables ア02 and ア03 overlap", errors[0])

    def test_other_catalog_warns(self) -> None:
        make_catalog(self.path, [(100, 100)])
        problems = checks.check_tables(self.registration | {"catalogSha256": "0" * 64}, self.base, mapdata.open_catalog(self.path))
        self.assertEqual(messages(problems), [])
        self.assertTrue(any("differs" in m for m in messages(problems, "warning")))

    def test_other_comiket_fails(self) -> None:
        make_catalog(self.path, [(100, 100)], comiket_no=109)
        problems = checks.check_tables(self.registration, self.base, mapdata.open_catalog(self.path))
        self.assertTrue(any("the catalog is C109" in m for m in messages(problems)))

    def test_hall_without_registration_warns(self) -> None:
        make_catalog(self.path, [(100, 100)])
        self.registration["halls"][0]["areaId"] = 99  # registers some other hall, not 西１
        problems = checks.check_tables(self.registration, self.base, mapdata.open_catalog(self.path))
        self.assertTrue(any("no registration" in m for m in messages(problems, "warning")))

    def test_command_line_exits_one_when_a_table_is_outside(self) -> None:
        make_catalog(self.path, [(2000, 100)])
        registration = self.registration | {"catalogSha256": mapdata.sha256_file(self.path)}
        registration_path = Path(self.directory.name) / "registration-c108.json"
        registration_path.write_text(json.dumps(registration), encoding="utf-8")
        output = io.StringIO()
        with redirect_stdout(output):
            status = check.main(
                [
                    "--no-fixtures",
                    "--base-map",
                    str(mapdata.FIXTURE_BASE_MAP),
                    "--registration",
                    str(registration_path),
                    "--catalog",
                    str(self.path),
                ]
            )
        self.assertEqual(status, 1, output.getvalue())
        self.assertIn("table ア01 lies", output.getvalue())


class HallUseTests(unittest.TestCase):
    """A registration registers exactly the halls that the event layer gives to circles."""

    def setUp(self) -> None:
        self.registration = {"comiketNo": 109, "halls": [{"hall": "hall.e1"}, {"hall": "hall.w1"}]}
        self.layer = {"comiketNo": 109, "features": [
            {"properties": {"class": "hallUse", "hall": "hall.e1", "purpose": "circles"}},
            {"properties": {"class": "hallUse", "hall": "hall.w1", "purpose": "circles"}},
            {"properties": {"class": "hallUse", "hall": "hall.w3", "purpose": "corporate"}},
        ]}

    def test_the_same_halls_pass(self) -> None:
        self.assertEqual(checks.hall_use_problems(self.registration, self.layer), [])

    def test_a_circle_hall_without_registration_fails(self) -> None:
        self.registration["halls"].pop()
        self.assertEqual(messages(checks.hall_use_problems(self.registration, self.layer)),
                         ["hall.w1: has circles in the event layer, and the registration does not register it"])

    def test_a_registered_hall_for_other_use_fails(self) -> None:
        self.registration["halls"].append({"hall": "hall.w3"})
        self.assertEqual(messages(checks.hall_use_problems(self.registration, self.layer)),
                         ["hall.w3: is registered, and the event layer gives it to corporate, not circles"])

    def test_another_comiket_is_not_compared(self) -> None:
        self.layer["comiketNo"] = 108
        self.registration["halls"].pop()
        self.assertEqual(checks.hall_use_problems(self.registration, self.layer), [])


class OpenPartitionTests(unittest.TestCase):
    def setUp(self) -> None:
        self.base = load(mapdata.FIXTURE_BASE_MAP)
        join_by_partition(self.base)
        self.registration = load(mapdata.FIXTURE_REGISTRATION)
        self.registration["openPartitions"] = [{
            "partition": "partition.w1-w2",
            "source": {"kind": "official", "url": "https://www.comiket.co.jp/info-a/C109/C109CtlgNotes.pdf", "page": 14},
            "checkedOn": "2026-12-11",
        }]
        self.registration["halls"][0]["acrossPartition"] = [{"blocks": ["ア"], "hall": "hall.w2", "note": "open partition"}]

    def run_check(self) -> list[str]:
        return messages(checks.check_registration(self.registration, basemap=self.base))

    def test_open_partition_passes(self) -> None:
        self.assertEqual(self.run_check(), [])

    def test_unknown_partition_fails(self) -> None:
        self.registration["openPartitions"][0]["partition"] = "hall.w2"
        self.assertTrue(any("is not a partition" in e for e in self.run_check()))

    def test_partition_without_halls_does_not_stop_the_check(self) -> None:
        partition = next(f for f in self.base["features"] if f["properties"]["id"] == "partition.w1-w2")
        for halls in (None, 1, [1, {}]):
            with self.subTest(halls=halls):
                partition["properties"]["halls"] = halls
                self.assertTrue(any("which openPartitions does not list" in e for e in self.run_check()))
                self.assertTrue(messages(checks.check_basemap(self.base)))

    def test_blocks_across_a_closed_partition_fail(self) -> None:
        del self.registration["openPartitions"]
        errors = self.run_check()
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("which openPartitions does not list", errors[0])


class HallBoxTests(unittest.TestCase):
    def test_wrong_high_resolution_box_falls_back_to_the_scaled_box(self) -> None:
        # C108 西２: x2 = 900 is the low-resolution value; its tables start at 1980.
        hall = {"x": 900, "y": 0, "w": 900, "h": 1340, "x2": 900, "y2": 0, "w2": 1800, "h2": 2680}
        tables = [mapdata.CatalogTable(1, "あ", 1, 1980, 0, 1, 3, 8), mapdata.CatalogTable(1, "あ", 2, 3560, 2600, 1, 3, 8)]
        self.assertEqual(mapdata.hall_box(hall, tables, 40, 40, 2, 2), [1800, 0, 1800, 2680])


class StyleTests(unittest.TestCase):
    def setUp(self) -> None:
        self.light = load(mapdata.STYLE_FILES["light"])
        self.dark = load(mapdata.STYLE_FILES["dark"])

    def test_committed_files_match_the_generator(self) -> None:
        self.assertEqual(make_styles.check_committed(), [])

    def test_light_and_dark_have_the_same_layers_and_sources(self) -> None:
        self.assertEqual([l["id"] for l in self.light["layers"]], [l["id"] for l in self.dark["layers"]])
        self.assertEqual(set(self.light["sources"]), set(make_styles.SOURCES))
        self.assertEqual(set(self.dark["sources"]), set(make_styles.SOURCES))

    def test_every_layer_filters_by_level(self) -> None:
        for layer in self.light["layers"]:
            with self.subTest(layer=layer["id"]):
                self.assertTrue(layer["id"].startswith("venue-"))
                self.assertIn(layer["source"], make_styles.SOURCES)
                on_level = ["in", 1, ["get", "levels"]]
                self.assertIn(layer["filter"][2], (on_level, ["!", on_level]))

    def test_filter_for_a_day_and_time(self) -> None:
        metadata = {"cominavi:filter": ["==", ["get", "class"], "area"], "cominavi:level": "on", "cominavi:day": True}
        self.assertEqual(
            make_styles.venue_filter(metadata, 2, 1, "12:30"),
            [
                "all",
                ["==", ["get", "class"], "area"],
                ["in", 2, ["get", "levels"]],
                ["in", 1, ["get", "days"]],
                ["any", ["!", ["has", "from"]], ["<=", ["get", "from"], "12:30"]],
                ["any", ["!", ["has", "until"]], [">", ["get", "until"], "12:30"]],
            ],
        )

    def test_partition_layers_take_the_open_or_the_closed_ones(self) -> None:
        # The same case as `testPartitionLayersTakeTheOpenOrTheClosedOnes` in ComiNaviTests.
        for side, want in (("open", lambda f: f), ("closed", lambda f: ["!", f])):
            metadata = {"cominavi:filter": True, "cominavi:partition": side}
            self.assertEqual(
                make_styles.venue_filter(metadata, 1, open_partitions=("partition.b", "partition.a"))[-1],
                want(["in", ["get", "id"], ["literal", ["partition.a", "partition.b"]]]),
            )

    def test_tables_draw_over_an_open_partition(self) -> None:
        ids = [l["id"] for l in self.light["layers"]]
        self.assertLess(ids.index("venue-hall-partition-open"), ids.index("venue-table-fill"))
        paint = {l["id"]: l.get("paint") for l in self.light["layers"]}
        self.assertEqual(paint["venue-hall-partition-closed"], paint["venue-hall-outline"])
        self.assertIn("line-dasharray", paint["venue-hall-partition-open"])

    def test_other_levels_show_only_their_closed_partitions(self) -> None:
        other = {l["id"]: l for l in self.light["layers"] if l["metadata"].get("cominavi:level") == "off"}
        self.assertEqual(other["venue-hall-other-level-outline"]["metadata"]["cominavi:filter"], ["==", ["get", "class"], "wall"])
        self.assertEqual(other["venue-hall-other-level-partition"]["metadata"]["cominavi:partition"], "closed")
        self.assertEqual(other["venue-hall-other-level-partition"]["paint"], other["venue-hall-other-level-outline"]["paint"])
        # South 3|4 lies over South 1|2: on 4F its own line is enough.
        metadata = other["venue-hall-other-level-partition"]["metadata"]
        self.assertEqual(make_styles.venue_filter(metadata, 4)[-1], ["!", ["in", 4, ["get", "coveredOn"]]])
        covered = {f["properties"]["id"]: f["properties"]["coveredOn"] for f in load(mapdata.BASE_MAP_PATH)["features"]
                   if f["properties"]["class"] == "partition" and f["properties"]["coveredOn"]}
        self.assertEqual(covered, {"partition.s1-s2": [4], "partition.s3-s4": [1]})

    def test_other_level_layers_negate_the_level(self) -> None:
        layer = next(l for l in self.light["layers"] if l["id"] == "venue-hall-other-level-outline")
        self.assertEqual(layer["filter"][2], ["!", ["in", 1, ["get", "levels"]]])

    def test_zoom_rules(self) -> None:
        minzoom = {l["id"]: l["minzoom"] for l in self.light["layers"]}
        self.assertEqual(minzoom["venue-site-fill"], 14)
        self.assertEqual(minzoom["venue-hall-label"], 15)
        self.assertEqual(minzoom["venue-event-route-line"], 15.5)
        self.assertEqual(minzoom["venue-doorway"], 18)
        self.assertEqual(minzoom["venue-vertical"], 16.5)
        self.assertEqual(minzoom["venue-table-fill"], 16)
        self.assertEqual(minzoom["venue-hall-code"], 16)
        self.assertEqual(minzoom["venue-block-label"], 17)
        maxzoom = {l["id"]: l.get("maxzoom") for l in self.light["layers"]}
        self.assertEqual(maxzoom["venue-hall-label"], 16)

    def test_routes_keep_left_and_show_faint_on_other_levels(self) -> None:
        layers = {l["id"]: l for l in self.light["layers"]}
        offset = layers["venue-event-route-line"]["paint"]["line-offset"]
        # ["interpolate", ["linear"], ["zoom"], z, v, z, v]: negative is left of travel.
        self.assertTrue(all(value < 0 for value in offset[4::2]), offset)
        self.assertLess(layers["venue-event-route-arrow"]["layout"]["text-offset"][1], 0)
        self.assertEqual(layers["venue-event-route-conditional"]["paint"]["line-offset"], offset)
        self.assertIn("line-dasharray", layers["venue-event-route-conditional"]["paint"])
        other = layers["venue-event-route-other-level"]
        self.assertEqual(other["metadata"]["cominavi:level"], "off")
        # Thin, faint and solid: dashes read as walkways and tangle.
        self.assertNotIn("line-dasharray", other["paint"])
        self.assertLess(other["paint"]["line-opacity"], 0.5)
        # No arrows on another level: the arrow layer draws the shown level only.
        self.assertEqual(layers["venue-event-route-arrow"]["metadata"]["cominavi:level"], "on")

    def test_geographic_label_sizes_follow_the_map_scale(self) -> None:
        layers = {l["id"]: l for l in self.light["layers"]}
        block = layers["venue-block-label"]["layout"]["text-size"]
        # ["interpolate", ["exponential", 2], ["zoom"], z0, v0, z1, v1, ...]
        self.assertEqual(block[1], ["exponential", 2])
        z0, v0, z1, v1 = block[3], block[4][2], block[5], block[6][2]
        self.assertAlmostEqual(v1 / v0, 2 ** (z1 - z0), places=3)
        code = layers["venue-hall-code"]["layout"]["text-size"]
        caps = [stop[2] for stop in code[4::2]]
        self.assertEqual(set(caps), {make_styles.HALL_CODE_CAP_POINTS})

    def test_labels_pass_the_contrast_check_in_both_themes(self) -> None:
        self.assertEqual(make_styles.contrast_problems(), [])
        self.assertEqual({row[0] for row in make_styles.contrast_report()}, {"light", "dark"})

    def test_contrast_matches_wcag_reference_values(self) -> None:
        self.assertAlmostEqual(make_styles.contrast("hsl(0, 0%, 0%)", "hsl(0, 0%, 100%)"), 21.0, places=2)
        self.assertAlmostEqual(make_styles.contrast("hsl(0, 0%, 46.3%)", "hsl(0, 0%, 100%)"), 4.54, places=1)

    def test_a_faint_label_fails_the_contrast_check(self) -> None:
        original = make_styles.PALETTES["light"]["textFaint"]
        make_styles.PALETTES["light"]["textFaint"] = "hsl(220, 8%, 70%)"
        try:
            problems = make_styles.contrast_problems()
        finally:
            make_styles.PALETTES["light"]["textFaint"] = original
        self.assertTrue(any("venue-hall-other-level-label" in p.where and "against halo" in p.message for p in problems))


class ServerTests(unittest.TestCase):
    def test_a_save_keeps_the_catalog_the_points_came_from(self) -> None:
        old, new = "a" * 64, "b" * 64
        self.assertEqual(serve.catalog_sha_for_save({"catalogSha256": old}, new, confirmed=False), old)
        self.assertEqual(serve.catalog_sha_for_save({"catalogSha256": old}, new, confirmed=True), new)
        self.assertEqual(serve.catalog_sha_for_save(None, new, confirmed=False), new)

    def test_a_save_keeps_the_partitions(self) -> None:
        base = load(mapdata.FIXTURE_BASE_MAP)
        join_by_partition(base)
        registration = load(mapdata.FIXTURE_REGISTRATION)
        registration["openPartitions"] = [{
            "partition": "partition.w1-w2",
            "source": {"kind": "official", "url": "https://www.comiket.co.jp/info-a/C109/C109CtlgNotes.pdf", "page": 14},
            "checkedOn": "2026-12-11",
        }]
        registration["halls"][0]["acrossPartition"] = [{"blocks": ["ア"], "hall": "hall.w2", "note": "open partition"}]
        with tempfile.TemporaryDirectory() as directory:
            base_path = Path(directory) / "base.geojson"
            base_path.write_text(json.dumps(base), encoding="utf-8")
            path = Path(directory) / "registration.json"
            settings = mock.Mock(event=registration["comiketNo"], base_map=base_path, registration=path, catalog_sha=None)
            with mock.patch.object(serve, "SETTINGS", settings, create=True):
                serve.save_registration(registration)
            saved = load(path)
        self.assertEqual(saved["openPartitions"], registration["openPartitions"])
        self.assertEqual(saved["halls"][0]["acrossPartition"], registration["halls"][0]["acrossPartition"])

    def test_only_this_page_may_write(self) -> None:
        page = {"Host": "127.0.0.1:8766", "Origin": "http://127.0.0.1:8766", "Content-Type": "application/json"}
        self.assertTrue(serve.same_origin(page, 8766))
        self.assertFalse(serve.same_origin(page | {"Origin": "https://example.com"}, 8766))
        self.assertFalse(serve.same_origin(page | {"Host": "evil.test:8766"}, 8766))
        self.assertFalse(serve.same_origin(page | {"Content-Type": "text/plain"}, 8766))


class RepositoryTests(unittest.TestCase):
    def test_repository_data_passes(self) -> None:
        output = io.StringIO()
        with redirect_stdout(output):
            status = check.main([])
        self.assertEqual(status, 0, output.getvalue())


class OverlapDepthTests(unittest.TestCase):
    """The separating axis test behind the overlap check."""

    square = [(0.0, 0.0), (2.0, 0.0), (2.0, 2.0), (0.0, 2.0)]

    def test_overlap_reports_its_depth(self) -> None:
        moved = [(x + 1.5, y) for x, y in self.square]
        self.assertAlmostEqual(checks.overlap_depth(self.square, moved), 0.5)

    def test_shared_edge_is_not_an_overlap(self) -> None:
        moved = [(x + 2.0, y) for x, y in self.square]
        self.assertAlmostEqual(checks.overlap_depth(self.square, moved), 0.0)

    def test_turned_table_past_the_corner_is_separate(self) -> None:
        # The boxes around the two overlap; the diagonal axis separates them.
        diamond = [(3.0, 2.5), (4.0, 3.5), (3.0, 4.5), (2.0, 3.5)]
        self.assertLess(checks.overlap_depth(self.square, diamond), 0)


    def test_sheared_tables_far_apart_by_their_first_corners_are_found(self) -> None:
        # Thin parallelograms: corner 0 to corner 2 is 0.3 m, the table 5 m long.
        frame = mapdata.LocalFrame(139.79, 35.63)
        sliver = [(0.0, 0.0), (5.0, 0.0), (0.1, 0.3), (-4.9, 0.3)]

        def placed(space: int, shift: float) -> tuple[mapdata.CatalogTable, list[tuple[float, float]]]:
            table = mapdata.CatalogTable(1, "ア", space, 0, 0, 1, 1, 9)
            return table, [frame.to_degrees(x + shift, y) for x, y in sliver]

        found = checks.overlapping_tables([placed(1, 0.0), placed(2, 3.0)])
        self.assertEqual([(a.label, b.label) for _, a, b in found], [("ア01", "ア02")])


class CatalogPathTests(unittest.TestCase):
    def test_lfs_pointer_is_not_a_catalog(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            pointer = Path(directory) / "main.sqlite"
            pointer.write_text("version https://git-lfs.github.com/spec/v1\n")
            self.assertFalse(mapdata.is_sqlite(pointer))
            catalog = Path(directory) / "real.sqlite"
            make_catalog(catalog, [(100, 100)])
            self.assertTrue(mapdata.is_sqlite(catalog))
            self.assertFalse(mapdata.is_sqlite(Path(directory) / "missing.sqlite"))

    def test_catalog_for_no_checked_event_fails(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            catalog = Path(directory) / "main.sqlite"
            make_catalog(catalog, [(100, 100)], comiket_no=109)
            output = io.StringIO()
            with redirect_stdout(output):
                status = check.main(["--no-fixtures", "--event", "108", "--catalog", str(catalog)])
            self.assertEqual(status, 1, output.getvalue())
            self.assertIn("no registration checked is for C109", output.getvalue())


    def test_catalog_check_without_a_base_map_fails(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            catalog = Path(directory) / "main.sqlite"
            make_catalog(catalog, [(100, 100), (120, 100)])
            registration = Path(directory) / "registration-c108.json"
            registration.write_text(mapdata.FIXTURE_REGISTRATION.read_text(encoding="utf-8"), encoding="utf-8")
            output = io.StringIO()
            with redirect_stdout(output):
                status = check.main(
                    [
                        "--no-fixtures",
                        "--base-map",
                        str(Path(directory) / "missing.geojson"),
                        "--registration",
                        str(registration),
                        "--catalog",
                        str(catalog),
                    ]
                )
            self.assertEqual(status, 1, output.getvalue())
            self.assertIn("cannot check the tables without a base map", output.getvalue())


if __name__ == "__main__":
    unittest.main()
