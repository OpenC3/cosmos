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

import json
import os
import sys
import tempfile
import threading
import types
import unittest
from io import StringIO
from typing import Any
from unittest.mock import MagicMock, patch

import openc3.script
import openc3.script.api_shared
import openc3.utilities
from openc3.io.io_multiplexer import IoMultiplexer


# Importing running_script monkeypatches openc3.script and api_shared at module
# level (RUNNING_SCRIPT, openc3_script_sleep, etc). Import it only while this
# module's tests run and restore the originals afterwards so other test files
# don't see a RunningScript with no instance.
_PATCHED_MODULES = (openc3.script, openc3.script.api_shared)
_saved_attrs = {}
# Set in setUpModule. Any so the type checker doesn't treat them as None in the tests.
running_script: Any = None
RunningScript: Any = None


def setUpModule():
    global running_script, RunningScript
    for module in _PATCHED_MODULES:
        _saved_attrs[module] = dict(vars(module))
    from openc3.utilities import running_script as rs

    running_script = rs
    RunningScript = rs.RunningScript


def tearDownModule():
    for module, saved in _saved_attrs.items():
        for name, value in list(vars(module).items()):
            if name not in saved and not isinstance(value, types.ModuleType):
                delattr(module, name)
        for name, value in saved.items():
            setattr(module, name, value)
    sys.modules.pop("openc3.utilities.running_script", None)
    if hasattr(openc3.utilities, "running_script"):
        delattr(openc3.utilities, "running_script")


class TestOpenBucketDialog(unittest.TestCase):
    def setUp(self):
        self.instance = MagicMock()
        self.instance.scope.return_value = "DEFAULT"
        self.instance.user_input = {
            "bucket": "OPENC3_CONFIG_BUCKET",
            "path": "DEFAULT/targets/INST/procedures/test.py",
            "filename": "test.py",
        }
        patcher = patch.object(running_script.RunningScript, "instance", self.instance)
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_returns_file_with_bucket_info(self):
        file = tempfile.NamedTemporaryFile(mode="w+b")  # noqa: SIM115 - closed below
        self.addCleanup(file.close)
        with patch.object(running_script, "_get_storage_file", return_value=file) as get_file:
            result = running_script.running_script_method("open_bucket_dialog", "Title")
        get_file.assert_called_once_with(
            "targets/INST/procedures/test.py", bucket="OPENC3_CONFIG_BUCKET", scope="DEFAULT"
        )
        self.assertIs(result, file)
        self.assertEqual(result.filename(), "test.py")
        self.assertEqual(result.bucket(), "OPENC3_CONFIG_BUCKET")
        self.assertEqual(result.bucket_path(), "DEFAULT/targets/INST/procedures/test.py")


class TestGoto(unittest.TestCase):
    def setUp(self):
        # Skip __init__ since it redirects stdout/stderr and talks to Redis
        self.running_script = RunningScript.__new__(RunningScript)
        self.running_script.script_status = MagicMock(state="breakpoint", current_filename="test_script.py")
        self.running_script.execute_while_paused_info = None
        self.running_script.pause = False
        self.running_script.executing_selection = False
        self.running_script.use_instrumentation = True
        RunningScript.instance = self.running_script
        start_patcher = patch.object(running_script, "start")
        self.mock_start = start_patcher.start()
        self.addCleanup(start_patcher.stop)

    def tearDown(self):
        RunningScript.instance = None

    def test_goto_off_run_thread_hands_off_to_run_thread(self):
        mock_start = self.mock_start
        # The debug prompt execs goto on the redis subscriber thread. Running the
        # script there deadlocks at the next pause because that thread is the one
        # that processes go/step/stop, so goto must defer to the run thread.
        patcher = patch.object(RunningScript, "run_thread", threading.Thread(target=lambda: None))
        patcher.start()
        self.addCleanup(patcher.stop)

        running_script.goto(9)
        self.assertEqual(
            self.running_script.execute_while_paused_info,
            {"filename": "test_script.py", "line_no": 9, "end_line_no": None, "bind_variables": True},
        )

        running_script.goto("other.py", 3)
        self.assertEqual(
            self.running_script.execute_while_paused_info,
            {"filename": "other.py", "line_no": 3, "end_line_no": None, "bind_variables": True},
        )
        mock_start.assert_not_called()

    def test_queued_goto_to_another_file_keeps_binding(self):
        patcher = patch.object(RunningScript, "run_thread", threading.Thread(target=lambda: None))
        patcher.start()
        self.addCleanup(patcher.stop)
        running_script.goto("other.py", 3)

        self.running_script.check_execute_while_paused()
        self.mock_start.assert_called_with("other.py", line_no=3, bind_variables=True, complete=True)

    def test_editor_goto_binds_only_for_current_file(self):
        self.running_script.execute_while_paused("other.py", 3)

        self.running_script.check_execute_while_paused()
        self.mock_start.assert_called_with("other.py", line_no=3, bind_variables=False, complete=True)

    def test_goto_while_paused_lands_paused(self):
        self.running_script.script_status.state = "paused"
        self.running_script.pause = False
        self.running_script.execute_while_paused("test_script.py", 7)

        # The goto line must pause before it executes so the user can inspect it
        pause_at_start = []
        self.mock_start.side_effect = lambda *args, **kwargs: pause_at_start.append(self.running_script.pause)
        self.running_script.check_execute_while_paused()
        self.mock_start.assert_called_with("test_script.py", line_no=7, bind_variables=True, complete=True)
        self.assertEqual(pause_at_start, [True])

    def test_goto_while_running_jumps_without_pausing(self):
        self.running_script.script_status.state = "running"
        self.running_script.pause = False
        self.running_script.execute_while_paused("test_script.py", 7)

        pause_at_start = []
        self.mock_start.side_effect = lambda *args, **kwargs: pause_at_start.append(self.running_script.pause)
        self.running_script.check_execute_while_paused(pause=False)
        self.mock_start.assert_called_with("test_script.py", line_no=7, bind_variables=True, complete=True)
        self.assertEqual(pause_at_start, [False])

    def test_execute_selection_rejected_while_running(self):
        self.running_script.script_status.state = "running"
        self.running_script.scriptrunner_puts = MagicMock()
        self.running_script.execute_while_paused("test_script.py", 7, 9)
        self.assertIsNone(self.running_script.execute_while_paused_info)

    def test_goto_rejected_while_waiting_on_prompt(self):
        self.running_script.script_status.state = "waiting"
        self.running_script.scriptrunner_puts = MagicMock()
        self.running_script.execute_while_paused("test_script.py", 7)
        self.assertIsNone(self.running_script.execute_while_paused_info)

    def test_pre_line_performs_goto_requested_while_running(self):
        rs = self.running_script
        rs.script_status.state = "running"
        rs.pause = False
        rs.stop = False
        rs.go = False
        rs.use_instrumentation = True
        rs.line_offset = 0
        rs.handle_potential_tab_change = MagicMock()
        rs.update_running_script_store = MagicMock()
        rs.handle_pause = MagicMock()
        rs.handle_line_delay = MagicMock()
        rs.execute_while_paused("test_script.py", 7)

        with patch.object(running_script, "running_script_anycable_publish"):
            rs.pre_line_instrumentation("test_script.py", 3, {}, {})
        self.mock_start.assert_called_with("test_script.py", line_no=7, bind_variables=True, complete=True)

    def test_debug_prompt_goto_forms(self):
        cases = [
            ("GOTO 32", "goto(32)"),
            ("goto 32", "goto(32)"),
            ("  Goto   32  ", "goto(32)"),
            ("GOTO(32)", "goto(32)"),
            ("GOTO 'other.py', 12", "goto('other.py', 12)"),
            ('goto("other.py", 12)', 'goto("other.py", 12)'),
            ("goto_line = 5", None),
            ("gotox(5)", None),
        ]
        for text, normalized in cases:
            with self.subTest(text=text):
                self.assertEqual(RunningScript.normalize_debug_goto(text), normalized)

    def test_debug_prompt_goto_calls_goto_api(self):
        rs = self.running_script
        rs.script_status.state = "paused"
        rs.script_engine = None
        rs.script_binding = [{"goto": running_script.goto}, {}]
        rs.handle_output_io = MagicMock()
        rs.current_filename = MagicMock(return_value="test_script.py")
        patcher = patch.object(RunningScript, "run_thread", threading.Thread(target=lambda: None))
        patcher.start()
        self.addCleanup(patcher.stop)

        rs.debug("GOTO 'other.py', 12")
        self.assertEqual(
            rs.execute_while_paused_info,
            {"filename": "other.py", "line_no": 12, "end_line_no": None, "bind_variables": True},
        )
        rs.execute_while_paused_info = None
        rs.debug("Goto 32")
        self.assertEqual(
            rs.execute_while_paused_info,
            {"filename": "test_script.py", "line_no": 32, "end_line_no": None, "bind_variables": True},
        )

    def test_debug_prompt_other_goto_text_is_executed(self):
        rs = self.running_script
        rs.script_engine = None
        rs.script_binding = [{}, {}]
        rs.handle_output_io = MagicMock()
        rs.current_filename = MagicMock(return_value="test_script.py")
        with patch("builtins.exec") as mock_exec:
            rs.debug("goto_line = 5")
        mock_exec.assert_called_once()
        self.assertIsNone(rs.execute_while_paused_info)

    COLLECT_PY = (
        "def collect(type, duration):\n"
        "    collects = tlm('INST HEALTH_STATUS COLLECTS')\n"
        "    if collects > 10:\n"
        "        return\n"
        "    else:\n"
        "        cmd(f'INST COLLECT with TYPE {type}')\n"
        "print('done')\n"
    )

    def test_validate_partial_script_rejects_start_inside_block(self):
        # Line 3 is the else: of an if that starts above it
        text = "if ready:\n    a = 1\nelse:\n    b = 2\nprint('done')\n"
        partial = "else:\n    b = 2\nprint('done')\n"
        with self.assertRaisesRegex(
            RunningScript.InvalidStartLineError, r"Cannot start at line 3 of if.py.*inside a method or block"
        ):
            RunningScript.validate_partial_script(text, partial, "if.py", 3, None)

    def test_validate_partial_script_rejects_return_outside_function(self):
        # Selecting just the return parses but only compiles inside the function, so it
        # must be rejected here rather than crash the script in instrument_script
        with self.assertRaisesRegex(RunningScript.InvalidStartLineError, r"Cannot run lines 4-4 of collect.py"):
            RunningScript.validate_partial_script(self.COLLECT_PY, "return\n", "collect.py", 4, 4)

    def test_validate_partial_script_rejects_goto_into_method_body(self):
        # The slice compiles once dedented, but it would run outside the method and
        # the method would never return to its caller
        text = "def collect():\n    a = 1\n    b = 2\ncollect()\nprint('done')\n"
        partial = "b = 2\ncollect()\nprint('done')\n"
        with self.assertRaisesRegex(
            RunningScript.InvalidStartLineError,
            r"Cannot start at line 3 of collect.py: it is inside the method 'collect' that starts at line 1",
        ):
            RunningScript.validate_partial_script(text, partial, "collect.py", 3, None)

    def test_validate_partial_script_rejects_goto_into_nested_method(self):
        text = "class Collector:\n    async def collect(self):\n        a = 1\nprint('done')\n"
        partial = "a = 1\nprint('done')\n"
        with self.assertRaisesRegex(RunningScript.InvalidStartLineError, r"inside the method 'collect'"):
            RunningScript.validate_partial_script(text, partial, "collect.py", 3, None)

    def test_validate_partial_script_allows_goto_to_def_line(self):
        text = "@decorator\ndef collect():\n    a = 1\nprint('done')\n"
        for line_no in (1, 2, 4):
            partial = "".join(text.splitlines(keepends=True)[line_no - 1 :])
            RunningScript.validate_partial_script(text, partial, "collect.py", line_no, None)

    def test_validate_partial_script_allows_selection_in_method_body(self):
        # Execute Selection inside a method runs with the paused method's locals
        text = "def collect():\n    a = 1\n    b = 2\ncollect()\n"
        RunningScript.validate_partial_script(text, "b = 2\n", "collect.py", 3, 3)

    def test_validate_partial_script_rejects_incomplete_selection(self):
        partial = "".join(self.COLLECT_PY.splitlines(keepends=True)[2:3])
        with self.assertRaisesRegex(RunningScript.InvalidStartLineError, r"Cannot run lines 3-3 of collect.py"):
            RunningScript.validate_partial_script(self.COLLECT_PY, partial, "collect.py", 3, 3)

    def test_validate_partial_script_allows_start_inside_if_block(self):
        # start dedents the slice, so a goto into an if body runs from there
        # (see "Allow goto with various indentation")
        text = "if ready:\n    cmd('INST ABORT')\nprint('done')\n"
        partial = "cmd('INST ABORT')\nprint('done')\n"
        RunningScript.validate_partial_script(text, partial, "if.py", 2, None)

    def test_validate_partial_script_allows_complete_code(self):
        partial = "print('done')\n"
        RunningScript.validate_partial_script(self.COLLECT_PY, partial, "collect.py", 7, None)

    def test_validate_partial_script_leaves_broken_file_to_normal_error(self):
        broken = self.COLLECT_PY + "    else:\n"
        RunningScript.validate_partial_script(broken, "    else:\n", "collect.py", 8, None)

    def test_goto_queued_while_start_runs_is_kept(self):
        # The debug thread can queue a goto while the run thread is still in start
        # for the previous one. It must stay queued rather than be cleared afterward.
        self.running_script.script_status.state = "paused"
        self.running_script.execute_while_paused("test_script.py", 5)
        self.mock_start.side_effect = lambda *args, **kwargs: self.running_script.execute_while_paused(
            "test_script.py", 9
        )

        self.running_script.check_execute_while_paused()
        self.mock_start.assert_called_once_with("test_script.py", line_no=5, bind_variables=True, complete=True)
        self.assertEqual(self.running_script.execute_while_paused_info["line_no"], 9)

    def test_invalid_goto_target_stays_paused(self):
        self.running_script.script_status.state = "paused"
        self.running_script.pause = False
        self.running_script.scriptrunner_puts = MagicMock()
        self.running_script.execute_while_paused("collect.py", 5)
        self.mock_start.side_effect = RunningScript.InvalidStartLineError("Cannot start at line 5")

        self.running_script.check_execute_while_paused()
        self.running_script.scriptrunner_puts.assert_called_with("Cannot start at line 5", "RED")
        # The pause set for the goto must not leak into the next line
        self.assertFalse(self.running_script.pause)
        self.assertIsNone(self.running_script.execute_while_paused_info)

    def test_goto_past_end_of_file_stays_paused(self):
        self.running_script.script_status.state = "paused"
        self.running_script.pause = False
        self.running_script.scriptrunner_puts = MagicMock()
        self.running_script.execute_while_paused("test_script.py", 999)
        self.mock_start.side_effect = RunningScript.InvalidStartLineError("Invalid start line number: 999")

        self.running_script.check_execute_while_paused()
        self.running_script.scriptrunner_puts.assert_called_with("Invalid start line number: 999", "RED")
        self.assertFalse(self.running_script.pause)

    def test_goto_rejected_during_execute_selection(self):
        rs = self.running_script
        rs.script_status.state = "paused"
        rs.scriptrunner_puts = MagicMock()
        rs.execute_while_paused("test_script.py", 7, 9)
        rejected = []

        def selection(*args, **kwargs):
            # Like the real start, which clears the request it was called for
            rs.execute_while_paused_info = None
            # Lines in the selection set the state to running
            rs.script_status.state = "running"
            rs.execute_while_paused("test_script.py", 3)
            rejected.append(rs.execute_while_paused_info is None)

        self.mock_start.side_effect = selection
        with patch.object(running_script, "running_script_anycable_publish"):
            rs.check_execute_while_paused()
        self.assertEqual(rejected, [True])
        self.assertFalse(rs.executing_selection)

    def test_goto_rejected_while_instrumentation_disabled(self):
        self.running_script.script_status.state = "running"
        self.running_script.use_instrumentation = False
        self.running_script.scriptrunner_puts = MagicMock()
        self.running_script.execute_while_paused("test_script.py", 7)
        self.assertIsNone(self.running_script.execute_while_paused_info)

    def test_goto_queued_while_running_dropped_at_prompt(self):
        rs = self.running_script
        rs.script_status.state = "running"
        rs.stop = False
        rs.execute_while_paused("test_script.py", 7)

        def puts(*args):
            rs.go = True

        rs.scriptrunner_puts = MagicMock(side_effect=puts)
        rs.clear_prompt = MagicMock()
        rs.mark_running = MagicMock()
        rs.continue_after_error = True
        with patch.object(running_script, "running_script_anycable_publish"):
            rs.wait_for_go_or_stop(prompt={"id": "1", "method": "ask", "args": [], "kwargs": {}})
        self.mock_start.assert_not_called()
        self.assertIn("Goto to line 7 canceled", rs.scriptrunner_puts.call_args[0][0])
        self.assertIsNone(rs.execute_while_paused_info)

    def test_goto_on_run_thread_starts_directly(self):
        mock_start = self.mock_start
        patcher = patch.object(RunningScript, "run_thread", threading.current_thread())
        patcher.start()
        self.addCleanup(patcher.stop)

        running_script.goto(9)
        mock_start.assert_called_with("test_script.py", line_no=9, bind_variables=True, complete=True)

        running_script.goto("other.py", 3)
        mock_start.assert_called_with("other.py", line_no=3, bind_variables=True, complete=True)
        self.assertIsNone(self.running_script.execute_while_paused_info)


class TestStartLineValidation(unittest.TestCase):
    COLLECT_PY = "def collect(type, duration):\n    collects = 1\n    return collects\nprint('done')\n"

    def setUp(self):
        self.running_script = RunningScript.__new__(RunningScript)
        self.running_script.script_engine = None
        self.running_script.execute_while_paused_info = None
        self.running_script.id = MagicMock(return_value=1)
        self.running_script.scope = MagicMock(return_value="DEFAULT")
        RunningScript.instance = self.running_script
        for target, attribute, value in (
            (running_script.TargetFile, "body", MagicMock(return_value=self.COLLECT_PY.encode())),
            (running_script, "running_script_anycable_publish", MagicMock()),
        ):
            patcher = patch.object(target, attribute, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def tearDown(self):
        RunningScript.instance = None

    def test_goto_inside_method_explains_goto(self):
        with self.assertRaisesRegex(RunningScript.InvalidStartLineError, r"Cannot start at line 2 of collect.py"):
            running_script.start("collect.py", line_no=2, bind_variables=True, complete=True)

    def test_partial_selection_explains_selection(self):
        with self.assertRaisesRegex(RunningScript.InvalidStartLineError, r"Cannot run lines 2-3 of collect.py"):
            running_script.start("collect.py", line_no=2, end_line_no=3)

    def test_goto_past_end_of_file(self):
        with self.assertRaisesRegex(RunningScript.InvalidStartLineError, r"Invalid start line number: 999"):
            running_script.start("collect.py", line_no=999, bind_variables=True, complete=True)

    def test_goto_line_zero_does_not_run_whole_file(self):
        with (
            patch.object(RunningScript, "instrument_script") as mock_instrument,
            self.assertRaisesRegex(RunningScript.InvalidStartLineError, r"Invalid start line number: 0"),
        ):
            running_script.start("collect.py", line_no=0, bind_variables=True, complete=True)
        mock_instrument.assert_not_called()


class TestGotoInStartedFile(unittest.TestCase):
    """A goto in a file called by start() finishes that file and returns to its caller
    rather than stopping the whole script"""

    FILES = {
        "parent.txt": "PRINT P1\nSTART child.txt\nPRINT P3\n",
        "child.txt": "PRINT C1\nGOTO 4\nPRINT C3\nPRINT C4\n",
        "parent.py": "lines.append('P1')\nstart('child.py')\nlines.append('P3')\n",
        "child.py": "lines.append('C1')\ngoto(4)\nlines.append('C3')\nlines.append('C4')\n",
        "marked_parent.py": "lines.append('P1')\nstart('marked_child.py*')\nlines.append('P3')\n",
        "marked_child.py": "lines.append('C1')\ngoto('marked_child.py', 4)\nlines.append('C3')\nlines.append('C4')\n",
    }

    class LineEngine:
        """Minimal script engine: PRINT records a line, START and GOTO call the script API"""

        def __init__(self, running_script, lines):
            self.running_script = running_script
            self.lines = lines

        def run_text(self, text, filename=None, line_no=1, end_line_no=None, bind_variables=False):
            from openc3.script_engines.script_engine import ScriptEngine

            engine = ScriptEngine(self.running_script)
            engine.run_line = self.run_line
            engine.run_text(text, filename, line_no, end_line_no, bind_variables)

        def run_line(self, line, lines, filename, line_no):
            keyword, arg = line.split(" ", 1)
            if keyword == "PRINT":
                self.lines.append(arg)
            elif keyword == "START":
                running_script.start(arg)
            elif keyword == "GOTO":
                running_script.goto(int(arg))
            return line_no + 1

    def setUp(self):
        self.lines = []
        rs = RunningScript.__new__(RunningScript)
        rs.script_engine = None
        rs.execute_while_paused_info = None
        rs.executing_selection = False
        rs.use_instrumentation = False
        rs.start_stack = []
        rs.line_offset = 0
        rs.script_status = MagicMock(state="running", current_filename="parent.txt")
        rs.script_globals = {
            "RunningScript": RunningScript,
            "lines": self.lines,
            "start": running_script.start,
            "goto": running_script.goto,
        }
        rs.script_binding = [rs.script_globals, rs.script_globals]
        rs.id = MagicMock(return_value=1)
        rs.scope = MagicMock(return_value="DEFAULT")
        rs.current_filename = lambda: rs.script_status.current_filename
        self.running_script = rs
        RunningScript.instance = rs
        RunningScript.run_thread = threading.current_thread()
        for target, attribute, value in (
            (
                running_script.TargetFile,
                "body",
                # Like the real body, ignore the '*' modified marker
                MagicMock(side_effect=lambda scope, name: self.FILES[name.removesuffix("*")].encode()),
            ),
            (running_script.ScriptStatusModel, "all", MagicMock(return_value=[])),
            (running_script, "running_script_anycable_publish", MagicMock()),
            (RunningScript, "instrumented_cache", {}),
            (RunningScript, "breakpoints", {}),
        ):
            patcher = patch.object(target, attribute, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def tearDown(self):
        RunningScript.instance = None
        RunningScript.run_thread = None

    def test_script_engine_goto_in_started_file_returns_to_caller(self):
        self.running_script.script_engine = self.LineEngine(self.running_script, self.lines)
        running_script.start("parent.txt")
        self.assertEqual(self.lines, ["P1", "C1", "C4", "P3"])
        self.assertEqual(self.running_script.start_stack, [])
        self.assertEqual(self.running_script.script_status.state, "running")

    def test_python_goto_in_started_file_returns_to_caller(self):
        running_script.start("parent.py")
        self.assertEqual(self.lines, ["P1", "C1", "C4", "P3"])
        self.assertEqual(self.running_script.start_stack, [])
        self.assertEqual(self.running_script.script_status.state, "running")

    def test_goto_by_name_in_file_started_with_modified_marker(self):
        # start("x.py*") runs the modified x.py, so goto("x.py", 4) must still return to the caller
        running_script.start("marked_parent.py")
        self.assertEqual(self.lines, ["P1", "C1", "C4", "P3"])
        self.assertEqual(self.running_script.start_stack, [])

    def test_start_stack_popped_when_started_file_errors(self):
        self.FILES = dict(self.FILES, **{"child.py": "raise RuntimeError('boom')\n"})
        with self.assertRaisesRegex(RuntimeError, "boom"):
            running_script.start("parent.py")
        self.assertEqual(self.running_script.start_stack, [])

    def test_goto_in_top_level_script_completes_script(self):
        # The top level script is not run by start(), so the goto ends the script
        self.running_script.script_engine = self.LineEngine(self.running_script, self.lines)
        with self.assertRaises(running_script.StopScriptError) as context:
            self.running_script.script_engine.run_text(self.FILES["child.txt"], filename="child.txt")
        self.assertNotIsInstance(context.exception, RunningScript.GotoReturnError)
        self.assertEqual(self.lines, ["C1", "C4"])
        self.assertEqual(self.running_script.script_status.state, "completed")


class TestScriptrunnerPuts(unittest.TestCase):
    def setUp(self):
        # Skip __init__ since it redirects stdout/stderr and talks to Redis
        self.running_script = RunningScript.__new__(RunningScript)
        self.running_script.script_status = MagicMock(id=1)
        self.running_script.output_io = StringIO("")
        self.console = StringIO("")
        self.message_log = MagicMock()
        self.mock_publish = MagicMock()
        for patcher in (
            patch.object(running_script, "running_script_anycable_publish", self.mock_publish),
            patch.object(running_script.Stdout, "STDOUT", self.console),
            patch.object(RunningScript, "message_log", return_value=self.message_log),
        ):
            patcher.start()
            self.addCleanup(patcher.stop)

    def test_publishes_and_logs_once_while_capturing_stdout(self):
        # Like run_thread_body: sys.stdout feeds output_io for handle_output_io
        capture = IoMultiplexer()
        capture.add_stream(self.running_script.output_io)
        self.running_script.capturing_output = True
        with patch.object(sys, "stdout", capture):
            self.running_script.scriptrunner_puts("Cannot start at line 4", "RED")

        self.mock_publish.assert_called_once()
        self.assertIn("(SCRIPTRUNNER): Cannot start at line 4", self.mock_publish.call_args[0][1]["line"])
        self.assertIn("(SCRIPTRUNNER): Cannot start at line 4", self.console.getvalue())
        self.message_log.write.assert_called_once()
        self.assertTrue(self.message_log.write.call_args[0][0].endswith("Cannot start at line 4\n"))
        # Flushed so the log on disk is current while the script is paused
        self.assertIs(self.message_log.write.call_args[0][1], True)
        # Nothing left for handle_output_io to publish again
        self.assertEqual(self.running_script.output_io.getvalue(), "")

    def test_does_not_write_message_log_when_not_capturing(self):
        self.running_script.capturing_output = False
        self.running_script.scriptrunner_puts("Cannot execute selection")
        self.mock_publish.assert_called_once()
        self.message_log.write.assert_not_called()

    def test_handle_output_io_writes_and_flushes_message_log(self):
        self.running_script.output_io.write("hello\nworld\n")
        self.running_script.handle_output_io("test.py", 3)

        self.mock_publish.assert_called_once()
        # Without the flush the output sits in the file buffer until the script
        # completes, so a paused script's log on disk is missing its output
        self.message_log.write.assert_called_once()
        lines, flush = self.message_log.write.call_args[0]
        self.assertIn("(test.py:3): hello\n", lines)
        self.assertIn("(test.py:3): world\n", lines)
        self.assertIs(flush, True)
        self.assertEqual(self.running_script.output_io.getvalue(), "")


class TestReplayLineCounts(unittest.TestCase):
    CHANNEL = "running-script-channel:777"

    def setUp(self):
        running_script.RUNNING_SCRIPT_REPLAY_LINES.clear()
        self.store = MagicMock()
        patcher = patch.object(running_script.EphemeralStoreQueued, "instance", return_value=self.store)
        patcher.start()
        self.addCleanup(patcher.stop)

    def counts(self):
        return [
            (call.args[1]["lines_before"], call.args[1]["lines_after"])
            for call in self.store.write_topic.call_args_list
        ]

    def test_records_output_line_count_before_and_after_each_entry(self):
        running_script.running_script_anycable_publish(self.CHANNEL, {"type": "output", "line": "one\ntwo\n"})
        running_script.running_script_anycable_publish(
            self.CHANNEL, {"type": "line", "filename": "a.py", "line_no": 2, "state": "running"}
        )
        running_script.running_script_anycable_publish(self.CHANNEL, {"type": "output", "line": "three"})
        # A reader that sees lines_before above the last lines_after it read knows
        # exactly how many output lines were trimmed before it could read them
        self.assertEqual(self.counts(), [(0, 2), (2, 2), (2, 3)])
        first = self.store.write_topic.call_args_list[0].args[1]
        self.assertEqual(json.loads(first["data"])["line"], "one\ntwo\n")

    def test_counts_lines_like_script_messages_skipping_blank_lines(self):
        running_script.running_script_anycable_publish(self.CHANNEL, {"type": "output", "line": "a\n\nb\n\n"})
        running_script.running_script_anycable_publish(self.CHANNEL, {"type": "output", "line": None})
        running_script.running_script_anycable_publish(self.CHANNEL, {"type": "output", "line": {"key": "value"}})
        self.assertEqual(self.counts(), [(0, 2), (2, 2), (2, 3)])

    def test_keeps_a_separate_count_for_each_scripts_stream(self):
        running_script.running_script_anycable_publish(self.CHANNEL, {"type": "output", "line": "one"})
        running_script.running_script_anycable_publish(
            "running-script-channel:778", {"type": "output", "line": "other"}
        )
        running_script.running_script_anycable_publish(self.CHANNEL, {"type": "output", "line": "two"})
        self.assertEqual(self.counts(), [(0, 1), (0, 1), (1, 2)])


class TestMessageLogDir(unittest.TestCase):
    def setUp(self):
        # Imported here rather than using the module globals so ty sees the
        # real types (setUpModule has already imported it)
        from openc3.utilities import running_script as rs

        self.rs = rs
        self.tmp = tempfile.TemporaryDirectory()
        self.saved_log = rs.RunningScript.my_message_log
        self.saved_instance = rs.RunningScript.instance
        rs.RunningScript.my_message_log = None
        rs.RunningScript.instance = None

    def tearDown(self):
        self.rs.RunningScript.my_message_log = self.saved_log
        self.rs.RunningScript.instance = self.saved_instance
        self.tmp.cleanup()

    def test_tolerates_log_dir_created_by_another_script(self):
        # Scripts started at the same time race to create tmp/script_logs. The
        # loser sees it missing, then finds it exists when it creates it.
        os.makedirs(os.path.join(self.tmp.name, "tmp", "script_logs"))
        with (
            patch.object(self.rs, "RAILS_ROOT", self.tmp.name),
            patch.object(self.rs.os.path, "exists", return_value=False),
            patch.object(self.rs, "MessageLog") as message_log,
        ):
            self.assertIs(self.rs.RunningScript.message_log(), message_log.return_value)


if __name__ == "__main__":
    unittest.main()
