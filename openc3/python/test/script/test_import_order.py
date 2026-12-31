# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import subprocess
import sys
import unittest


class TestImportOrder(unittest.TestCase):
    def assert_script_api_complete(self, first_import):
        code = (
            f"import {first_import}\n"
            "import openc3.script\n"
            "from openc3.api import WHITELIST\n"
            "assert 'stash_get' in WHITELIST\n"
            "missing = [name for name in WHITELIST if not hasattr(openc3.script, name)]\n"
            "assert not missing, f'missing from openc3.script: {missing}'\n"
        )
        # Import order only matters in a new interpreter, this one has both packages cached
        result = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_script_api_is_complete_when_script_is_imported_first(self):
        self.assert_script_api_complete("openc3.script")

    def test_script_api_is_complete_when_api_is_imported_first(self):
        self.assert_script_api_complete("openc3.api")

    def test_script_api_is_complete_when_an_interface_is_imported_first(self):
        self.assert_script_api_complete("openc3.interfaces.interface")
