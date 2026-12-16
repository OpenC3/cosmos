# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import unittest

from openc3.packets.custom_limits import CustomLimits
from openc3.packets.packet_item_limits import PacketItemLimits


class TestPacketItemLimits(unittest.TestCase):
    def setUp(self):
        self.limits = PacketItemLimits()

    def test_sets_the_change_type(self):
        for change_type in PacketItemLimits.CHANGE_TYPES:
            self.limits.change_type = change_type
            self.assertEqual(self.limits.change_type, change_type)
        self.limits.change_type = None
        self.assertIsNone(self.limits.change_type)

    def test_complains_about_bad_change_type(self):
        with self.assertRaisesRegex(ValueError, "change_type must be one of .* but is DELTA"):
            self.limits.change_type = "DELTA"

    def test_sets_the_change_color(self):
        for change_color in PacketItemLimits.CHANGE_COLORS:
            self.limits.change_color = change_color
            self.assertEqual(self.limits.change_color, change_color)
        self.limits.change_color = None
        self.assertIsNone(self.limits.change_color)

    def test_complains_about_bad_change_color(self):
        with self.assertRaisesRegex(ValueError, "change_color must be one of .* but is GREEN"):
            self.limits.change_color = "GREEN"

    def test_sets_the_sequence_step(self):
        self.assertEqual(self.limits.sequence_step, 1)
        self.limits.sequence_step = -2
        self.assertEqual(self.limits.sequence_step, -2)

    def test_complains_about_bad_sequence_step(self):
        for sequence_step in [0, 1.5, "1", None, True]:
            with self.assertRaisesRegex(ValueError, "sequence_step must be a non-zero integer"):
                self.limits.sequence_step = sequence_step

    def test_as_json_without_change_limits(self):
        json = self.limits.as_json()
        self.assertNotIn("change_type", json)
        self.assertNotIn("change_color", json)
        self.assertNotIn("sequence_step", json)

    def test_as_json_with_sequence_change_limits(self):
        self.limits.change_type = "SEQUENCE"
        self.limits.change_color = "RED"
        self.limits.sequence_step = 2
        json = self.limits.as_json()
        self.assertEqual(json["change_type"], "SEQUENCE")
        self.assertEqual(json["change_color"], "RED")
        self.assertEqual(json["sequence_step"], 2)

    def test_as_json_with_non_sequence_change_limits(self):
        self.limits.change_type = "STATIC"
        self.limits.change_color = "YELLOW"
        json = self.limits.as_json()
        self.assertEqual(json["change_type"], "STATIC")
        self.assertEqual(json["change_color"], "YELLOW")
        self.assertNotIn("sequence_step", json)

    def test_sets_the_state_colors(self):
        self.assertIsNone(self.limits.state_colors)
        colors = {"DEFAULT": {}, "TVAC": {"ON": "RED"}}
        self.limits.state_colors = colors
        self.assertEqual(self.limits.state_colors, colors)
        # Each set's colors are copied
        colors["TVAC"]["OFF"] = "GREEN"
        self.assertEqual(self.limits.state_colors, {"DEFAULT": {}, "TVAC": {"ON": "RED"}})
        self.limits.state_colors = None
        self.assertIsNone(self.limits.state_colors)

    def test_complains_about_state_colors_that_arent_dicts(self):
        with self.assertRaisesRegex(TypeError, "state_colors must be a Hash but is a list"):
            self.limits.state_colors = []  # ty: ignore[invalid-assignment]

    def test_as_json_with_state_colors(self):
        self.assertNotIn("state_colors", self.limits.as_json())
        self.limits.state_colors = {"DEFAULT": {}, "TVAC": {"ON": "RED", "OFF": "BLUE"}}
        self.assertEqual(self.limits.as_json()["state_colors"], {"DEFAULT": {}, "TVAC": {"ON": "RED", "OFF": "BLUE"}})

    def test_clone_duplicates_the_state_colors_of_each_limits_set(self):
        self.limits.state_colors = {"DEFAULT": {}, "TVAC": {"ON": "RED"}}
        clone = self.limits.clone()
        self.assertEqual(clone.state_colors, self.limits.state_colors)
        (clone.state_colors or {})["TVAC"]["OFF"] = "GREEN"
        self.assertEqual((self.limits.state_colors or {})["TVAC"], {"ON": "RED"})


class MyLimits(CustomLimits):
    pass


class TestPacketItemLimitsCustom(unittest.TestCase):
    def setUp(self):
        self.limits = PacketItemLimits()
        self.custom = MyLimits()

    def test_sets_custom_limits_with_their_limits_definition(self):
        self.limits.set_custom("TVAC", self.custom, "my_limits.py", ["1"])
        self.assertEqual(self.limits.custom, {"TVAC": self.custom})
        self.assertEqual(self.limits.custom_filename("TVAC"), "my_limits.py")
        self.assertEqual(self.limits.custom_params("TVAC"), ["1"])
        self.assertIsNone(self.limits.custom_filename("OTHER"))
        self.assertEqual(self.limits.custom_params("OTHER"), [])

    def test_replaces_the_custom_limits_of_a_limits_set(self):
        other = MyLimits()
        self.limits.set_custom("TVAC", self.custom, "my_limits.py", ["1"])
        self.limits.set_custom("DEFAULT", self.custom, "my_limits.py", [])
        self.limits.set_custom("TVAC", other, "other_limits.py", ["2"])
        self.assertEqual(self.limits.custom, {"DEFAULT": self.custom, "TVAC": other})
        self.assertEqual(self.limits.custom_filename("TVAC"), "other_limits.py")
        self.assertEqual(self.limits.custom_params("TVAC"), ["2"])

    def test_drops_the_definitions_of_limits_sets_removed_from_custom(self):
        self.limits.set_custom("TVAC", self.custom, "my_limits.py", ["1"])
        self.limits.set_custom("DEFAULT", self.custom, "default_limits.py", [])
        self.limits.custom = {"TVAC": self.custom}
        self.assertEqual(self.limits.custom_filename("TVAC"), "my_limits.py")
        self.assertIsNone(self.limits.custom_filename("DEFAULT"))
        self.limits.custom = None
        self.assertIsNone(self.limits.custom_filename("TVAC"))
        self.assertEqual(self.limits.custom_params("TVAC"), [])

    def test_set_custom_complains_about_non_custom_limits(self):
        with self.assertRaisesRegex(TypeError, "custom must be a dict of CustomLimits"):
            self.limits.set_custom("TVAC", 5, "my_limits.py", [])  # ty: ignore[invalid-argument-type]
        self.assertIsNone(self.limits.custom)

    def test_sets_the_custom_dict(self):
        self.limits.custom = {"TVAC": self.custom}
        self.assertEqual(self.limits.custom, {"TVAC": self.custom})

    def test_allows_none_custom(self):
        self.limits.custom = None
        self.assertIsNone(self.limits.custom)

    def test_complains_about_non_custom_limits(self):
        with self.assertRaisesRegex(TypeError, "custom must be a dict of CustomLimits"):
            self.limits.custom = {"DEFAULT": 5}  # ty: ignore[invalid-assignment]
        with self.assertRaisesRegex(TypeError, "custom must be a dict of CustomLimits"):
            self.limits.custom = []  # ty: ignore[invalid-assignment]

    def test_resolves_the_limits_set(self):
        self.limits.custom = {"TVAC": self.custom}
        self.assertEqual(self.limits.resolve_set("TVAC"), "TVAC")
        self.assertEqual(self.limits.resolve_set("OTHER"), "DEFAULT")
        self.limits.custom = None
        self.limits.values = {"TVAC": [1, 2, 3, 4]}
        self.assertEqual(self.limits.resolve_set("TVAC"), "TVAC")
        self.assertEqual(self.limits.resolve_set("OTHER"), "DEFAULT")

    def test_custom_for(self):
        default = MyLimits()
        self.limits.custom = {"TVAC": self.custom}
        self.assertIs(self.limits.custom_for("TVAC"), self.custom)
        self.assertIsNone(self.limits.custom_for("OTHER"))
        self.limits.custom = {"TVAC": self.custom, "DEFAULT": default}
        self.assertIs(self.limits.custom_for("OTHER"), default)
        # A set with numeric values has no custom limits even if DEFAULT does
        self.limits.values = {"NUMERIC": [1, 2, 3, 4]}
        self.assertIsNone(self.limits.custom_for("NUMERIC"))

    def test_custom_name(self):
        self.assertEqual(PacketItemLimits.custom_name(self.custom), "MyLimits")

    def test_custom_states(self):
        for state in ["RED", "RED_LOW", "YELLOW_HIGH", "GREEN", "BLUE", None]:
            self.assertIn(state, PacketItemLimits.CUSTOM_STATES)
        self.assertNotIn("STALE", PacketItemLimits.CUSTOM_STATES)

    def test_as_json_includes_custom(self):
        self.limits.set_custom("TVAC", self.custom, "my_limits.py", ["1"])
        self.assertEqual(
            self.limits.as_json()["custom"],
            {"TVAC": {"custom": "MyLimits", "filename": "my_limits.py", "params": ["1"]}},
        )
        self.assertNotIn("custom", PacketItemLimits().as_json())
