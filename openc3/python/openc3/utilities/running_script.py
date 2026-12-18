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

import glob
import os
import threading
import warnings
from typing import Any

from openc3.models.script_status_model import ScriptStatusModel
from openc3.script.storage import (
    _get_download_url,
    _get_storage_file,
)
from openc3.script.suite_runner import SuiteRunner
from openc3.top_level import add_to_search_path, get_class_from_module
from openc3.utilities.bucket_utilities import BucketUtilities
from openc3.utilities.string import (
    build_timestamped_filename,
    filename_to_class_name,
    filename_to_module,
)


SCRIPT_API = "script-api"
# See running_script.rb for the rationale: per-script events are mirrored into a
# short-lived Redis stream so RunningScriptChannel can serve the backlog + live
# from a single source. MAXLEN bounds memory; the TTL is refreshed on every
# write so the stream is auto-removed by Redis shortly after the last event.
RUNNING_SCRIPT_CHANNEL_PREFIX = "running-script-channel:"
RUNNING_SCRIPT_REPLAY_MAXLEN = 1000
RUNNING_SCRIPT_REPLAY_TTL = 86400  # seconds
# Flush the replay queue quickly so live output/state stays near real-time while
# remaining non-blocking. Applied via set_update_interval in RunningScript's
# __init__ so it only affects this (running script) process.
RUNNING_SCRIPT_REPLAY_FLUSH_INTERVAL = 0.1  # seconds
# Output lines published so far to each replay stream. Every entry records the
# count before and after it (lines_before, lines_after). MAXLEN can trim entries
# before RunningScriptReplayThread reads them when a fast script writes more
# than MAXLEN entries in one queue flush, so a reader that sees lines_before
# above the last lines_after it read knows exactly how many lines it missed.
# Each script runs in its own process, so this process is the only writer to
# its stream.
RUNNING_SCRIPT_REPLAY_LINES: dict[str, int] = {}
# Held while counting and queueing so stream order matches the counts
RUNNING_SCRIPT_REPLAY_LOCK = threading.Lock()


def running_script_output_line_count(data: dict[str, Any]) -> int:
    """Count the output lines an event adds to Script Messages.

    Script Messages splits on newlines and skips blank lines. Anything that
    isn't a string is shown as one line.

    Args:
        data: The event published to the running script channel.

    Returns:
        The number of lines Script Messages shows for the event, 0 if it isn't
        output.
    """
    if str(data.get("type")) != "output":
        return 0
    line = data.get("line")
    if line is None:
        return 0
    if not isinstance(line, str):
        return 1
    return sum(1 for text in line.split("\n") if text)


def running_script_publish(channel_name, data):
    stream_name = ":".join([SCRIPT_API, channel_name])
    Store.publish(stream_name, json.dumps(data))


def running_script_anycable_publish(channel_name: str, data: dict[str, Any]) -> None:
    """Publish a Script Runner event to the frontend.

    Events for a running script go to its replay stream. Each entry holds the
    event JSON as "data" and the script's cumulative output line count before
    and after the event as "lines_before" and "lines_after", so a reader can
    tell how many output lines are missing when entries are trimmed or dropped.
    The replay write is best-effort: a failure is ignored so it can never affect
    the script. Events for other channels are broadcast over AnyCable pub/sub.

    Args:
        channel_name: The AnyCable channel, e.g. "running-script-channel:42".
        data: The event to publish, e.g. {"type": "output", "line": "text"}.
    """
    data_json = json.dumps(data)
    if channel_name.startswith(RUNNING_SCRIPT_CHANNEL_PREFIX):
        # Per-script events are delivered to the frontend by RunningScriptChannel
        # tailing this replay stream (backlog + live from a single ordered
        # source), so they are NOT broadcast over anycable pub/sub -- doing both
        # would deliver every message twice. Queued (EphemeralStoreQueued) so the
        # script never blocks on Redis; best-effort so a replay failure can never
        # affect script execution. Topic (read by the channel) uses EphemeralStore.
        try:
            replay_key = f"{channel_name}:replay"
            with RUNNING_SCRIPT_REPLAY_LOCK:
                lines_before = RUNNING_SCRIPT_REPLAY_LINES.get(replay_key, 0)
                lines_after = lines_before + running_script_output_line_count(data)
                RUNNING_SCRIPT_REPLAY_LINES[replay_key] = lines_after
                msg_hash = {"data": data_json, "lines_before": lines_before, "lines_after": lines_after}
                EphemeralStoreQueued.instance().write_topic(
                    replay_key, msg_hash, "*", RUNNING_SCRIPT_REPLAY_MAXLEN, True
                )
            EphemeralStoreQueued.instance().expire(replay_key, RUNNING_SCRIPT_REPLAY_TTL)
        except Exception:
            pass  # never let a replay failure affect script execution
    else:
        # Other channels (all-scripts, etc.) are still delivered live over pub/sub.
        stream_name = ":".join([SCRIPT_API, channel_name])
        stream_data = {"stream": stream_name, "data": data_json}
        Store.publish("__anycable__", json.dumps(stream_data))


# sleep in a script - returns true if canceled mid sleep
def _openc3_script_sleep(sleep_time=None):
    if openc3.script.DISCONNECT:
        return True
    RunningScript.instance.update_running_script_store("waiting")

    if RunningScript.instance.use_instrumentation:
        running_script_anycable_publish(
            f"running-script-channel:{RunningScript.instance.id()}",
            {
                "type": "line",
                "filename": RunningScript.instance.current_filename(),
                "line_no": RunningScript.instance.current_line_number(),
                "state": "waiting",
            },
        )

    if sleep_time is None:  # Handle infinite wait
        sleep_time = 30000000
    if sleep_time > 0.0:
        end_time = _time.time() + sleep_time
        count = 0
        while _time.time() < end_time:
            _time.sleep(0.01)
            count += 1
            if RunningScript.instance.use_instrumentation and (count % 100) == 0:  # Approximately Every Second
                running_script_anycable_publish(
                    f"running-script-channel:{RunningScript.instance.id()}",
                    {
                        "type": "line",
                        "filename": RunningScript.instance.current_filename(),
                        "line_no": RunningScript.instance.current_line_number(),
                        "state": "waiting",
                    },
                )

            if RunningScript.instance.pause:
                RunningScript.instance.perform_pause()
                return True

            if RunningScript.instance.check_and_clear_go():
                return True

            if RunningScript.instance.stop:
                raise StopScriptError
    return False


import openc3.script.api_shared


openc3.script.api_shared.openc3_script_sleep = _openc3_script_sleep

import ast
import json
import re
import sys
import time
import traceback
import uuid
from datetime import datetime as cdatetime
from datetime import timezone
from io import StringIO
from threading import Lock

import openc3.utilities.target_file_importer  # DO NOT REMOVE - Makes import target lib work
from openc3.environment import *
from openc3.io.stderr import Stderr
from openc3.io.stdout import Stdout
from openc3.script.exceptions import CheckError, SkipScriptError, StopScriptError
from openc3.script.suite import Group
from openc3.tools.test_runner.test import SkipTestCase
from openc3.top_level import kill_thread
from openc3.utilities.logger import Logger, default_level
from openc3.utilities.message_log import MessageLog
from openc3.utilities.script_instrumentor import ScriptInstrumentor
from openc3.utilities.script_message_signing import sign as sign_control_message
from openc3.utilities.sleeper import Sleeper
from openc3.utilities.store import Store
from openc3.utilities.store_queued import EphemeralStoreQueued
from openc3.utilities.target_file import TargetFile


# This is to deconflict with the python `time` module so that user scripts
# can do `from time import time` instead of just `import time`.
_time = time


# Define all the user input methods used in scripting which we need to broadcast to the frontend
# Note: This list matches the list in run_script.rb:151
# These are implemented as command line versions in openc3/script/__init__.py
SCRIPT_METHODS = [
    "ask",
    "ask_string",
    "message_box",
    "vertical_message_box",
    "combo_box",
    "check_box",
    "prompt",
    "prompt_for_hazardous",
    "prompt_for_critical_cmd",
    "metadata_input",
    "open_file_dialog",
    "open_files_dialog",
    "open_bucket_dialog",
]


def running_script_method(method, *args, **kwargs):
    if method == "metadata_input":
        # stacklevel=3 skips this function and the generated wrapper to point at the script
        warnings.warn(
            "metadata_input is deprecated, use the user input methods followed by inject_tlm. "
            "See https://docs.openc3.com/docs/guides/metadata",
            FutureWarning,
            stacklevel=3,
        )
    while True:
        if RunningScript.instance:
            str_args = []
            for value in args:
                str_args.append(repr(value))
            RunningScript.instance.scriptrunner_puts(f"{method}({', '.join(str_args)})")
            prompt_id = str(uuid.uuid1())
            RunningScript.instance.perform_wait({"method": method, "id": prompt_id, "args": args, "kwargs": kwargs})
            user_input = RunningScript.instance.user_input
            # All ask and prompt dialogs should include a 'Cancel' button
            # If they cancel we wait so they can potentially stop
            if user_input == "COSMOS__CANCEL":
                RunningScript.instance.perform_pause()
            else:
                if method == "open_bucket_dialog":
                    bucket = user_input["bucket"]
                    path = user_input["path"]
                    the_filename = user_input["filename"]
                    # Path from bucket dialog already includes scope prefix (e.g. DEFAULT/targets/...)
                    # _get_storage_file prepends scope, so strip it from the path to avoid doubling
                    scope = RunningScript.instance.scope()
                    if path.startswith(f"{scope}/"):
                        path = path[len(scope) + 1 :]
                    file = _get_storage_file(path, bucket=bucket, scope=scope)
                    file._filename = the_filename
                    file._bucket = bucket
                    file._bucket_path = user_input["path"]

                    def filename(self):
                        return self._filename

                    def bucket_name(self):
                        return self._bucket

                    def bucket_path(self):
                        return self._bucket_path

                    type(file).filename = filename
                    type(file).bucket = bucket_name
                    type(file).bucket_path = bucket_path
                    return file
                elif "open_file" in method:
                    files = []
                    for the_filename in user_input:
                        file = _get_storage_file(f"tmp/{the_filename}", scope=RunningScript.instance.scope())
                        file._filename = the_filename
                        files.append(file)

                    def filename(self):
                        return self._filename

                    type(files[0]).filename = filename

                    if method == "open_file_dialog":  # Simply return the only file
                        files = files[0]
                    return files
                elif method == "prompt_for_critical_cmd":
                    if user_input == "REJECTED":
                        raise RuntimeError("Critical Cmd Rejected")
                    return user_input
                else:
                    return user_input
        else:
            raise RuntimeError("Script input method called outside of running script")


for method in SCRIPT_METHODS:
    code = f"def {method}(*args, **kwargs):\n    return running_script_method('{method}', *args, **kwargs)"
    function = compile(code, "<string>", "exec")
    exec(function, globals())
    setattr(openc3.script, method, globals()[method])

from openc3.script import *


rails_root = os.getenv("RAILS_ROOT")
if rails_root is not None:
    RAILS_ROOT = rails_root
else:
    RAILS_ROOT = os.path.abspath(os.path.join(__file__, "../.."))


class RunningScript:
    class InvalidStartLineError(RuntimeError):
        """Goto, Run From Line, or Execute Selection can't start at the requested line,
        for example a line past the end of the file or inside a method or block"""

    class GotoReturnError(StopScriptError):
        """Raised when a goto finishes the rest of a file that was called with start().

        It unwinds the file's original run so start() returns to its caller, which keeps
        running instead of the whole script stopping.
        """

        def __init__(self, procedure_name: str) -> None:
            """Create the error for the started file the goto finished.

            Args:
                procedure_name: The file the goto ran, without the '*' modified marker.
            """
            super().__init__(f"Goto completed {procedure_name}")
            self.procedure_name = procedure_name

    @staticmethod
    def validate_partial_script(
        text: str, partial_text: str, filename: str, line_no: int, end_line_no: int | None
    ) -> None:
        """Check that the slice Goto or Execute Selection will run can run on its own.

        Goto and Execute Selection run a slice of the file as its own code. Explain a
        slice that can't run on its own instead of raising a confusing SyntaxError. A whole
        file that doesn't parse is left to the normal SyntaxError. Uses compile rather than
        ast.parse because only the compiler reports a slice with 'return' outside a function
        or 'break' outside a loop.

        Args:
            text: The whole file.
            partial_text: The slice that will run.
            filename: The file name, used in the error message.
            line_no: The first line of the slice (1-based).
            end_line_no: The last line of an Execute Selection, or None for Goto / Run From Line.

        Raises:
            RunningScript.InvalidStartLineError: The slice can't run on its own, or a Goto
                starts inside a method.
        """
        if end_line_no is None:
            RunningScript.validate_goto_outside_def(text, filename, line_no)
        try:
            compile(partial_text, filename, "exec", dont_inherit=True)
            return
        except SyntaxError:
            pass
        try:
            compile(text, filename, "exec", dont_inherit=True)
        except SyntaxError:
            return
        if end_line_no is not None:
            raise RunningScript.InvalidStartLineError(
                f"Cannot run lines {line_no}-{end_line_no} of {filename}: the selection starts or ends inside "
                "a method or block (def, if, for, try...). Select complete statements instead and right-click Execute Selection."
            )
        raise RunningScript.InvalidStartLineError(
            f"Cannot start at line {line_no} of {filename}: it is inside a method or block (def, for, try...) "
            "that starts above it, and the script can't run on its own from there. "
            "Use Step to move through a method or right-click Execute Selection."
        )

    @staticmethod
    def validate_goto_outside_def(text: str, filename: str, line_no: int) -> None:
        """Refuse a Goto or Run From Line that starts inside a method body.

        Goto runs from line_no to the end of the file as top level code. Started inside
        a method body, the rest of the body runs outside the method and the method never
        returns to its caller, so refuse it like Ruby does. Lines inside if and loop bodies
        are still allowed. A file that doesn't parse is left to the normal SyntaxError.

        Args:
            text: The whole file.
            filename: The file name, used in the error message.
            line_no: The line the goto starts at (1-based).

        Raises:
            RunningScript.InvalidStartLineError: line_no is inside a def or async def body.
        """
        try:
            tree = ast.parse(text, filename)
        except SyntaxError:
            return
        for node in ast.walk(tree):
            # lineno is the def line (decorators come before it), so the def itself is allowed
            if (
                isinstance(node, ast.FunctionDef | ast.AsyncFunctionDef)
                and node.end_lineno is not None
                and node.lineno < line_no <= node.end_lineno
            ):
                raise RunningScript.InvalidStartLineError(
                    f"Cannot start at line {line_no} of {filename}: it is inside the method '{node.name}' "
                    f"that starts at line {node.lineno}. Goto can only move to a line outside any method. "
                    "Use Step to move through a method or right-click Execute Selection."
                )

    # Matches the following test cases:
    # class MySuite(TestSuite)
    # class MySuite(Suite)
    PYTHON_SUITE_REGEX = re.compile(r"class\s+\w+\s*\(\s*(Suite|TestSuite)\s*\)")

    # Can't use isoformat because it appends "+00:00" instead of "Z"
    STRFTIME_FORMAT = "%Y-%m-%dT%H:%M:%S.%fZ"

    instance = None

    # In-memory HMAC key for signing/verifying control channel messages.
    # Set by run_script.py from stdin; never written to env or disk.
    signing_key = None

    def id(self):
        return self.script_status.id

    def scope(self):
        return self.script_status.scope

    def filename(self):
        return self.script_status.filename

    def current_filename(self):
        return self.script_status.current_filename

    def current_line_number(self):
        return self.script_status.line_no

    my_message_log = None
    run_thread = None
    breakpoints = {}
    line_delay = 0.1
    max_output_characters = 50000
    instrumented_cache = {}
    file_cache = {}
    output_thread = None
    pause_on_error = True
    # Guards execute_while_paused_info, which the debug thread sets and the run thread takes
    execute_while_paused_lock = Lock()
    error = None
    output_sleeper = Sleeper()
    cancel_output = False
    manual = True

    @classmethod
    def message_log(cls):
        if cls.my_message_log:
            return cls.my_message_log

        if cls.instance:
            scope = cls.instance.scope()
            basename = os.path.splitext(os.path.basename(cls.instance.filename()))[0]
            regex = re.compile(r"(\s|\W)")
            tags = [re.sub(regex, "_", basename)]
        else:
            scope = OPENC3_SCOPE
            tags = []

        log_dir = os.path.join(RAILS_ROOT, "tmp", "script_logs")
        # exist_ok since scripts started together race to create it
        os.makedirs(log_dir, exist_ok=True)

        cls.my_message_log = MessageLog("sr", log_dir, tags=tags, scope=scope)
        return cls.my_message_log

    def __init__(self, script_status: ScriptStatusModel) -> None:
        """Set up the running script and make it the active instance.

        Args:
            script_status: The status model of the script to run.
        """
        RunningScript.instance = self
        # Flush the replay queue (used by running_script_anycable_publish) quickly
        # so live output/state stays near real-time. Set explicitly here so the
        # interval is applied even if the queue instance was already created.
        # Only affects this running-script process.
        EphemeralStoreQueued.instance().set_update_interval(RUNNING_SCRIPT_REPLAY_FLUSH_INTERVAL)
        self.script_status = script_status
        self.script_status.pid = os.getpid()
        self.user_input = ""
        self.prompt_id = None
        self.line_offset = 0
        self.output_io = StringIO("")
        self.capturing_output = False
        self.executing_selection = False
        # Files currently running from start() calls, innermost last. Goto uses it
        # to return to the caller when it finishes one of them.
        self.start_stack = []
        self.output_io_mutex = Lock()
        self.continue_after_error = True
        self.debug_text = None
        self.debug_history = []
        self.debug_code_completion = None
        self.top_level_instrumented_cache = None
        self.output_time = cdatetime.now(timezone.utc).strftime(RunningScript.STRFTIME_FORMAT)
        self.output_time_value = _time.time()
        self.script_globals = globals()
        self.suite_report = None

        self.initialize_variables()
        self.update_running_script_store("init")
        self.redirect_io()  # Redirect stdout and stderr
        self.mark_breakpoints(self.script_status.filename)
        if script_status.disconnect:
            openc3.script.disconnect_script()

        for path in glob.glob("/gems/gems/**/lib"):
            add_to_search_path(path, True)

        self.script_engine = None
        if self.script_status.script_engine:
            klass = get_class_from_module(
                filename_to_module(self.script_status.script_engine),
                filename_to_class_name(self.script_status.script_engine),
            )
            self.script_engine = klass(self)

        # Retrieve file
        self.body = TargetFile.body(self.script_status.scope, self.script_status.filename)
        if not self.body:
            raise RuntimeError(f"Unable to retrieve: {self.script_status.filename} in scope {self.script_status.scope}")
        else:
            self.body = self.body.decode()
        breakpoints = []
        if self.script_status.filename in RunningScript.breakpoints:
            my_breakpoints = RunningScript.breakpoints[self.script_status.filename]
            for key in my_breakpoints:
                breakpoints.append(key - 1)  # -1 because frontend lines are 0-indexed
        running_script_anycable_publish(
            f"running-script-channel:{RunningScript.instance.id()}",
            {
                "type": "file",
                "filename": self.script_status.filename,
                "scope": self.script_status.scope,
                "text": self.body,
                "breakpoints": breakpoints,
            },
        )
        if self.script_status.script_engine is None and self.PYTHON_SUITE_REGEX.findall(self.body):
            # Call load_utility to parse the suite and allow for individual methods to be executed
            load_utility(self.script_status.filename)

            # Process the suite file in this context so we can load it
            SuiteRunner.build_suites(from_globals=globals())

    # Called to update the running script state every time the state or current_line_number changes
    def update_running_script_store(self, state=None):
        if state:
            self.script_status.state = state
        self.script_status.update(queued=True)

    def parse_options(self, options):
        settings = {}
        if "manual" in options:
            settings["Manual"] = True
            RunningScript.manual = True
        else:
            settings["Manual"] = False
            RunningScript.manual = False

        if "pauseOnError" in options:
            settings["Pause on Error"] = True
            RunningScript.pause_on_error = True
        else:
            settings["Pause on Error"] = False
            RunningScript.pause_on_error = False

        if "continueAfterError" in options:
            settings["Continue After Error"] = True
            self.continue_after_error = True
        else:
            settings["Continue After Error"] = False
            self.continue_after_error = False

        if "abortAfterError" in options:
            settings["Abort After Error"] = True
            Group.abort_on_exception = True
        else:
            settings["Abort After Error"] = False
            Group.abort_on_exception = False

        if "loop" in options:
            settings["Loop"] = True
        else:
            settings["Loop"] = False

        if "breakLoopOnError" in options:
            settings["Break Loop On Error"] = True
        else:
            settings["Break Loop On Error"] = False

        SuiteRunner.settings = settings

    # Let the script continue pausing if in step mode (continue cannot be method name)
    def do_continue(self):
        self.go = True
        if self.step:
            self.pause = True

    # Sets step mode and lets the script continue but with pause set
    def do_step(self):
        running_script_anycable_publish(
            f"running-script-channel:{RunningScript.instance.id()}",
            {
                "type": "step",
                "filename": self.script_status.current_filename,
                "line_no": self.script_status.line_no,
                "state": self.script_status.state,
            },
        )
        self.step = True
        self.go = True
        self.pause = True

    # Clears step mode and lets the script continue
    def do_go(self):
        self.step = False
        self.go = True
        self.pause = False

    def check_and_clear_go(self):
        temp = self.go
        self.go = False
        return temp

    def do_pause(self):
        self.pause = True
        self.go = False

    def do_stop(self):
        if RunningScript.run_thread:
            self.stop = True
            self.script_status.end_time = (
                cdatetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")
            )
            self.update_running_script_store("stopped")
            kill_thread(self, RunningScript.run_thread)
            RunningScript.run_thread = None

    def clear_prompt(self):
        # Allow things to continue once the prompt is cleared
        running_script_anycable_publish(
            f"running-script-channel:{RunningScript.instance.id()}",
            {"type": "script", "prompt_complete": self.prompt_id},
        )
        self.prompt_id = None

    # Private methods

    def graceful_kill(self):
        self.stop = True

    def initialize_variables(self) -> None:
        """Reset the run state (pause, step, goto, start stack, ...) for a new run."""
        RunningScript.error = None
        self.go = False
        self.pause = False
        self.step = False
        self.stop = False
        self.retry_needed = False
        self.use_instrumentation = True
        self.call_stack = []
        self.pre_line_time = _time.time()
        self.exceptions = None
        self.script_binding = [{}, {}]
        self.inline_eval = None
        self.script_status.current_filename = self.script_status.filename
        self.script_status.line_no = 0
        self.current_file = None
        self.execute_while_paused_info = None
        self.executing_selection = False
        self.start_stack = []

    def unique_filename(self):
        if self.script_status.filename and self.script_status.filename != "":
            return self.script_status.filename
        else:
            return "Untitled" + str(RunningScript.instance.id())

    def stop_message_log(self):
        metadata = {
            "id": self.script_status.id,
            "user": self.script_status.username,
            "scriptname": self.unique_filename(),
        }
        if RunningScript.my_message_log:
            self.script_status.log = RunningScript.my_message_log.stop(True, metadata=metadata)
            self.script_status.update()
        RunningScript.my_message_log = None

    def text(self):
        return self.body

    def do_retry_needed(self):
        self.retry_needed = True

    def run(self):
        if self.script_status.suite_runner is not None:
            # Normalize the received dict through the shared helper so options/
            # method defaults and validation match what openc3cli and the GUI build.
            sr = SuiteRunner.build_options(
                suite=self.script_status.suite_runner.get("suite"),
                group=self.script_status.suite_runner.get("group"),
                script=self.script_status.suite_runner.get("script"),
                method=self.script_status.suite_runner.get("method"),
                options=self.script_status.suite_runner.get("options"),
            )
            self.parse_options(sr["options"])
            if "script" in sr:
                self.run_text(
                    f"from openc3.script.suite_runner import SuiteRunner\nSuiteRunner.start({sr['suite']}, {sr['group']}, '{sr['script']}')",
                    initial_filename="SCRIPTRUNNER",
                )
            elif "group" in sr:
                self.run_text(
                    f"from openc3.script.suite_runner import SuiteRunner\nSuiteRunner.{sr['method']}({sr['suite']}, {sr['group']})",
                    initial_filename="SCRIPTRUNNER",
                )
            else:
                self.run_text(
                    f"from openc3.script.suite_runner import SuiteRunner\nSuiteRunner.{sr['method']}({sr['suite']})",
                    initial_filename="SCRIPTRUNNER",
                )
        else:
            if self.script_status.start_line_no != 1 or self.script_status.end_line_no is not None:
                self.run_text("", initial_filename="SCRIPTRUNNER")
            else:
                self.run_text(self.body)

    @classmethod
    def instrument_script(cls, text, filename, line_offset=0, cache=True):
        if cache and filename and filename != "":
            cls.file_cache[filename] = text

        parsed = ast.parse(text)
        tree = ScriptInstrumentor(filename, line_offset).visit(parsed)
        # Normal Python code is run with mode='exec' whose root is ast.Module
        result = compile(tree, filename=filename, mode="exec")
        return result

    def pre_line_instrumentation(self, filename, line_number, global_variables, local_variables):
        self.pre_line_time = _time.time()
        self.script_binding = [global_variables, local_variables]
        self.script_status.current_filename = filename
        self.script_status.line_no = line_number
        if self.use_instrumentation:
            # Clear go
            self.go = False

            # Handle stopping mid-script if necessary
            if self.stop:
                raise StopScriptError

            # Handle a goto requested while running
            self.check_execute_while_paused(pause=False)

            self.handle_potential_tab_change(filename)

            line_number = line_number + self.line_offset
            detail_string = None
            if filename:
                detail_string = os.path.basename(filename) + ":" + str(line_number)
                Logger.detail_string = detail_string

            self.update_running_script_store("running")
            running_script_anycable_publish(
                f"running-script-channel:{RunningScript.instance.id()}",
                {
                    "type": "line",
                    "filename": self.script_status.current_filename,
                    "line_no": self.script_status.line_no,
                    "state": self.script_status.state,
                },
            )
            self.handle_pause(filename, line_number)
            self.handle_line_delay()

    def post_line_instrumentation(self, filename, line_number):
        if self.use_instrumentation:
            line_number = line_number + self.line_offset
            self.handle_output_io(filename, line_number)

    def exception_instrumentation(self, filename: str, line_number: int) -> bool | None:
        """Handle the exception a script line raised. Call it from an except block.

        Args:
            filename: The file the line is in.
            line_number: The line number within the running text.

        Returns:
            True if the user asked to retry the line, False or None otherwise.

        Raises:
            StopScriptError: Re-raised, including subclasses like GotoReturnError, as is
                SkipScriptError, SkipTestCase, and any exception when instrumentation is off.
        """
        exc_type, exc_value, exc_traceback = sys.exc_info()
        if (
            # issubclass so subclasses like GotoReturnError unwind rather than error
            # SkipTestCase is DEPRECATED but still valid
            (exc_type is not None and issubclass(exc_type, (StopScriptError, SkipScriptError, SkipTestCase)))
            or not self.use_instrumentation
        ):
            raise exc_value
        elif not exc_value == RunningScript.error:
            line_number = line_number + self.line_offset
            return self.handle_exception(exc_type, exc_value, exc_traceback, False, filename, line_number)
        # The error was already handled, so there's nothing to retry
        return None

    def perform_wait(self, prompt):
        self.mark_waiting()
        self.wait_for_go_or_stop(prompt=prompt)

    def perform_pause(self):
        self.mark_paused()
        self.wait_for_go_or_stop()

    def perform_breakpoint(self, filename, line_number):
        self.mark_breakpoint()
        self.scriptrunner_puts(f"Hit Breakpoint at {filename}:{line_number}")
        self.handle_output_io(filename, line_number)
        self.wait_for_go_or_stop()

    @staticmethod
    def normalize_debug_goto(debug_text):
        """The debug prompt accepts goto in any case and without parentheses:
        GOTO 32, Goto(32), goto "other.py", 12. Returns the text as a call to the
        goto script API, or None if the text is not a goto."""
        text = debug_text.strip()
        match = re.match(r"goto(?=[\s(]|$)", text, re.IGNORECASE)
        if not match:
            return None
        args = text[4:].strip()
        if args.startswith("(") and args.endswith(")"):
            return "goto" + args
        return f"goto({args})"

    def debug(self, debug_text):
        try:
            self.handle_output_io()

            # GOTO 32 and Goto(32) call the goto script API, which hands off to
            # execute_while_paused because debug doesn't run on the run thread
            goto_text = RunningScript.normalize_debug_goto(debug_text)
            if goto_text:
                debug_text = goto_text

            use_script_engine = False
            extension = str(os.path.splitext(self.current_filename())[1]).lower()
            if self.script_engine and extension != ".py" and not goto_text:
                use_script_engine = True

            if not use_script_engine:
                if self.script_binding:
                    # Check for accessing an instance variable or local
                    if debug_text.split(".")[0] in self.script_binding[1]:  # In local variables
                        debug_text = f"print({debug_text})"  # Automatically add print to print it
                    exec(
                        debug_text,
                        self.script_binding[0],
                        self.script_binding[1],
                    )
                else:
                    exec(debug_text, self.script_globals)
            else:
                self.script_engine.debug(debug_text)

            self.handle_output_io()
        except Exception as error:
            Logger.error(error.__class__.__name__ + " : " + str(error))
            self.handle_output_io()

    @classmethod
    def set_breakpoint(cls, filename, line_number):
        if filename not in cls.breakpoints:
            cls.breakpoints[filename] = {}
        cls.breakpoints[filename][line_number] = True

    @classmethod
    def clear_breakpoint(cls, filename, line_number):
        if filename not in cls.breakpoints:
            cls.breakpoints[filename] = {}
        if line_number in cls.breakpoints[filename]:
            del cls.breakpoints[filename][line_number]

    @classmethod
    def clear_breakpoints(cls, filename=None):
        if filename is None or filename == "":
            cls.breakpoints = {}
        else:
            if filename in cls.breakpoints:
                del cls.breakpoints[filename]

    def current_backtrace(self):
        trace = []
        if RunningScript.run_thread:
            for filename, lineno, name, line in traceback.extract_stack(
                sys._current_frames()[RunningScript.run_thread.ident]
            ):
                # next if line.include?(OpenC3::PATH)    # Ignore OpenC3 internals
                # next if line.include?('lib/ruby/gems') # Ignore system gems
                # next if line.include?('app/models/running_script') # Ignore this file
                trace.append(f"{filename}:{lineno}:{name}:{line}")
        return trace

    # bind_variables of None binds only when filename is the currently running file
    def execute_while_paused(self, filename, line_no=1, end_line_no=None, bind_variables=None):
        state = self.script_status.state
        if end_line_no is None and self.executing_selection:
            # A goto inside Execute Selection would end the whole script when it completes
            self.scriptrunner_puts("Cannot goto while Execute Selection is running")
        elif end_line_no is None and state == "running" and not self.use_instrumentation:
            # The goto would wait for the next instrumented line, which may be far away
            self.scriptrunner_puts("Cannot goto while instrumentation is disabled")
        # Goto while running jumps at the start of the next line (see pre_line_instrumentation)
        elif state in ("paused", "error", "breakpoint") or (state == "running" and end_line_no is None):
            with RunningScript.execute_while_paused_lock:
                self.execute_while_paused_info = {
                    "filename": filename,
                    "line_no": line_no,
                    "end_line_no": end_line_no,
                    "bind_variables": bind_variables,
                }
        else:
            self.scriptrunner_puts(
                "Cannot execute selection unless script is paused, breakpoint, or in error state. "
                "Cannot goto unless script is running, paused, breakpoint, or in error state."
            )

    def scriptrunner_puts(self, string: str, color: str = "BLACK") -> None:
        """Write a timestamped Script Runner status line to the script's output.

        The line goes to the real stdout and to clients watching the script.
        While output is being captured it is also written to the message log
        and flushed right away, so the log file on disk stays current.

        Args:
            string: The text of the line, without the timestamp prefix
            color: Color the browser shows the line in
        """
        line_to_write = (
            cdatetime.now(timezone.utc).strftime(RunningScript.STRFTIME_FORMAT) + " (SCRIPTRUNNER): " + string
        )
        # Write to the real stdout rather than sys.stdout. While a script runs
        # sys.stdout also feeds output_io, so handle_output_io would publish this
        # line a second time. Log it directly instead so the message log still has it.
        print(line_to_write, file=Stdout.STDOUT, flush=True)
        if getattr(self, "capturing_output", False):
            self.message_log().write(line_to_write + "\n", True)
        running_script_anycable_publish(
            f"running-script-channel:{self.script_status.id}",
            {"type": "output", "line": line_to_write, "color": color},
        )

    @classmethod
    def script_get_breakpoints(cls, scope, name):
        breakpoints = Store.hget(
            f"{scope}__script-breakpoints", TargetFile.strip_modified(name)
        )  # Remove '*' that indicates modified
        if breakpoints:
            return json.loads(breakpoints)
        return []

    def handle_output_io(self, filename: str | None = None, line_number: int | None = None) -> None:
        """Publish captured script output and write it to the message log.

        Does nothing until the captured output ends in a newline. Each line is
        prefixed with a timestamp and the file and line it came from. The lines
        are written to the message log and flushed right away, so the log file
        on disk stays current while the script is paused or waiting.

        Args:
            filename: Script file the output came from. Defaults to the
                script's current file.
            line_number: Line the output came from. Defaults to the script's
                current line.
        """
        if not filename:
            filename = self.script_status.current_filename
        if not line_number:
            line_number = self.script_status.line_no
        self.output_time = cdatetime.now(timezone.utc).strftime(RunningScript.STRFTIME_FORMAT)
        self.output_time_value = _time.time()
        string = self.output_io.getvalue()
        self.output_io.truncate(0)
        self.output_io.seek(0)
        if len(string) > 0 and string[-1] == "\n":
            time_formatted = self.output_time
            color = "BLACK"
            lines_to_write = ""
            out_line_number = str(line_number)
            if filename:
                out_filename = os.path.basename(filename)

            # Build each line to write
            for _line_count, out_line in enumerate(string.splitlines()):
                out_line = out_line.rstrip()
                try:
                    json_hash = json.loads(out_line)
                    if "@timestamp" in json_hash:
                        time_formatted = json_hash["@timestamp"]
                    if "log" in json_hash:
                        out_line = json_hash["log"]
                    if "message" in json_hash:
                        out_line = json_hash["message"]
                except Exception:
                    # Regular output
                    pass

                if len(out_line) >= 25 and out_line[0:2] == "20" and out_line[10] == " " and out_line[26:28] == " (":
                    line_to_write = out_line
                else:
                    if filename:
                        line_to_write = time_formatted + f" ({out_filename}:{out_line_number}): " + out_line
                    else:
                        line_to_write = time_formatted + " (SCRIPTRUNNER): " + out_line
                        color = "BLUE"
                lines_to_write = lines_to_write + line_to_write + "\n"

            if len(lines_to_write) > RunningScript.max_output_characters:
                # We want the full @@max_output_characters so don't subtract the additional "ERROR: ..." text
                published_lines = lines_to_write[0 : RunningScript.max_output_characters]
                published_lines = (
                    published_lines
                    + f"\nERROR: Too much to publish. Truncating {len(lines_to_write)} characters of output to {RunningScript.max_output_characters} characters.\n"
                )
            else:
                published_lines = lines_to_write

            running_script_anycable_publish(
                f"running-script-channel:{self.script_status.id}",
                {"type": "output", "line": published_lines, "color": color},
            )
            # Add to the message log. Flush so the file on disk stays current
            # while the script is paused or waiting, not only when the log is stopped.
            self.message_log().write(lines_to_write, True)

    def wait_for_go_or_stop(self, error=None, prompt=None):
        count = -1
        self.go = False
        if prompt:
            self.prompt_id = prompt["id"]
        while not self.go and not self.stop:
            if prompt:
                self.discard_goto_during_prompt()
            else:
                self.check_execute_while_paused()
            _time.sleep(0.01)
            count += 1
            if count % 100 == 0:  # Approximately Every Second
                running_script_anycable_publish(
                    f"running-script-channel:{self.script_status.id}",
                    {
                        "type": "line",
                        "filename": self.script_status.current_filename,
                        "line_no": self.script_status.line_no,
                        "state": self.script_status.state,
                    },
                )
                if prompt:
                    running_script_anycable_publish(
                        f"running-script-channel:{self.script_status.id}",
                        {
                            "type": "script",
                            "method": prompt["method"],
                            "prompt_id": prompt["id"],
                            "args": prompt["args"],
                            "kwargs": prompt["kwargs"],
                        },
                    )
        if prompt:
            self.clear_prompt()
        RunningScript.instance.prompt_id = None
        self.go = False
        self.mark_running()
        if self.stop:
            raise StopScriptError
        if error and not self.continue_after_error:
            raise error

    def wait_for_go_or_stop_or_retry(self, error=None):
        count = 0
        self.go = False
        while not self.go and not self.stop and not self.retry_needed:
            self.check_execute_while_paused()
            _time.sleep(0.01)
            count += 1
            if (count % 100) == 0:  # Approximately Every Second
                running_script_anycable_publish(
                    f"running-script-channel:{self.script_status.id}",
                    {
                        "type": "line",
                        "filename": self.script_status.current_filename,
                        "line_no": self.script_status.line_no,
                        "state": self.script_status.state,
                    },
                )
        self.go = False
        self.mark_running()
        if self.stop:
            raise StopScriptError
        if error and not self.continue_after_error:
            raise error

    # pause=True (the default) lands a goto paused on its line so the user can inspect
    # it before Step or Go. pre_line_instrumentation passes False to jump while running.
    def check_execute_while_paused(self, pause=True):
        info = self.take_execute_while_paused_info()
        if info is not None:
            filename = info.get("filename")
            bind_variables = info.get("bind_variables")
            if bind_variables is None:
                bind_variables = self.script_status.current_filename == filename
            if info.get("end_line_no"):
                # Execute Selection While Paused
                state = self.script_status.state
                current_filename = self.script_status.current_filename
                line_no = self.script_status.line_no
                # Restore rather than clear because a selection can pause and run another
                previous_executing_selection = self.executing_selection
                self.executing_selection = True
                try:
                    start(
                        info.get("filename"),
                        line_no=info.get("line_no"),
                        end_line_no=info.get("end_line_no"),
                        bind_variables=bind_variables,
                    )
                finally:
                    self.executing_selection = previous_executing_selection
                # Need to restore state after returning so that the correct line will be shown in ScriptRunner
                self.script_status.state = state
                self.script_status.current_filename = current_filename
                self.script_status.line_no = line_no
                self.script_status.update(queued=True)
                running_script_anycable_publish(
                    f"running-script-channel:{self.script_status.id}",
                    {
                        "type": "line",
                        "filename": self.script_status.current_filename,
                        "line_no": self.script_status.line_no,
                        "state": self.script_status.state,
                    },
                )
            else:
                # Goto: pause before executing the first line at the new location
                previous_pause = self.pause
                if pause:
                    self.pause = True
                try:
                    start(
                        info.get("filename"),
                        line_no=info.get("line_no"),
                        bind_variables=bind_variables,
                        complete=True,
                    )
                except RunningScript.InvalidStartLineError as error:
                    # Nothing ran, so stay where we are rather than entering the error state
                    self.pause = previous_pause
                    self.scriptrunner_puts(str(error), "RED")

    def take_execute_while_paused_info(self):
        """Return the queued goto or execute selection and clear it in one step. Reading
        and clearing separately could drop one the debug thread queues in between."""
        with RunningScript.execute_while_paused_lock:
            info = self.execute_while_paused_info
            self.execute_while_paused_info = None
            return info

    def discard_goto_during_prompt(self):
        """A goto accepted while the script was running can still be queued when the
        script stops on a prompt. Running it there would leave the prompt open, so
        drop it and tell the user."""
        info = self.take_execute_while_paused_info()
        if info is None:
            return
        self.scriptrunner_puts(
            f"Goto to line {info.get('line_no')} canceled because the script is waiting on a prompt. "
            "Answer the prompt and try again.",
            "RED",
        )

    def mark_running(self):
        self.update_running_script_store("running")
        running_script_anycable_publish(
            f"running-script-channel:{self.script_status.id}",
            {
                "type": "line",
                "filename": self.script_status.current_filename,
                "line_no": self.script_status.line_no,
                "state": self.script_status.state,
            },
        )

    def mark_paused(self):
        self.update_running_script_store("paused")
        running_script_anycable_publish(
            f"running-script-channel:{self.script_status.id}",
            {
                "type": "line",
                "filename": self.script_status.current_filename,
                "line_no": self.script_status.line_no,
                "state": self.script_status.state,
            },
        )

    def mark_waiting(self):
        self.update_running_script_store("waiting")
        running_script_anycable_publish(
            f"running-script-channel:{self.script_status.id}",
            {
                "type": "line",
                "filename": self.script_status.current_filename,
                "line_no": self.script_status.line_no,
                "state": self.script_status.state,
            },
        )

    def mark_error(self):
        self.update_running_script_store("error")
        running_script_anycable_publish(
            f"running-script-channel:{self.script_status.id}",
            {
                "type": "line",
                "filename": self.script_status.current_filename,
                "line_no": self.script_status.line_no,
                "state": self.script_status.state,
            },
        )

    def mark_crashed(self):
        self.script_status.end_time = cdatetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")
        self.update_running_script_store("crashed")
        running_script_anycable_publish(
            f"running-script-channel:{self.script_status.id}",
            {
                "type": "line",
                "filename": self.script_status.current_filename,
                "line_no": self.script_status.line_no,
                "state": self.script_status.state,
            },
        )

    def mark_completed(self):
        self.script_status.end_time = cdatetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")
        self.update_running_script_store("completed")
        running_script_anycable_publish(
            f"running-script-channel:{self.script_status.id}",
            {
                "type": "line",
                "filename": self.script_status.current_filename,
                "line_no": self.script_status.line_no,
                "state": self.script_status.state,
            },
        )
        if SuiteRunner.suite_results:
            SuiteRunner.suite_results.complete()
            # context looks like the following:
            # MySuite:ExampleGroup:script_2
            # MySuite:ExampleGroup Manual Setup
            # MySuite Manual Teardown
            init_split = SuiteRunner.suite_results.context.split()
            parts = init_split[0].split(":")
            if len(parts) == 3:
                # Remove test_ or script_ because it doesn't add any info
                parts[2] = re.sub(r"^test_", "", parts[2])
                parts[2] = re.sub(r"^script_", "", parts[2])
            parts = [part[0:10] for part in parts]  # Only take the first 10 characters to prevent huge filenames
            # If the initial split on whitespace has more than 1 item it means
            # a Manual Setup or Teardown was performed. Add this to the filename.
            # NOTE: We're doing this here with a single underscore to preserve
            # double underscores as Suite, Group, Script delimiters
            if len(parts) == 2 and len(init_split) > 1:
                parts[1] += f"_{init_split[-1]}"
            elif len(parts) == 1 and len(init_split) > 1:
                parts[0] += f"_{init_split[-1]}"
            self.suite_report = SuiteRunner.suite_results.report()
            # Write out the report to a local file
            log_dir = os.path.join(RAILS_ROOT, "tmp", "script_logs")
            # exist_ok since scripts started together race to create it
            os.makedirs(log_dir, exist_ok=True)
            filename = os.path.join(log_dir, build_timestamped_filename(["sr", "__".join(parts)]))
            with open(filename, "wb") as file:
                file.write(SuiteRunner.suite_results.report().encode())
            # Generate the bucket key by removing the date underscores in the filename to create the bucket file structure
            bucket_key = os.path.join(
                f"{self.script_status.scope}/tool_logs/sr/",
                re.sub("_", "", os.path.basename(filename)[0:10]),
                os.path.basename(filename),
            )
            metadata = {
                # Note: The chars '(' and ')' are used by RunningScripts.vue to differentiate between script logs
                "id": self.script_status.id,
                "user": self.script_status.username,
                "scriptname": f"{self.script_status.current_filename} ({SuiteRunner.suite_results.context.strip()})",
            }
            thread = BucketUtilities.move_log_file_to_bucket(filename, bucket_key, metadata=metadata)
            self.script_status.report = bucket_key
            self.script_status.update(queued=True)
            # Wait for the file to get moved to S3 because after this the process will likely die
            thread.join()

        shutdown_msg = "shutdown"
        if RunningScript.signing_key:
            shutdown_msg = sign_control_message(RunningScript.signing_key, "shutdown")
        running_script_publish(f"cmd-running-script-channel:{self.script_status.id}", shutdown_msg)

    def mark_breakpoint(self):
        self.update_running_script_store("breakpoint")
        running_script_anycable_publish(
            f"running-script-channel:{self.script_status.id}",
            {
                "type": "line",
                "filename": self.script_status.current_filename,
                "line_no": self.script_status.line_no,
                "state": self.script_status.state,
            },
        )

    def run_thread_body(
        self,
        text,
        initial_filename=None,
    ):
        try:
            # Capture STDOUT and STDERR
            sys.stdout.add_stream(self.output_io)
            sys.stderr.add_stream(self.output_io)
            self.capturing_output = True

            output = f"Starting script: {os.path.basename(self.script_status.filename)}"
            if openc3.script.DISCONNECT:
                output += " in DISCONNECT mode"
            output += f", line_delay = {RunningScript.line_delay}"
            self.scriptrunner_puts(output)
            self.handle_output_io()

            # Start Output Thread
            if not RunningScript.output_thread:
                RunningScript.output_thread = threading.Thread(
                    target=RunningScript.output_thread_body, args=[self], daemon=True
                )
                RunningScript.output_thread.start()

            if self.script_status.start_line_no != 1 or self.script_status.end_line_no is not None:
                if self.script_status.end_line_no is None:
                    # Run From Line / Goto line
                    start(
                        self.script_status.filename,
                        line_no=self.script_status.start_line_no,
                        complete=True,
                    )
                else:
                    # Execute Selection
                    start(
                        self.script_status.filename,
                        line_no=self.script_status.start_line_no,
                        end_line_no=self.script_status.end_line_no,
                        complete=True,
                    )
            elif self.script_engine is not None:
                self.script_engine.run_text(text, filename=self.script_status.filename)
            else:
                if initial_filename == "SCRIPTRUNNER":
                    # Don't instrument pseudo scripts
                    instrument_filename = initial_filename
                    instrumented_script = text
                else:
                    # Instrument everything else
                    instrument_filename = self.script_status.filename
                    if initial_filename:
                        instrument_filename = initial_filename
                    instrumented_script = self.instrument_script(text, instrument_filename)

                # Execute the script
                self.pre_line_time = _time.time()
                # script_globals["__name__"] == "openc3.utilities.running_script"
                # ...so instead we set it to "__main__"
                self.script_globals["__name__"] = "__main__"
                self.script_globals["__file__"] = instrument_filename
                exec(instrumented_script, self.script_globals)

            self.handle_output_io()
            self.scriptrunner_puts(f"Script completed: {self.script_status.filename}")

        except Exception as error:
            if isinstance(error, StopScriptError | SkipScriptError):
                self.handle_output_io()
                self.scriptrunner_puts(f"Script stopped: {self.script_status.filename}")
            else:
                exc_type, exc_value, exc_traceback = sys.exc_info()
                filename = exc_traceback.tb_frame.f_code.co_filename
                line_number = exc_traceback.tb_lineno
                self.handle_exception(exc_type, exc_value, exc_traceback, True, filename, line_number)
                self.handle_output_io()
                self.scriptrunner_puts(
                    f"Exception in Control Statement - Script stopped: {self.script_status.filename}"
                )
                self.mark_crashed()
        finally:
            # Stop Capturing STDOUT and STDERR
            # Check for remove_stream because if the tool is quitting the
            # OpenC3::restore_io may have been called which sets stdout and
            # stderr to the IO constant
            if hasattr(sys.stdout, "remove_stream"):
                sys.stdout.remove_stream(self.output_io)
            if hasattr(sys.stderr, "remove_stream"):
                sys.stderr.remove_stream(self.output_io)
            self.capturing_output = False

            self.script_binding = None
            # Set the current_filename to the original file and the current_line_number to 0
            # so the mark_complete method will signal the frontend to reset to the original
            self.script_status.current_filename = self.script_status.filename
            self.script_status.line_no = 0
            if RunningScript.output_thread and not RunningScript.instance:
                RunningScript.cancel_output = True
                RunningScript.output_sleeper.cancel()
                kill_thread(self, RunningScript.output_thread)
                RunningScript.output_thread = None
            self.mark_completed()

    def run_text(
        self,
        text,
        initial_filename=None,
    ):
        self.initialize_variables()
        RunningScript.instance = self

        RunningScript.run_thread = threading.Thread(
            target=self.run_thread_body,
            args=[
                text,
                initial_filename,
            ],
            daemon=True,
        )
        RunningScript.run_thread.start()

    def handle_potential_tab_change(self, filename):
        # Make sure the correct file is shown in script runner
        if self.current_file != filename:
            if filename not in self.call_stack:
                self.call_stack.append(filename)
                self.load_file_into_script(filename)
            self.current_file = filename

    def handle_pause(self, filename, line_number):
        breakpoint = False
        if filename in RunningScript.breakpoints and line_number in RunningScript.breakpoints[filename]:
            breakpoint = True

        filename = os.path.basename(filename)
        if self.pause:
            if not self.step:
                self.pause = False
            if breakpoint:
                self.perform_breakpoint(filename, line_number)
            else:
                self.perform_pause()
        elif breakpoint:
            self.perform_breakpoint(filename, line_number)

    def handle_line_delay(self):
        if RunningScript.line_delay > 0.0:
            sleep_time = RunningScript.line_delay - (_time.time() - self.pre_line_time)
            if sleep_time > 0.0:
                _time.sleep(sleep_time)

    def handle_exception(self, exc_type, exc_value, exc_traceback, fatal, filename=None, line_number=0):
        self.exceptions = self.exceptions or []
        self.exceptions.append(exc_value)
        if self.script_status.errors is None:
            self.script_status.errors = []
        self.script_status.errors.append("".join(traceback.format_exception(exc_value)))
        RunningScript.error = exc_value

        if exc_type.__name__ == "DRbConnError":
            Logger.error("Error Connecting to Command and Telemetry Server")
        elif exc_type == CheckError:
            Logger.error(str(exc_value))
        else:
            Logger.error(f"{exc_type.__name__} : {exc_value}")
            if os.environ.get("OPENC3_FULL_BACKTRACE"):
                formatted_lines = traceback.format_exception(exc_type, exc_value, exc_traceback)
                Logger.error("\n".join(formatted_lines))

        self.handle_output_io(filename, line_number)

        if not RunningScript.pause_on_error and not self.continue_after_error and not fatal:
            raise exc_value

        if not fatal and RunningScript.pause_on_error:
            self.mark_error()
            self.wait_for_go_or_stop_or_retry(exc_value)

        # See script_instrumentor.py for how retry is used
        if self.retry_needed:
            self.retry_needed = False
            # Return True to the instrumented code to retry the line
            return True
        else:
            # Return False to the instrumented code to break the while loop
            return False

    def load_file_into_script(self, filename):
        self.mark_breakpoints(filename)
        breakpoints = []
        if filename in RunningScript.breakpoints:
            my_breakpoints = RunningScript.breakpoints[filename]
            for key in my_breakpoints:
                breakpoints.append(key - 1)  # -1 because frontend lines are 0-indexed
        cached = None
        if filename in RunningScript.file_cache:
            cached = RunningScript.file_cache[filename]
        if cached:
            self.body = cached
        else:
            text = TargetFile.body(self.scope(), filename)
            if not text:
                raise RuntimeError(f"Unable to retrieve: {filename} in scope {self.scope()}")
            else:
                text = text.decode()
            RunningScript.file_cache[filename] = text
            self.body = text
        running_script_anycable_publish(
            f"running-script-channel:{self.script_status.id}",
            {
                "type": "file",
                "filename": filename,
                "text": self.body,
                "breakpoints": breakpoints,
            },
        )

    def mark_breakpoints(self, filename):
        breakpoints = []
        if filename in RunningScript.breakpoints:
            breakpoints = RunningScript.breakpoints[filename]
        if breakpoints:
            for line_number, present in breakpoints.items():
                if present:
                    RunningScript.set_breakpoint(filename, line_number)
        else:
            for line_number in self.script_get_breakpoints(self.script_status.scope, filename):
                RunningScript.set_breakpoint(filename, line_number + 1)

    def redirect_io(self):
        # Redirect Standard Output and Standard Error
        sys.stdout = Stdout.instance()
        sys.stderr = Stderr.instance()
        Logger.stdout = True
        Logger.level = default_level()

    def output_thread_body(self):
        RunningScript.cancel_output = False
        RunningScript.output_sleeper = Sleeper()
        while True:
            if RunningScript.cancel_output:
                break
            if (_time.time() - self.output_time_value) > 5.0:
                self.handle_output_io()
            if RunningScript.cancel_output:
                break
            if RunningScript.output_sleeper.sleep(1.0):
                break


openc3.script.RUNNING_SCRIPT = RunningScript

###########################################################################
# START PUBLIC API
###########################################################################


def step_mode():
    RunningScript.instance.do_step()


openc3.script.step_mode = step_mode


def run_mode():
    RunningScript.instance.do_go()


openc3.script.run_mode = run_mode


def start(
    procedure_name: str,
    line_no: int = 1,
    end_line_no: int | None = None,
    bind_variables: bool = False,
    complete: bool = False,
) -> bool:
    """Run a script file, or part of one, inside the running script.

    Scripts call it to run another procedure. Goto, Run From Line, and Execute Selection
    also use it to run part of a file. A goto that finishes a file called by start()
    returns to that start() so its caller keeps running.

    Args:
        procedure_name: The file to run. A trailing '*' (modified marker) is ignored.
        line_no: The first line to run (1-based).
        end_line_no: The last line to run for Execute Selection, or None to run to the end.
        bind_variables: Run with the current script's variables rather than the globals.
        complete: Mark the script completed and stop it when the run finishes
            (Goto, Run From Line, and Execute Selection).

    Returns:
        True if the file had to be loaded and instrumented, False if it was cached.

    Raises:
        RunningScript.InvalidStartLineError: The file can't be read or the lines can't run.
        StopScriptError: The run was complete, or the script was stopped.
        RuntimeError: Called outside of Script Runner.
    """
    instance = RunningScript.instance
    if instance is None:
        raise RuntimeError("start is only supported in Script Runner")
    instance.execute_while_paused_info = None
    # Captured before end_line_no is filled in below for goto / run from line
    runs_to_end = end_line_no is None
    path = procedure_name

    # Decide if using script engine
    use_script_engine = False
    if instance.script_engine is not None and procedure_name:
        extension = str(os.path.splitext(procedure_name)[1]).lower()
        if extension != ".py":
            use_script_engine = True

    # Check RAM based instrumented cache
    breakpoints = []
    if path in RunningScript.breakpoints:
        my_breakpoints = RunningScript.breakpoints[path]
        for key in my_breakpoints:
            breakpoints.append(key - 1)  # -1 because frontend lines are 0-indexed

    instrumented_script = None
    instrumented_cache = None
    text = None
    if line_no == 1 and end_line_no is None and path in RunningScript.instrumented_cache:
        instrumented_cache, text = RunningScript.instrumented_cache[path]

    if instrumented_cache:
        # Use cached instrumentation
        instrumented_script = instrumented_cache
        cached = True
        running_script_anycable_publish(
            f"running-script-channel:{instance.id()}",
            {
                "type": "file",
                "filename": procedure_name,
                "text": text,
                "breakpoints": breakpoints,
            },
        )
    else:
        # Retrieve file
        text = TargetFile.body(instance.scope(), procedure_name)
        if not text:
            raise RunningScript.InvalidStartLineError(
                f"Unable to retrieve: {procedure_name} in scope {instance.scope()}"
            )
        else:
            text = text.decode()
        running_script_anycable_publish(
            f"running-script-channel:{instance.id()}",
            {
                "type": "file",
                "filename": procedure_name,
                "text": text,
                "breakpoints": breakpoints,
            },
        )

        # Cache instrumentation into RAM
        if line_no == 1 and end_line_no is None:
            if use_script_engine:
                # Don't instrument if using a script engine
                instrumented_script = text
            else:
                instrumented_script = RunningScript.instrument_script(text, path)
            RunningScript.instrumented_cache[path] = [instrumented_script, text]
        else:
            # != rather than > so line 0 or below reaches the range check instead of
            # running the whole file with a negative line offset
            if line_no != 1 or end_line_no is not None:
                text_lines = text.splitlines()

                # Instrument only the specified lines
                requested_end_line_no = end_line_no  # None means goto / run from line
                if end_line_no is None:
                    end_line_no = len(text_lines)

                if line_no < 1 or line_no > len(text_lines):
                    raise RunningScript.InvalidStartLineError(
                        f"Invalid start line number: {line_no} for {procedure_name}"
                    )

                if end_line_no < 1 or end_line_no > len(text_lines):
                    raise RunningScript.InvalidStartLineError(
                        f"Invalid end line number: {end_line_no} for {procedure_name}"
                    )

                if line_no > end_line_no:
                    raise RunningScript.InvalidStartLineError(
                        f"Start line number {line_no} is greater than end line number {end_line_no} for {procedure_name}"
                    )

                if not use_script_engine:
                    # Dedent to handle goto/execute selection on indented lines
                    # We strip the indentation of the first non-empty line from all lines
                    # This handles cases where we goto an indented line (e.g., inside an if block)
                    sliced_lines = text_lines[(line_no - 1) : end_line_no]
                    first_indent = 0
                    for line in sliced_lines:
                        if line.strip():  # Find first non-empty line
                            first_indent = len(line) - len(line.lstrip())
                            break
                    if first_indent > 0:
                        dedented_lines = []
                        for line in sliced_lines:
                            if line and len(line) >= first_indent and line[:first_indent].isspace():
                                dedented_lines.append(line[first_indent:])
                            else:
                                dedented_lines.append(line)
                        text = "\n".join(dedented_lines)
                    else:
                        text = "\n".join(sliced_lines)
                    RunningScript.validate_partial_script(
                        "\n".join(text_lines), text, procedure_name, line_no, requested_end_line_no
                    )

            if use_script_engine:
                # Don't instrument if using a script engine
                instrumented_script = text
            else:
                instrumented_script = RunningScript.instrument_script(text, path, line_offset=line_no - 1, cache=False)
        cached = False

    running = ScriptStatusModel.all(scope=instance.scope(), type="running")
    running_script_anycable_publish(
        "all-scripts-channel",
        {
            "type": "start",
            "filename": procedure_name,
            "active_scripts": len(running),
            "scope": instance.scope(),
        },
    )

    # A file run by start() (e.g. a procedure calling another) can be returned to by goto.
    # Goto, Run From Line, and Execute Selection runs (complete or end_line_no) are not.
    returnable = not complete and runs_to_end
    # The '*' modified marker is ignored so start("x.py*") and goto("x.py", 5) match
    stack_name = TargetFile.strip_modified(procedure_name)
    if returnable:
        instance.start_stack.append(stack_name)
    try:
        if use_script_engine:
            if line_no != 1 or end_line_no is not None:
                if end_line_no is None:
                    # Goto line
                    instance.script_engine.run_text(
                        instrumented_script, filename=procedure_name, line_no=line_no, bind_variables=True
                    )
                else:
                    # Execute selection
                    instance.script_engine.run_text(
                        instrumented_script,
                        filename=procedure_name,
                        line_no=line_no,
                        end_line_no=end_line_no,
                        bind_variables=True,
                    )
            else:
                instance.script_engine.run_text(instrumented_script, filename=procedure_name)
        else:
            if bind_variables:
                instance.script_binding[0]["__name__"] = instance.script_binding[0].get(
                    "__name__",
                    instance.script_globals.get("__name__", "__main__"),
                )
                instance.script_binding[0]["__file__"] = procedure_name
                # exec runs the user's script, which is what start is for
                # nosec
                exec(
                    instrumented_script,
                    instance.script_binding[0],
                    instance.script_binding[1],
                )
            else:
                instance.script_globals["__name__"] = instance.script_globals.get("__name__", "__main__")
                instance.script_globals["__file__"] = procedure_name
                # nosec
                exec(instrumented_script, instance.script_globals)
    except RunningScript.GotoReturnError as goto_return:
        # A goto finished the rest of this file, so return to our caller
        if not returnable or goto_return.procedure_name != stack_name:
            raise
    finally:
        if returnable:
            instance.start_stack.pop()

    if complete:
        # A goto in a file called by start() returns to that start() so its caller keeps
        # running. Otherwise the goto ran the rest of the script so the script is done.
        if runs_to_end and stack_name in instance.start_stack:
            raise RunningScript.GotoReturnError(stack_name)
        instance.script_status.state = "completed"
        instance.script_status.end_time = (
            cdatetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")
        )
        instance.script_status.update(queued=True)
        raise StopScriptError

    # Return whether we had to load and instrument this file, i.e. it was not cached
    return not cached


openc3.script.start = start


def goto(line_no_or_procedure_name, line_no=None):
    if line_no is None:
        procedure_name = RunningScript.instance.current_filename()
        line_no = line_no_or_procedure_name
    else:
        procedure_name = line_no_or_procedure_name
    # goto typed at the debug prompt is executed on the thread that processes
    # go/step/stop messages. Running the script there deadlocks at the next pause,
    # so hand it to the run thread the same way the editor's goto does.
    if threading.current_thread() is not RunningScript.run_thread:
        RunningScript.instance.execute_while_paused(procedure_name, line_no, bind_variables=True)
        return
    start(
        procedure_name,
        line_no=line_no,
        bind_variables=True,
        complete=True,
    )


openc3.script.goto = goto


# Load an additional python file
def load_utility(procedure_name):
    extension = os.path.splitext(procedure_name)[1]
    if extension != ".py":
        procedure_name += ".py"
    not_cached = False
    if RunningScript.instance:
        saved = RunningScript.instance.use_instrumentation
        try:
            RunningScript.instance.use_instrumentation = False
            not_cached = start(procedure_name)
        finally:
            RunningScript.instance.use_instrumentation = saved
    else:
        raise RuntimeError("load_utility not supported outside of Script Runner")
    # Return whether we had to load and instrument this file, i.e. it was not cached
    # This is designed to match the behavior of Ruby's require and load keywords
    return not_cached


###########################################################################
# END PUBLIC API
###########################################################################


openc3.script.load_utility = load_utility
openc3.script.require_utility = load_utility


def display_screen(target_name, screen_name, x=None, y=None, scope=OPENC3_SCOPE):
    definition = openc3.script.get_screen_definition(target_name, screen_name, scope=scope)
    running_script_anycable_publish(
        f"running-script-channel:{RunningScript.instance.id()}",
        {
            "type": "screen",
            "target_name": target_name,
            "screen_name": screen_name,
            "definition": definition,
            "x": x,
            "y": y,
        },
    )


openc3.script.display_screen = display_screen


def clear_screen(target_name, screen_name):
    running_script_anycable_publish(
        f"running-script-channel:{RunningScript.instance.id()}",
        {
            "type": "clearscreen",
            "target_name": target_name,
            "screen_name": screen_name,
        },
    )


openc3.script.clear_screen = clear_screen


def clear_all_screens():
    running_script_anycable_publish(
        f"running-script-channel:{RunningScript.instance.id()}",
        {"type": "clearallscreens"},
    )


openc3.script.clear_all_screens = clear_all_screens


def local_screen(screen_name, definition, x=None, y=None):
    running_script_anycable_publish(
        f"running-script-channel:{RunningScript.instance.id()}",
        {
            "type": "screen",
            "target_name": "LOCAL",
            "screen_name": screen_name,
            "definition": definition,
            "x": x,
            "y": y,
        },
    )


openc3.script.local_screen = local_screen


def download_file(path, scope=OPENC3_SCOPE):
    url = _get_download_url(path, scope=scope)
    running_script_anycable_publish(
        f"running-script-channel:{RunningScript.instance.id()}",
        {"type": "downloadfile", "filename": os.path.basename(path), "url": url},
    )


openc3.script.download_file = download_file


def open_tab(url):
    running_script_anycable_publish(
        f"running-script-channel:{RunningScript.instance.id()}",
        {"type": "opentab", "url": url},
    )


openc3.script.open_tab = open_tab
