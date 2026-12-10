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


class MyLimits(CustomLimits):
    pass


class TestCustomLimits(unittest.TestCase):
    def test_call_raises(self):
        with self.assertRaisesRegex(RuntimeError, "defined by subclass"):
            CustomLimits().call(None, None, None, "DEFAULT")

    def test_reset_does_nothing(self):
        self.assertIsNone(CustomLimits().reset())

    def test_str_is_the_class_name(self):
        self.assertEqual(str(MyLimits()), "MyLimits")

    def test_filename_and_params(self):
        limits = MyLimits()
        self.assertIsNone(limits.filename)
        self.assertEqual(limits.params, [])
        limits.filename = "my_limits.py"
        limits.params = ["1"]
        self.assertEqual(limits.filename, "my_limits.py")
        self.assertEqual(limits.params, ["1"])
