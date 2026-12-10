# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import json
import unittest
from unittest.mock import Mock

import openc3.script
from openc3.script.screen import get_screen_definition, get_screen_list


class TestScreen(unittest.TestCase):
    def setUp(self):
        self.api_server_mock = Mock()
        openc3.script.API_SERVER = self.api_server_mock
        self.response = Mock()
        self.response.status_code = 200
        self.response.text = "SCREEN"
        self.api_server_mock.request.return_value = self.response

    def test_get_screen_list_names_screens_by_path_under_screens(self):
        self.response.text = json.dumps(
            [
                "INST/screens/adcs.txt",
                "INST/screens/hs.txt*",
                "INST/screens/sub/nested.txt",
                "INST/screens/sub/dir/deep.txt*",
                "INST2/screens/adcs.txt",
            ]
        )
        self.assertEqual(
            get_screen_list(),
            {
                "INST": ["ADCS", "HS", "SUB/NESTED", "SUB/DIR/DEEP"],
                "INST2": ["ADCS"],
            },
        )

    def test_get_screen_definition_in_subdirectory(self):
        self.assertEqual(get_screen_definition("inst", "sub/nested"), "SCREEN")
        args, _kwargs = self.api_server_mock.request.call_args
        self.assertEqual(args[0], "get")
        self.assertEqual(args[1], "/openc3-api/screen/INST/SUB/NESTED")
