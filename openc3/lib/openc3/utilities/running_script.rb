# encoding: ascii-8bit

# Copyright 2022 Ball Aerospace & Technologies Corp.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# Modified by OpenC3, Inc.
# All changes Copyright 2026, OpenC3, Inc.
# All Rights Reserved
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require 'json'
require 'securerandom'
require 'openc3'
require 'openc3/utilities/bucket_utilities'
require 'openc3/script'
require 'openc3/io/stdout'
require 'openc3/io/stderr'
require 'childprocess'
require 'openc3/script/suite_runner'
require 'openc3/utilities/script'
require 'openc3/utilities/script_message_signing'
require 'openc3/utilities/store'
require 'openc3/utilities/store_queued'
require 'openc3/utilities/bucket_require'
require 'openc3/utilities/python_venv'
require 'openc3/utilities/script_env'
require 'openc3/models/offline_access_model'
require 'openc3/models/environment_model'
require 'openc3/models/script_engine_model'
require 'openc3/models/script_status_model'
require 'fileutils'
require 'prism'

if not defined? RAILS_ROOT
  if ENV['RAILS_ROOT']
    RAILS_ROOT = ENV.fetch('RAILS_ROOT')
  elsif defined? Rails
    RAILS_ROOT = Rails.root
  else
    RAILS_ROOT = File.expand_path(File.join(__dir__, '..', '..'))
  end
end

SCRIPT_API = 'script-api'
# Per-script frontend channel events are mirrored into a short-lived Redis
# stream so RunningScriptChannel can serve both the backlog (events published
# before a client subscribed -- the anycable broadcast is pub/sub with no
# history) and the live feed from a single ordered source. MAXLEN bounds
# memory; the TTL is refreshed on every write so the stream lives while the
# script runs and is auto-removed by Redis shortly after the last event -- no
# explicit cleanup is needed for completion, crash, or an orphaned/killed
# process.
RUNNING_SCRIPT_CHANNEL_PREFIX = 'running-script-channel:'
RUNNING_SCRIPT_REPLAY_MAXLEN = 1000
RUNNING_SCRIPT_REPLAY_TTL = 86400 # seconds
# Flush the replay queue quickly so live output/state stays near real-time while
# remaining non-blocking. Applied via set_update_interval in RunningScript's
# initialize so it only affects this (running script) process.
RUNNING_SCRIPT_REPLAY_FLUSH_INTERVAL = 0.1 # seconds
# Output lines published so far to each replay stream. Every entry records the
# count before and after it (lines_before, lines_after). MAXLEN can trim entries
# before RunningScriptReplayThread reads them when a fast script writes more
# than MAXLEN entries in one queue flush, so a reader that sees lines_before
# above the last lines_after it read knows exactly how many lines it missed.
# Each script runs in its own process, so this process is the only writer to
# its stream.
RUNNING_SCRIPT_REPLAY_LINES = Hash.new(0)
# Held while counting and queueing so stream order matches the counts
RUNNING_SCRIPT_REPLAY_MUTEX = Mutex.new

# Output lines an event adds to Script Messages, which splits on newlines and
# skips blank lines. Anything that isn't a string is shown as one line.
def running_script_output_line_count(data)
  return 0 unless (data[:type] || data['type']).to_s == 'output'

  line = data.key?(:line) ? data[:line] : data['line']
  return 0 if line.nil?
  return 1 unless line.is_a?(String)

  line.split("\n").count { |text| !text.empty? }
end

def running_script_publish(channel_name, data)
  stream_name = [SCRIPT_API, channel_name].compact.join(":")
  OpenC3::Store.publish(stream_name, JSON.generate(data, allow_nan: true))
end

def running_script_anycable_publish(channel_name, data)
  json = JSON.generate(data, allow_nan: true)
  if channel_name.start_with?(RUNNING_SCRIPT_CHANNEL_PREFIX)
    # Per-script events are delivered to the frontend by RunningScriptChannel
    # tailing this replay stream (backlog + live from a single ordered source),
    # so they are NOT broadcast over anycable pub/sub -- doing both would deliver
    # every message twice. Queued (EphemeralStoreQueued) so the script never
    # blocks on Redis; best-effort so a replay failure can never affect script
    # execution. Topic (read by the channel) uses the EphemeralStore.
    begin
      replay_key = "#{channel_name}:replay"
      RUNNING_SCRIPT_REPLAY_MUTEX.synchronize do
        lines_before = RUNNING_SCRIPT_REPLAY_LINES[replay_key]
        lines_after = lines_before + running_script_output_line_count(data)
        RUNNING_SCRIPT_REPLAY_LINES[replay_key] = lines_after
        msg_hash = { 'data' => json, 'lines_before' => lines_before, 'lines_after' => lines_after }
        OpenC3::EphemeralStoreQueued.instance.write_topic(replay_key, msg_hash, '*', RUNNING_SCRIPT_REPLAY_MAXLEN, '~')
      end
      OpenC3::EphemeralStoreQueued.instance.expire(replay_key, RUNNING_SCRIPT_REPLAY_TTL)
    rescue StandardError => e
      OpenC3::Logger.warn("running_script replay write failed: #{e.message}") rescue nil
    end
  else
    # Other channels (all-scripts, etc.) are still delivered live over pub/sub.
    stream_name = [SCRIPT_API, channel_name].compact.join(":")
    stream_data = {"stream" => stream_name, "data" => json}
    OpenC3::Store.publish("__anycable__", JSON.generate(stream_data, allow_nan: true))
  end
end

module OpenC3
  module Script
    private
    # Define all the user input methods used in scripting which we need to broadcast to the frontend
    # Note: This list matches the list in run_script.rb:116
    SCRIPT_METHODS = %i[ask ask_string message_box vertical_message_box combo_box check_box prompt prompt_for_hazardous
      prompt_for_critical_cmd metadata_input open_file_dialog open_files_dialog open_bucket_dialog]
    SCRIPT_METHODS.each do |method|
      define_method(method) do |*args, **kwargs|
        if method == :metadata_input
          OpenC3.deprecation_warning("`metadata_input` is deprecated. Please use the user input methods followed by `inject_tlm` instead.", uplevel: 1)
        end
        while true
          if RunningScript.instance
            RunningScript.instance.scriptrunner_puts("#{method}(#{args.join(', ')})")
            prompt_id = SecureRandom.uuid
            RunningScript.instance.perform_wait({ 'method' => method, 'id' => prompt_id, 'args' => args, 'kwargs' => kwargs })
            input = RunningScript.instance.user_input
            # All ask and prompt dialogs should include a 'Cancel' button
            # If they cancel we wait so they can potentially stop
            if input == 'COSMOS__CANCEL'
              RunningScript.instance.perform_pause
            else
              if method.to_s == 'open_bucket_dialog'
                return _get_bucket_dialog_file(input, scope: RunningScript.instance.scope)
              elsif (method.to_s.include?('open_file'))
                files = input.map do |filename|
                  file = _get_storage_file("tmp/#{filename}", scope: RunningScript.instance.scope)
                  # Set filename method we added to Tempfile in the core_ext
                  file.filename = filename
                  file
                end
                files = files[0] if method.to_s == 'open_file_dialog' # Simply return the only file
                return files
              elsif method.to_s == 'prompt_for_critical_cmd'
                if input == 'REJECTED'
                  raise "Critical Cmd Rejected"
                end
                return input
              else
                return input
              end
            end
          else
            raise "Script input method called outside of running script"
          end
        end
      end
    end

    def step_mode
      RunningScript.instance.step
    end

    def run_mode
      RunningScript.instance.go
    end

    OpenC3.disable_warnings do
      def start(procedure_name, line_no: 1, end_line_no: nil, bind_variables: false, complete: false)
        RunningScript.instance.execute_while_paused_info = nil
        path = procedure_name
        # Captured before end_line_no is filled in below for goto / run from line
        runs_to_end = end_line_no.nil?

        # Decide if using script engine
        use_script_engine = false
        if RunningScript.instance.script_engine and procedure_name
          extension = File.extname(procedure_name).to_s.downcase
          if extension != ".rb"
            use_script_engine = true
          end
        end

        # Check RAM based instrumented cache
        breakpoints = RunningScript.breakpoints[path]&.filter { |_, present| present }&.map { |line_number, _| line_number - 1 } # -1 because frontend lines are 0-indexed
        breakpoints ||= []

        instrumented_script = nil
        instrumented_cache = nil
        text = nil
        if line_no == 1 and end_line_no.nil?
          instrumented_cache, text = RunningScript.instrumented_cache[path]
        end

        if instrumented_cache
          # Use cached instrumentation
          instrumented_script = instrumented_cache
          cached = true
          running_script_anycable_publish("running-script-channel:#{RunningScript.instance.id}", { type: :file, filename: procedure_name, text: text.to_utf8, breakpoints: breakpoints })
        else
          # Retrieve file
          text = ::Script.body(RunningScript.instance.scope, procedure_name)
          raise RunningScript::InvalidStartLineError, "Unable to retrieve: #{procedure_name}" unless text
          running_script_anycable_publish("running-script-channel:#{RunningScript.instance.id}", { type: :file, filename: procedure_name, text: text.to_utf8, breakpoints: breakpoints })

          # Cache instrumentation into RAM
          if line_no == 1 and end_line_no.nil?
            if use_script_engine
              # Don't instrument if using a script engine
              instrumented_script = text
            else
              instrumented_script = RunningScript.instrument_script(text, path, true)
            end
            RunningScript.instrumented_cache[path] = [instrumented_script, text]
          else
            # != rather than > so line 0 or below reaches the range check instead of
            # running the whole file with a negative line offset
            if line_no != 1 or not end_line_no.nil?
              text_lines = text.lines

              # Instrument only the specified lines
              requested_end_line_no = end_line_no # nil means goto / run from line
              if end_line_no.nil?
                end_line_no = text_lines.length
              end

              if line_no < 1 or line_no > text_lines.length
                raise RunningScript::InvalidStartLineError, "Invalid start line number: #{line_no} for #{procedure_name}"
              end

              if end_line_no < 1 or end_line_no > text_lines.length
                raise RunningScript::InvalidStartLineError, "Invalid end line number: #{end_line_no} for #{procedure_name}"
              end

              if line_no > end_line_no
                raise RunningScript::InvalidStartLineError, "Start line number #{line_no} is greater than end line number #{end_line_no} for #{procedure_name}"
              end

              if not use_script_engine
                partial_text = text_lines[(line_no - 1)...end_line_no].join
                RunningScript.validate_partial_script(text, partial_text, procedure_name, line_no, requested_end_line_no)
                text = partial_text
              end
            end

            if use_script_engine
              instrumented_script = text
            else
              if bind_variables
                instrumented_script = RunningScript.instrument_script(text, path, false, line_offset: line_no - 1, cache: false)
              else
                instrumented_script = RunningScript.instrument_script(text, path, true, line_offset: line_no - 1, cache: false)
              end
            end
          end

          cached = false
        end
        running = ScriptStatusModel.all(scope: RunningScript.instance.scope, type: 'running')
        running_script_anycable_publish("all-scripts-channel", { type: :start, filename: procedure_name, active_scripts: running.length, scope: RunningScript.instance.scope })

        # A file run by start() (e.g. a procedure calling another) can be returned to by goto.
        # Goto, Run From Line, and Execute Selection runs (complete or end_line_no) are not.
        returnable = (!complete and runs_to_end)
        # The '*' modified marker is ignored so start("x.rb*") and goto("x.rb", 5) match
        stack_name = OpenC3::TargetFile.strip_modified(procedure_name)
        RunningScript.instance.start_stack.push(stack_name) if returnable
        begin
          if use_script_engine
            if line_no != 1 or !end_line_no.nil?
              if end_line_no.nil?
                # Goto line
                RunningScript.instance.script_engine.run_text(instrumented_script, filename: procedure_name, line_no: line_no)
              else
                # Execute selection
                RunningScript.instance.script_engine.run_text(instrumented_script, filename: procedure_name, line_no: line_no, end_line_no: end_line_no)
              end
            else
              RunningScript.instance.script_engine.run_text(instrumented_script, filename: procedure_name)
            end
          else
            # eval and class_eval run the user's script, which is what start is for
            if bind_variables
              # nosec
              eval(instrumented_script, RunningScript.instance.script_binding, path, line_no) # rubocop:disable Security/Eval -- runs the user's script
            else
              # nosec
              Object.class_eval(instrumented_script, path, line_no)
            end
          end
        rescue RunningScript::GotoReturnError => e
          # A goto finished the rest of this file, so return to our caller
          raise unless returnable and e.procedure_name == stack_name
        ensure
          RunningScript.instance.start_stack.pop if returnable
        end

        if complete
          # A goto in a file called by start() returns to that start() so its caller keeps
          # running. Otherwise the goto ran the rest of the script so the script is done.
          if runs_to_end and RunningScript.instance.start_stack.include?(stack_name)
            raise RunningScript::GotoReturnError.new(stack_name)
          end

          RunningScript.instance.script_status.state = 'completed'
          RunningScript.instance.script_status.end_time = Time.now.utc.iso8601
          RunningScript.instance.script_status.update(queued: true)
          raise OpenC3::StopScript
        end

        # Return whether we had to load and instrument this file, i.e. it was not cached
        !cached
      end

      def goto(line_no_or_procedure_name, line_no = nil)
        if line_no.nil?
          procedure_name = RunningScript.instance.current_filename
          line_no = line_no_or_procedure_name
        else
          procedure_name = line_no_or_procedure_name
        end
        # goto typed at the debug prompt is evaluated on the thread that processes
        # go/step/stop messages. Running the script there deadlocks at the next pause,
        # so hand it to the run thread the same way the editor's goto does.
        unless RunningScript.run_thread?
          RunningScript.instance.execute_while_paused(procedure_name, line_no, nil, true)
          return
        end
        start(procedure_name, line_no: line_no, bind_variables: true, complete: true)
      end

      # Require an additional ruby file
      def load_utility(procedure_name)
        # Ensure load_utility works like require where you don't need the .rb extension
        if File.extname(procedure_name) != '.rb'
          procedure_name += '.rb'
        end
        not_cached = false
        if defined? RunningScript and RunningScript.instance
          saved = RunningScript.instance.use_instrumentation
          begin
            RunningScript.instance.use_instrumentation = false
            not_cached = start(procedure_name)
          ensure
            RunningScript.instance.use_instrumentation = saved
          end
        else # Just call require
          not_cached = require(procedure_name)
        end
        # Return whether we had to load and instrument this file, i.e. it was not cached
        # This is designed to match the behavior of Ruby's require and load keywords
        not_cached
      end
      alias require_utility load_utility

      # sleep in a script - returns true if canceled mid sleep
      def openc3_script_sleep(sleep_time = nil)
        return true if $disconnect
        RunningScript.instance.update_running_script_store("waiting")
        if RunningScript.instance.use_instrumentation
          running_script_anycable_publish("running-script-channel:#{RunningScript.instance.id}", { type: :line, filename: RunningScript.instance.current_filename, line_no: RunningScript.instance.current_line_number, state: :waiting })
        end

        sleep_time = 30000000 unless sleep_time # Handle infinite wait
        if sleep_time > 0.0
          end_time = Time.now.sys + sleep_time
          count = 0
          until Time.now.sys >= end_time
            sleep(0.01)
            count += 1
            if RunningScript.instance.use_instrumentation and (count % 100) == 0 # Approximately Every Second
              running_script_anycable_publish("running-script-channel:#{RunningScript.instance.id}", { type: :line, filename: RunningScript.instance.current_filename, line_no: RunningScript.instance.current_line_number, state: :waiting })
            end
            if RunningScript.instance.pause?
              RunningScript.instance.perform_pause
              return true
            end
            return true if RunningScript.instance.go?
            raise StopScript if RunningScript.instance.stop?
          end
        end
        return false
      end

      def display_screen(target_name, screen_name, x = nil, y = nil, scope: RunningScript.instance.scope)
        definition = get_screen_definition(target_name, screen_name, scope: scope)
        running_script_anycable_publish("running-script-channel:#{RunningScript.instance.id}", { type: :screen, target_name: target_name, screen_name: screen_name, definition: definition, x: x, y: y })
      end

      def clear_screen(target_name, screen_name)
        running_script_anycable_publish("running-script-channel:#{RunningScript.instance.id}", { type: :clearscreen, target_name: target_name, screen_name: screen_name })
      end

      def clear_all_screens
        running_script_anycable_publish("running-script-channel:#{RunningScript.instance.id}", { type: :clearallscreens })
      end

      def local_screen(screen_name, definition, x = nil, y = nil)
        running_script_anycable_publish("running-script-channel:#{RunningScript.instance.id}", { type: :screen, target_name: "LOCAL", screen_name: screen_name, definition: definition, x: x, y: y })
      end

      def download_file(path, scope: RunningScript.instance.scope)
        url = _get_download_url(path, scope: scope)
        running_script_anycable_publish("running-script-channel:#{RunningScript.instance.id}", { type: :downloadfile, filename: File.basename(path), url: url })
      end

      def open_tab(url)
        running_script_anycable_publish("running-script-channel:#{RunningScript.instance.id}", { type: :opentab, url: url })
      end
    end
  end
end

class RunningScript
  # In-memory HMAC key for signing/verifying control channel messages.
  # Set by run_script.rb from stdin; never written to env or disk.
  class << self
    attr_accessor :signing_key
  end

  # Raised when Goto, Run From Line, or Execute Selection would start or end
  # inside a method or block, so the lines can't run on their own
  class InvalidStartLineError < StandardError; end

  # Raised when a goto finishes the rest of a file that was called with start().
  # It unwinds the file's original run so start() returns to its caller, which
  # keeps running instead of the whole script stopping.
  class GotoReturnError < OpenC3::StopScript
    attr_reader :procedure_name

    def initialize(procedure_name)
      super("Goto completed #{procedure_name}")
      @procedure_name = procedure_name
    end
  end

  # Goto and Execute Selection run a slice of the file as its own code. A slice
  # that starts inside a method or block leaves a dangling `end`, which used to
  # surface as a confusing SyntaxError. Explain it instead. A whole file that
  # doesn't parse is left to the normal SyntaxError.
  def self.validate_partial_script(text, partial_text, filename, line_no, end_line_no)
    return if Prism.parse(partial_text).success?
    return unless Prism.parse(text).success?

    if end_line_no
      raise InvalidStartLineError, "Cannot run lines #{line_no}-#{end_line_no} of #{filename}: the selection starts or ends inside a method or block (def, if, do...end). Select complete statements instead and right-click Execute Selection."
    else
      raise InvalidStartLineError, "Cannot start at line #{line_no} of #{filename}: it is inside a method or block (def, if, do...end) that starts above it. Goto can only move to a line outside any method or block. Use Step to move through a method or right-click Execute Selection."
    end
  end

  def id
    return @script_status.id
  end
  def scope
    return @script_status.scope
  end
  def filename
    return @script_status.filename
  end
  def current_filename
    return @script_status.current_filename
  end
  def current_line_number
    return @script_status.line_no
  end

  attr_accessor :use_instrumentation
  attr_accessor :continue_after_error
  attr_accessor :exceptions
  attr_accessor :script_binding
  attr_accessor :script_engine
  attr_accessor :user_input
  attr_accessor :prompt_id
  attr_reader :script_status
  attr_reader :suite_report
  attr_accessor :execute_while_paused_info
  # Files currently running from start() calls, innermost last. Goto uses it
  # to return to the caller when it finishes one of them.
  attr_reader :start_stack

  # This REGEX is also found in scripts_controller.rb
  # Matches the following test cases:
  # class  MySuite  <  TestSuite
  #   class MySuite < OpenC3::Suite
  # class MySuite < Suite # comment
  # # class MySuite < Suite # <-- doesn't match commented out
  SUITE_REGEX = /^(\s*)?class\s+\w+\s+<\s+(OpenC3::)?(Suite|TestSuite)/

  @@instance = nil
  @@message_log = nil
  @@run_thread = nil
  @@breakpoints = {}
  @@line_delay = 0.1
  @@max_output_characters = 50000
  @@instrumented_cache = {}
  @@file_cache = {}
  @@output_thread = nil
  @@pause_on_error = true
  # Guards @execute_while_paused_info, which the debug thread sets and the run thread takes
  @@execute_while_paused_mutex = Mutex.new
  @@error = nil
  @@output_sleeper = OpenC3::Sleeper.new
  @@cancel_output = false

  def self.message_log
    return @@message_log if @@message_log

    if @@instance
      scope = @@instance.scope
      tags = [File.basename(@@instance.filename, '.rb').gsub(/(\s|\W)/, '_')]
    else
      scope = $openc3_scope
      tags = []
    end
    log_dir = File.join(RAILS_ROOT, 'tmp', 'script_logs')
    FileUtils.mkdir_p(log_dir)
    @@message_log = OpenC3::MessageLog.new("sr", log_dir, tags: tags, scope: scope)
  end

  def message_log
    self.class.message_log
  end

  def self.spawn(scope, name, suite_runner = nil, disconnect = false, environment = nil, user_full_name = nil, username = nil, line_no = nil, end_line_no = nil, python_venv = nil, interactive: true)
    extension = File.extname(name).to_s.downcase
    script_engine = nil
    if extension == '.py'
      process_name = ENV.fetch('OPENC3_PYTHON_BIN', '/openc3/python/.venv/bin/python')
      runner_path = File.join(RAILS_ROOT, 'scripts', 'run_script.py')
    elsif extension == '.rb'
      process_name = 'ruby'
      runner_path = File.join(RAILS_ROOT, 'scripts', 'run_script.rb')
    else
      raise "Suite Runner is not supported for this file type: #{extension}" if suite_runner

      # Extension possibly supported by a script engine
      script_engine_model = OpenC3::ScriptEngineModel.get_model(name: extension, scope: scope)
      if script_engine_model
        script_engine = script_engine_model.filename
        if File.extname(script_engine).to_s.downcase == '.py'
          process_name = ENV.fetch('OPENC3_PYTHON_BIN', '/openc3/python/.venv/bin/python')
          runner_path = File.join(RAILS_ROOT, 'scripts', 'run_script.py')
        else
          process_name = 'ruby'
          runner_path = File.join(RAILS_ROOT, 'scripts', 'run_script.rb')
        end
      else
        raise "Unsupported script file type: #{extension}"
      end
    end

    running_script_id = OpenC3::Store.incr('running-script-id')

    # Per-script key used to sign control-channel messages. Kept in a hash scripts
    # cannot read (never on the script_status record, which they can). It is
    # stored once the script status exists; see prune_signing_keys.
    signing_key = SecureRandom.hex(32)
    signing_keys = OpenC3::ScriptMessageSigning.keys_hash(scope)
    prune_signing_keys(scope)

    # COSMOS Core username (Enterprise has the actual name)
    username ||= 'Anonymous'
    # COSMOS Core full name (Enterprise has the actual name)
    user_full_name ||= 'Anonymous'
    start_time = Time.now.utc.iso8601

    begin
      process = ChildProcess.build(process_name, runner_path.to_s, running_script_id.to_s, scope)
      # inherit! only wires stdout/stderr (childprocess 5.1.0), leaving stdin
      # free for the duplex pipe used to deliver secrets
      process.io.inherit! # Helps with debugging
      process.duplex = true
      script_cwd = File.join(RAILS_ROOT, 'tmp', "script_#{running_script_id}")
      FileUtils.mkdir_p(script_cwd)
      process.cwd = script_cwd

      # Check for offline access token
      model = nil
      model = OpenC3::OfflineAccessModel.get_model(name: username, scope: scope) if username != 'Anonymous'

      # Load the global environment variables. Reserved names (OPENC3_*, LD_*,
      # proxies, etc.) are configured by COSMOS and skipped here. The
      # controllers reject them on create; this also covers entries stored
      # before that check existed.
      status_environment = OpenC3::ScriptEnv.apply_user_entries(
        process.environment, OpenC3::EnvironmentModel.all(scope: scope).values, source: 'global', scope: scope
      )
      # Load the script specific ENV vars set by the GUI
      # These can override the previously defined global env vars
      status_environment.merge!(
        OpenC3::ScriptEnv.apply_user_entries(process.environment, environment, source: 'script', scope: scope)
      )

      script_status = OpenC3::ScriptStatusModel.new(
        name: running_script_id.to_s, # Unique id for this script
        state: 'spawning', # State will be spawning until the script is running
        shard: 0, # Future enhancement of script runner shards
        filename: name, # Initial filename never changes
        current_filename: name, # Current filename updates while we are running
        line_no: 0, # 0 means not running yet
        start_line_no: line_no || 1, # Line number to start running the script
        end_line_no: end_line_no || nil, # Line number to stop running the script
        username: username, # username of the person who started the script
        user_full_name: user_full_name, # full name of the person who started the script
        start_time: start_time, # Time the script started ISO format
        end_time: nil, # Time the script ended ISO format
        disconnect: disconnect, # Disconnect is set to true if the script is running in a disconnected mode
        environment: status_environment, # hash of environment variables set for the script
        suite_runner: suite_runner ? suite_runner : nil, # current suite information if any
        errors: nil, # array of errors that occurred during the script run
        pid: nil, # pid of the script process - set by the script itself when it starts
        script_engine: script_engine, # script engine filename
        updated_at: nil, # Set by create/update
        scope: scope # Scope of the script
      )
      script_status.create()
      # Stored after the status so prune_signing_keys never sees a key without
      # a running status
      OpenC3::Store.hset(signing_keys, running_script_id.to_s, signing_key)

      # Keep secrets out of the child's environment: /proc/<pid>/environ keeps the
      # environment the process started with, even after the child deletes them
      # from ENV. The child gets the ones it needs over stdin below. This also
      # removes ANYCABLE_REDIS_URL, which embeds the all-keys 'openc3' Redis user
      # and would expose every signing key.
      OpenC3::ScriptEnv.scrub_spawn_environment(process.environment)
      process.environment['OPENC3_API_CLIENT'] = ENV.fetch('OPENC3_API_CLIENT', nil)
      if model and model.offline_access_token
        auth = OpenC3::OpenC3KeycloakAuthentication.new(ENV.fetch('OPENC3_KEYCLOAK_URL', nil))
        valid_token = auth.get_token_from_refresh_token(model.offline_access_token)
        if valid_token
          auth_secret = { 'token' => model.offline_access_token }
        else
          model.offline_access_token = nil
          model.update
          raise "offline_access token invalid for script"
        end
      else
        process.environment['OPENC3_API_USER'] = ENV.fetch('OPENC3_API_USER', nil)
        if ENV['OPENC3_SERVICE_PASSWORD']
          auth_secret = { 'user' => ENV.fetch('OPENC3_API_USER', nil), 'password' => ENV.fetch('OPENC3_SERVICE_PASSWORD') }
        elsif username != 'Anonymous'
          # Without a service password (Enterprise) a script authenticates with the
          # user's offline access token. Script Runner only requests one for users
          # who have the Keycloak offline_access role.
          raise "No offline access token for user '#{username}'. Scripts run with the user's Keycloak offline access token. " \
                "An administrator must assign the 'offline_access' realm role to '#{username}' in Keycloak, " \
                "then the user must refresh the page."
        else
          raise "No authentication available for script"
        end
      end
      process.environment['GEM_HOME'] = ENV.fetch('GEM_HOME', nil)

      python_venv_dir = OpenC3::PythonVenv.configure_for_script(
        process.environment, name: name, scope: scope, python_venv: python_venv
      )
      unless python_venv_dir
        system_venv = File.dirname(ENV.fetch('OPENC3_PYTHON_BIN', '/openc3/python/.venv/bin/python')).chomp('/bin')
        process.environment['VIRTUAL_ENV'] = system_venv
        process.environment['PYTHONUSERBASE'] = ENV.fetch('PYTHONUSERBASE', OpenC3::PythonVenv::DEFAULT_PYTHONUSERBASE)
        # Deliberately nil when PYTHONPATH is unset rather than defaulting to
        # something like '.', which would put the script's own working directory
        # on the import path and let a local file shadow a real module.
        process.environment['PYTHONPATH'] = ENV.fetch('PYTHONPATH', nil)
      end

      # Spawned process should not be controlled by same Bundler constraints as spawning process
      ENV.each do |key, _value|
        if key =~ /^BUNDLE/
          process.environment[key] = nil
        end
      end
      process.environment['RUBYOPT'] = nil # Removes loading bundler setup
      process.environment['OPENC3_SCOPE'] = scope
      process.environment[OpenC3::OntologyRoles::INTERACTIVE_VARIABLE] = interactive.to_s
      process.environment['RAILS_ROOT'] = RAILS_ROOT

      process.detach = true
      process.start
      started = true
      # Secrets go over stdin (not env, which is readable via /proc/<pid>/environ)
      process.io.stdin.puts(JSON.generate({ 'signing_key' => signing_key, 'auth' => auth_secret, 'env' => OpenC3::ScriptEnv.stdin_secrets }))
      process.io.stdin.close
      running_script_id
    rescue => e
      begin
        # Don't leave a detached child running without credentials
        process.stop if started && process
      rescue => stop_error
        OpenC3::Logger.error("Failed to stop script process after spawn failure: #{stop_error.message}")
      end
      begin
        # Clean up the orphaned script status record so the script
        # does not remain stuck in 'spawning' state forever.
        # Guard against nil in case the error occurred before these were assigned.
        script_status.destroy() if script_status
        FileUtils.rm_rf(script_cwd) if script_cwd
      rescue => cleanup_error
        OpenC3::Logger.error("Failed to cleanup after spawn failure: #{cleanup_error.message}")
      end
      begin
        OpenC3::Store.hdel(signing_keys, running_script_id.to_s)
      rescue => del_error
        OpenC3::Logger.error("Failed to delete signing key after spawn failure: #{del_error.message}")
      end
      raise e
    end
  end

  # Signing keys have no expiry, so a key can never disappear while its script
  # runs. Scripts that end on their own can't delete their key (their Redis user
  # can't access the hash), so remove keys whose script is no longer running.
  # Reads the keys before the running names so a script spawned in between keeps
  # its key: spawn stores the key only after creating the running status.
  def self.prune_signing_keys(scope)
    signing_keys = OpenC3::ScriptMessageSigning.keys_hash(scope)
    ids = OpenC3::Store.hkeys(signing_keys)
    return if ids.empty?

    stale = ids - OpenC3::ScriptStatusModel.names(scope: scope, type: 'running')
    OpenC3::Store.hdel(signing_keys, *stale) unless stale.empty?
  rescue => e
    # Housekeeping only; never prevent a script from starting
    OpenC3::Logger.error("Failed to prune script signing keys: #{e.message}")
  end

  def initialize(script_status)
    @@instance = self
    # Flush the replay queue (used by running_script_anycable_publish) quickly so
    # live output/state stays near real-time. Set explicitly here so the interval
    # is applied even if the queue instance was already created. Only affects
    # this running-script process.
    OpenC3::EphemeralStoreQueued.instance.set_update_interval(RUNNING_SCRIPT_REPLAY_FLUSH_INTERVAL)
    @script_status = script_status
    @script_status.pid = Process.pid
    @user_input = ''
    @prompt_id = nil
    @line_offset = 0
    @output_io = StringIO.new('', 'r+')
    @capturing_output = false
    @executing_selection = false
    @start_stack = []
    @output_io_mutex = Mutex.new
    @continue_after_error = true
    @debug_text = nil
    @debug_history = []
    @debug_code_completion = nil
    @output_time = Time.now.sys

    initialize_variables()
    update_running_script_store("init")
    redirect_io() # Redirect $stdout and $stderr
    mark_breakpoints(@script_status.filename)
    disconnect_script() if @script_status.disconnect

    @script_engine = nil
    if @script_status.script_engine
      klass = OpenC3.require_class(@script_status.script_engine)
      @script_engine = klass.new(self)
    end

    # Retrieve file
    @body = ::Script.body(@script_status.scope, @script_status.filename)
    raise "Script not found during initialization: #{@script_status.filename}" if @body.nil?
    breakpoints = @@breakpoints[@script_status.filename]&.filter { |_, present| present }&.map { |line_number, _| line_number - 1 } # -1 because frontend lines are 0-indexed
    breakpoints ||= []
    running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :file, filename: @script_status.filename, scope: @script_status.scope, text: @body.to_utf8, breakpoints: breakpoints })
    if not @script_status.script_engine and @body =~ SUITE_REGEX
      # Process the suite file in this context so we can load it
      # TODO: Do we need to worry about success or failure of the suite processing?
      ::Script.process_suite(@script_status.filename, @body, new_process: false, scope: @script_status.scope)
      # Call load_utility to parse the suite and allow for individual methods to be executed
      load_utility(@script_status.filename)
    end
  end

  # Called to update the running script state every time the state or line_no changes
  def update_running_script_store(state = nil)
    @script_status.state = state if state
    @script_status.update(queued: true)
  end

  def parse_options(options)
    settings = {}
    if options.include?('manual')
      settings['Manual'] = true
      $manual = true
    else
      settings['Manual'] = false
      $manual = false
    end
    if options.include?('pauseOnError')
      settings['Pause on Error'] = true
      @@pause_on_error = true
    else
      settings['Pause on Error'] = false
      @@pause_on_error = false
    end
    if options.include?('continueAfterError')
      settings['Continue After Error'] = true
      @continue_after_error = true
    else
      settings['Continue After Error'] = false
      @continue_after_error = false
    end
    if options.include?('abortAfterError')
      settings['Abort After Error'] = true
      OpenC3::Test.abort_on_exception = true
    else
      settings['Abort After Error'] = false
      OpenC3::Test.abort_on_exception = false
    end
    if options.include?('loop')
      settings['Loop'] = true
    else
      settings['Loop'] = false
    end
    if options.include?('breakLoopOnError')
      settings['Break Loop On Error'] = true
    else
      settings['Break Loop On Error'] = false
    end
    OpenC3::SuiteRunner.settings = settings
  end

  # Let the script continue pausing if in step mode
  def continue
    @go = true
    @pause = true if @step
  end

  # Sets step mode and lets the script continue but with pause set
  def step
    running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :step, filename: @script_status.current_filename, line_no: @script_status.line_no, state: @script_status.state })
    @step = true
    @go = true
    @pause = true
  end

  # Clears step mode and lets the script continue
  def go
    @step = false
    @go = true
    @pause = false
  end

  def go?
    temp = @go
    @go = false
    temp
  end

  def pause
    @pause = true
    @go    = false
  end

  def pause?
    @pause
  end

  def stop
    if @@run_thread
      @stop = true
      @script_status.end_time = Time.now.utc.iso8601
      update_running_script_store("stopped")
      OpenC3.kill_thread(self, @@run_thread)
      @@run_thread = nil
    end
  end

  def stop?
    @stop
  end

  def clear_prompt
    # Allow things to continue once the prompt is cleared
    running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :script, prompt_complete: @prompt_id })
    @prompt_id = nil
  end

  # Private methods

  def graceful_kill
    @stop = true
  end

  def initialize_variables
    @@error = nil
    @go = false
    @pause = false
    @step = false
    @stop = false
    @retry_needed = false
    @use_instrumentation = true
    @call_stack = []
    @pre_line_time = Time.now.sys
    @exceptions = nil
    @script_binding = nil
    @inline_eval = nil
    @script_status.current_filename = @script_status.filename
    @script_status.line_no = 0
    @current_file = nil
    @execute_while_paused_info = nil
    @executing_selection = false
    @start_stack = []
  end

  def unique_filename
    if @script_status.filename and !@script_status.filename.empty?
      return @script_status.filename
    else
      return "Untitled" + @script_status.id.to_s
    end
  end

  def stop_message_log
    metadata = {
      "id" => @script_status.id,
      "user" => @script_status.username,
      "scriptname" => unique_filename()
    }
    if @@message_log
      @script_status.log = @@message_log.stop(true, metadata: metadata)
      @script_status.update()
    end
    @@message_log = nil
  end

  def self.instance
    @@instance
  end

  def self.instance=(value)
    @@instance = value
  end

  def self.run_thread?
    Thread.current == @@run_thread
  end

  def self.line_delay
    @@line_delay
  end

  def self.line_delay=(value)
    @@line_delay = value
  end

  def self.max_output_characters
    @@max_output_characters
  end

  def self.max_output_characters=(value)
    @@max_output_characters = value
  end

  def self.breakpoints
    @@breakpoints
  end

  def self.instrumented_cache
    @@instrumented_cache
  end

  def self.instrumented_cache=(value)
    @@instrumented_cache = value
  end

  def self.file_cache
    @@file_cache
  end

  def self.file_cache=(value)
    @@file_cache = value
  end

  def self.pause_on_error
    @@pause_on_error
  end

  def self.pause_on_error=(value)
    @@pause_on_error = value
  end

  def text
    @body
  end

  def retry_needed
    @retry_needed = true
  end

  def run
    if @script_status.suite_runner
      # Normalize the received hash through the shared helper so options/method
      # defaults and validation match what openc3cli and the GUI construct.
      sr = OpenC3::SuiteRunner.build_options(
        suite: @script_status.suite_runner['suite'],
        group: @script_status.suite_runner['group'],
        script: @script_status.suite_runner['script'],
        method: @script_status.suite_runner['method'],
        options: @script_status.suite_runner['options'],
      )
      parse_options(sr['options'])
      if sr['script']
        run_text("OpenC3::SuiteRunner.start(#{sr['suite']}, #{sr['group']}, '#{sr['script']}')", initial_filename: "SCRIPTRUNNER")
      elsif sr['group']
        run_text("OpenC3::SuiteRunner.#{sr['method']}(#{sr['suite']}, #{sr['group']})", initial_filename: "SCRIPTRUNNER")
      else
        run_text("OpenC3::SuiteRunner.#{sr['method']}(#{sr['suite']})", initial_filename: "SCRIPTRUNNER")
      end
    else
      if not @script_engine and (@script_status.start_line_no != 1 or !@script_status.end_line_no.nil?)
        run_text("", initial_filename: "SCRIPTRUNNER")
      else
        run_text(@body)
      end
    end
  end

  def self.instrument_script(text, filename, mark_private = false, line_offset: 0, cache: true)
    if cache and filename and !filename.empty?
      @@file_cache[filename] = text.clone
    end

    ruby_lex_utils = RubyLexUtils.new
    instrumented_text = ''

    @cancel_instrumentation = false
    num_lines = text.num_lines.to_f
    num_lines = 1 if num_lines < 1
    instrumented_text =
      instrument_script_implementation(ruby_lex_utils,
                                       text,
                                       num_lines,
                                       filename,
                                       mark_private,
                                       line_offset)

    raise OpenC3::StopScript if @cancel_instrumentation
    instrumented_text
  end

  def self.instrument_script_implementation(ruby_lex_utils,
                                            text,
                                            _num_lines,
                                            filename,
                                            mark_private = false,
                                            line_offset = 0)
    if mark_private
      instrumented_text = 'private; '
    else
      instrumented_text = ''
    end

    ruby_lex_utils.each_lexed_segment(text) do |segment, instrumentable, inside_begin, line_no|
      return nil if @cancel_instrumentation
      instrumented_line = ''
      if instrumentable
        # Add a newline if it's empty to ensure the instrumented code has
        # the same number of lines as the original script
        if segment.strip.empty?
          instrumented_text << "\n"
          next
        end

        # Create a variable to hold the segment's return value
        instrumented_line << "__return_val = nil; "

        # If not inside a begin block then create one to catch exceptions
        unless inside_begin
          instrumented_line << 'begin; '
        end

        # Add preline instrumentation
        instrumented_line << "RunningScript.instance.script_binding = binding(); "\
          "RunningScript.instance.pre_line_instrumentation('#{filename}', #{line_no + line_offset}); "

        # Add the actual line
        instrumented_line << "__return_val = begin; "
        instrumented_line << segment
        instrumented_line.chomp!

        # Add postline instrumentation
        instrumented_line << " end; RunningScript.instance.post_line_instrumentation('#{filename}', #{line_no + line_offset}); "

        # Complete begin block to catch exceptions
        unless inside_begin
          instrumented_line << "rescue Exception => eval_error; "\
          "retry if RunningScript.instance.exception_instrumentation(eval_error, '#{filename}', #{line_no + line_offset}); end; "
        end

        instrumented_line << " __return_val\n"
      else
        unless segment =~ /^\s*end\s*$/ or segment =~ /^\s*when .*$/
          num_left_brackets = segment.count('{')
          num_right_brackets = segment.count('}')
          num_left_square_brackets = segment.count('[')
          num_right_square_brackets = segment.count(']')

          if (num_right_brackets > num_left_brackets) ||
            (num_right_square_brackets > num_left_square_brackets)
            instrumented_line = segment
          else
            instrumented_line = "RunningScript.instance.pre_line_instrumentation('#{filename}', #{line_no + line_offset}); " + segment
          end
        else
          instrumented_line = segment
        end
      end

      instrumented_text << instrumented_line
    end
    instrumented_text
  end

  def pre_line_instrumentation(filename, line_number)
    @pre_line_time = Time.now.sys
    @script_status.current_filename = filename
    @script_status.line_no = line_number
    if @use_instrumentation
      # Clear go
      @go = false

      # Handle stopping mid-script if necessary
      raise OpenC3::StopScript if @stop

      # Handle a goto requested while running
      check_execute_while_paused(pause: false)

      handle_potential_tab_change(filename)

      # Adjust line number for offset in main script
      line_number = line_number + @line_offset
      detail_string = nil
      if filename
        detail_string = File.basename(filename) << ':' << line_number.to_s
        OpenC3::Logger.detail_string = detail_string
      end

      update_running_script_store("running")
      running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :line, filename: @script_status.current_filename, line_no: @script_status.line_no, state: @script_status.state })
      handle_pause(filename, line_number)
      handle_line_delay()
    end
  end

  def post_line_instrumentation(filename, line_number)
    if @use_instrumentation
      line_number = line_number + @line_offset
      handle_output_io(filename, line_number)
    end
  end

  def exception_instrumentation(error, filename, line_number)
    if error.class <= OpenC3::StopScript || error.class <= OpenC3::SkipScript || !@use_instrumentation
      raise error
    elsif !error.eql?(@@error)
      line_number = line_number + @line_offset
      handle_exception(error, false, filename, line_number)
    end
  end

  def perform_wait(prompt)
    mark_waiting()
    wait_for_go_or_stop(prompt: prompt)
  end

  def perform_pause
    mark_paused()
    wait_for_go_or_stop()
  end

  def perform_breakpoint(filename, line_number)
    mark_breakpoint()
    scriptrunner_puts "Hit Breakpoint at #{filename}:#{line_number}"
    handle_output_io(filename, line_number)
    wait_for_go_or_stop()
  end

  def debug(debug_text)
    handle_output_io()

    # GOTO 32 and Goto(32) call the goto script API, which hands off to
    # execute_while_paused because debug doesn't run on the run thread
    goto_text = RunningScript.normalize_debug_goto(debug_text)
    debug_text = goto_text if goto_text

    use_script_engine = false
    extension = File.extname(current_filename()).to_s.downcase
    if @script_engine and extension != ".py" and !goto_text
      use_script_engine = true
    end

    if not use_script_engine
      if @script_binding
        # Check for accessing an instance variable or local
        if debug_text =~ /^@\S+$/ || @script_binding.local_variables.include?(debug_text.to_sym)
          debug_text = "puts #{debug_text}" # Automatically add puts to print it
        end
        eval(debug_text, @script_binding, 'debug', 1)
      else
        Object.class_eval(debug_text, 'debug', 1)
      end
    else
      @script_engine.debug(debug_text)
    end

    handle_output_io()
  rescue Exception => e
    if e.class == DRb::DRbConnError
      OpenC3::Logger.error("Error Connecting to Command and Telemetry Server")
    else
      OpenC3::Logger.error(e.formatted)
    end
    handle_output_io()
  end

  def self.set_breakpoint(filename, line_number)
    @@breakpoints[filename] ||= {}
    @@breakpoints[filename][line_number] = true
  end

  def self.clear_breakpoint(filename, line_number)
    @@breakpoints[filename] ||= {}
    @@breakpoints[filename].delete(line_number) if @@breakpoints[filename][line_number]
  end

  def self.clear_breakpoints(filename = nil)
    if filename == nil or filename.empty?
      @@breakpoints = {}
    else
      @@breakpoints.delete(filename)
    end
  end

  def clear_breakpoints
    ScriptRunnerFrame.clear_breakpoints(unique_filename())
  end

  def current_backtrace
    trace = []
    if @@run_thread
      temp_trace = @@run_thread.backtrace
      temp_trace.each do |line|
        next if line.include?(OpenC3::PATH)    # Ignore OpenC3 internals
        next if line.include?('lib/ruby/gems') # Ignore system gems
        next if line.include?('app/models/running_script') # Ignore this file
        trace << line
      end
    end
    trace
  end

  # bind_variables of nil binds only when filename is the currently running file
  def execute_while_paused(filename, line_no = 1, end_line_no = nil, bind_variables = nil)
    state = @script_status.state
    if end_line_no.nil? and @executing_selection
      # A goto inside Execute Selection would end the whole script when it completes
      scriptrunner_puts("Cannot goto while Execute Selection is running")
    elsif end_line_no.nil? and state == 'running' and !@use_instrumentation
      # The goto would wait for the next instrumented line, which may be far away
      scriptrunner_puts("Cannot goto while instrumentation is disabled")
    # Goto while running jumps at the start of the next line (see pre_line_instrumentation)
    elsif ['paused', 'error', 'breakpoint'].include?(state) or (state == 'running' and end_line_no.nil?)
      @@execute_while_paused_mutex.synchronize do
        @execute_while_paused_info = { filename: filename, line_no: line_no, end_line_no: end_line_no, bind_variables: bind_variables }
      end
    else
      scriptrunner_puts("Cannot execute selection unless script is paused, breakpoint, or in error state. Cannot goto unless script is running, paused, breakpoint, or in error state.")
    end
  end

  # The debug prompt accepts goto in any case: GOTO 32, Goto(32), goto "other.rb", 12
  # Returns the text with goto lowercased so it calls the goto script API, or
  # nil if the text is not a goto
  def self.normalize_debug_goto(debug_text)
    text = debug_text.strip
    return nil unless /\Agoto(?=[\s(]|\z)/i.match?(text)

    'goto' + text[4..]
  end

  def scriptrunner_puts(string, color = 'BLACK')
    line_to_write = Time.now.sys.formatted + " (SCRIPTRUNNER): " + string
    # Write to STDOUT rather than $stdout. While a script runs $stdout also
    # feeds @output_io, so handle_output_io would publish this line a second
    # time. Log it directly instead so the message log still has it.
    STDOUT.puts line_to_write
    message_log.write(line_to_write + "\n", true) if @capturing_output
    running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :output, line: line_to_write, color: color })
  end

  def handle_output_io(filename = nil, line_number = nil)
    filename = @script_status.current_filename if filename.nil?
    line_number = @script_status.line_no if line_number.nil?

    @output_time = Time.now.sys
    if @output_io.string[-1..-1] == "\n"
      time_formatted = Time.now.sys.formatted
      color = 'BLACK'
      lines_to_write = ''
      out_line_number = line_number.to_s
      out_filename = File.basename(filename) if filename

      # Build each line to write
      string = @output_io.string.clone
      @output_io.string = @output_io.string[string.length..-1]
      line_count = 0
      string.each_line(chomp: true) do |out_line|
        begin
          json = JSON.parse(out_line, allow_nan: true, create_additions: true)
          time_formatted = Time.parse(json["@timestamp"]).sys.formatted if json["@timestamp"]
          if json["log"]
            out_line = json["log"]
          elsif json["message"]
            out_line = json["message"]
          end
        rescue
          # Regular output
        end

        if out_line.length >= 25 and out_line[0..1] == '20' and out_line[10] == ' ' and out_line[23..24] == ' ('
          line_to_write = out_line
        else
          if filename
            line_to_write = time_formatted + " (#{out_filename}:#{out_line_number}): " + out_line
          else
            line_to_write = time_formatted + " (SCRIPTRUNNER): " + out_line
            color = 'BLUE'
          end
        end
        lines_to_write << (line_to_write + "\n")
        line_count += 1
      end # string.each_line

      if lines_to_write.length > @@max_output_characters
        # We want the full @@max_output_characters so don't subtract the additional "ERROR: ..." text
        published_lines = lines_to_write[0...@@max_output_characters]
        published_lines << "\nERROR: Too much to publish. Truncating #{lines_to_write.length} characters of output to #{@@max_output_characters} characters.\n"
      else
        published_lines = lines_to_write
      end
      running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :output, line: published_lines.as_json(), color: color })
      # Add to the message log. Flush so the file on disk stays current while
      # the script is paused or waiting, not only when the log is stopped.
      message_log.write(lines_to_write, true)
    end
  end

  def graceful_kill
    # Just to avoid warning
  end

  def wait_for_go_or_stop(error = nil, prompt: nil)
    count = -1
    @go = false
    @prompt_id = prompt['id'] if prompt
    until (@go or @stop)
      if prompt
        discard_goto_during_prompt()
      else
        check_execute_while_paused()
      end
      sleep(0.01)
      count += 1
      if count % 100 == 0 # Approximately Every Second
        running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :line, filename: @script_status.current_filename, line_no: @script_status.line_no, state: @script_status.state })
        running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :script, method: prompt['method'], prompt_id: prompt['id'], args: prompt['args'], kwargs: prompt['kwargs'] }) if prompt
      end
    end
    clear_prompt() if prompt
    RunningScript.instance.prompt_id = nil
    @go = false
    mark_running()
    raise OpenC3::StopScript if @stop
    raise error if error and !@continue_after_error
  end

  def wait_for_go_or_stop_or_retry(error = nil)
    count = 0
    @go = false
    until (@go or @stop or @retry_needed)
      check_execute_while_paused()
      sleep(0.01)
      count += 1
      if (count % 100) == 0 # Approximately Every Second
        running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :line, filename: @script_status.current_filename, line_no: @script_status.line_no, state: @script_status.state })
      end
    end
    @go = false
    mark_running()
    raise OpenC3::StopScript if @stop
    raise error if error and !@continue_after_error
  end

  # pause: true (the default) lands a goto paused on its line so the user can inspect
  # it before Step or Go. pre_line_instrumentation passes false to jump while running.
  def check_execute_while_paused(pause: true)
    info = take_execute_while_paused_info()
    if info
      bind_variables = info[:bind_variables]
      if bind_variables.nil?
        bind_variables = (@script_status.current_filename == info[:filename])
      end
      if info[:end_line_no]
        # Execute Selection While Paused
        state = @script_status.state
        current_filename = @script_status.current_filename
        line_no = @script_status.line_no
        # Restore rather than clear because a selection can pause and run another
        previous_executing_selection = @executing_selection
        @executing_selection = true
        begin
          start(info[:filename], line_no: info[:line_no], end_line_no: info[:end_line_no], bind_variables: bind_variables)
        ensure
          @executing_selection = previous_executing_selection
        end
        # Need to restore state after returning so that the correct line will be shown in ScriptRunner
        @script_status.state = state
        @script_status.current_filename = current_filename
        @script_status.line_no = line_no
        @script_status.update(queued: true)
        running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :line, filename: @script_status.current_filename, line_no: @script_status.line_no, state: @script_status.state })
      else
        # Goto: pause before executing the first line at the new location
        previous_pause = @pause
        @pause = true if pause
        begin
          start(info[:filename], line_no: info[:line_no], bind_variables: bind_variables, complete: true)
        rescue InvalidStartLineError => e
          # Nothing ran, so stay where we are rather than entering the error state
          @pause = previous_pause
          scriptrunner_puts(e.message, 'RED')
        end
      end
    end
  end

  # Return the queued goto or execute selection and clear it in one step. Reading
  # and clearing separately could drop one the debug thread queues in between.
  def take_execute_while_paused_info
    @@execute_while_paused_mutex.synchronize do
      info = @execute_while_paused_info
      @execute_while_paused_info = nil
      info
    end
  end

  # A goto accepted while the script was running can still be queued when the
  # script stops on a prompt. Running it there would leave the prompt open, so
  # drop it and tell the user.
  def discard_goto_during_prompt
    info = take_execute_while_paused_info()
    return unless info

    scriptrunner_puts("Goto to line #{info[:line_no]} canceled because the script is waiting on a prompt. Answer the prompt and try again.", 'RED')
  end

  def mark_running
    update_running_script_store("running")
    running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :line, filename: @script_status.current_filename, line_no: @script_status.line_no, state: @script_status.state })
  end

  def mark_paused
    update_running_script_store("paused")
    running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :line, filename: @script_status.current_filename, line_no: @script_status.line_no, state: @script_status.state })
  end

  def mark_waiting
    update_running_script_store("waiting")
    running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :line, filename: @script_status.current_filename, line_no: @script_status.line_no, state: @script_status.state })
  end

  def mark_error
    update_running_script_store("error")
    running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :line, filename: @script_status.current_filename, line_no: @script_status.line_no, state: @script_status.state })
  end

  def mark_crashed
    @script_status.end_time = Time.now.utc.iso8601
    update_running_script_store("crashed")
    running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :line, filename: @script_status.current_filename, line_no: @script_status.line_no, state: @script_status.state })
  end

  def mark_completed
    @script_status.end_time = Time.now.utc.iso8601
    update_running_script_store("completed")
    running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :line, filename: @script_status.current_filename, line_no: @script_status.line_no, state: @script_status.state })
    if OpenC3::SuiteRunner.suite_results
      OpenC3::SuiteRunner.suite_results.complete
      # context looks like the following:
      # MySuite:ExampleGroup:script_2
      # MySuite:ExampleGroup Manual Setup
      # MySuite Manual Teardown
      init_split = OpenC3::SuiteRunner.suite_results.context.split()
      parts = init_split[0].split(':')
      if parts[2]
        # Remove test_ or script_ because it doesn't add any info
        parts[2] = parts[2].sub(/^test_/, '').sub(/^script_/, '')
      end
      parts.map! { |part| part[0..9] } # Only take the first 10 characters to prevent huge filenames
      # If the initial split on whitespace has more than 1 item it means
      # a Manual Setup or Teardown was performed. Add this to the filename.
      # NOTE: We're doing this here with a single underscore to preserve
      # double underscores as Suite, Group, Script delimiters
      if parts[1] and init_split.length > 1
        parts[1] += "_#{init_split[-1]}"
      elsif parts[0] and init_split.length > 1
        parts[0] += "_#{init_split[-1]}"
      end
      @suite_report = OpenC3::SuiteRunner.suite_results.report
      # Write out the report to a local file
      log_dir = File.join(RAILS_ROOT, 'tmp', 'script_logs')
      FileUtils.mkdir_p(log_dir)
      filename = File.join(log_dir, File.build_timestamped_filename(['sr', parts.join('__')]))
      File.open(filename, 'wb') do |file|
        file.write(OpenC3::SuiteRunner.suite_results.report)
      end
      # Generate the bucket key by removing the date underscores in the filename to create the bucket file structure
      bucket_key = File.join("#{@script_status.scope}/tool_logs/sr/", File.basename(filename)[0..9].gsub("_", ""), File.basename(filename))
      metadata = {
        # Note: The chars '(' and ')' are used by RunningScripts.vue to differentiate between script logs
        "id" => @script_status.id,
        "user" => @script_status.username,
        "scriptname" => "#{@script_status.current_filename} (#{OpenC3::SuiteRunner.suite_results.context.strip})"
      }
      thread = OpenC3::BucketUtilities.move_log_file_to_bucket(filename, bucket_key, metadata: metadata)
      # Wait for the file to get moved to S3 because after this the process will likely die
      @script_status.report = bucket_key
      @script_status.update(queued: true)
      thread.join
    end
    shutdown_msg = "shutdown"
    if RunningScript.signing_key
      shutdown_msg = OpenC3::ScriptMessageSigning.sign(RunningScript.signing_key, "shutdown")
    end
    running_script_publish("cmd-running-script-channel:#{@script_status.id}", shutdown_msg)
  end

  def mark_breakpoint
    update_running_script_store("breakpoint")
    running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :line, filename: @script_status.current_filename, line_no: @script_status.line_no, state: @script_status.state })
  end

  def run_text(text,
               initial_filename: nil)
    initialize_variables()
    saved_instance = @@instance
    saved_run_thread = @@run_thread
    @@instance = self

    @@run_thread = Thread.new do
      begin
        # Capture STDOUT and STDERR
        $stdout.add_stream(@output_io)
        $stderr.add_stream(@output_io)
        @capturing_output = true

        output = "Starting script: #{File.basename(@script_status.filename)}"
        output += " in DISCONNECT mode" if $disconnect
        output += ", line_delay = #{@@line_delay}"
        scriptrunner_puts(output)
        handle_output_io()

        # Start Output Thread
        @@output_thread = Thread.new { output_thread() } unless @@output_thread

        if @script_status.start_line_no != 1 or !@script_status.end_line_no.nil?
          if @script_status.end_line_no.nil?
            # Run From Line / Goto line
            start(@script_status.filename, line_no: @script_status.start_line_no, complete: true)
          else
            # Execute Selection
            start(@script_status.filename, line_no: @script_status.start_line_no, end_line_no: @script_status.end_line_no, complete: true)
          end
        elsif @script_engine
          @script_engine.run_text(text, filename: @script_status.filename)
        else
          if initial_filename == 'SCRIPTRUNNER'
            # Don't instrument pseudo scripts
            instrument_filename = initial_filename
            instrumented_script = text
          else
            # Instrument everything else
            instrument_filename = @script_status.filename
            instrument_filename = initial_filename if initial_filename
            instrumented_script = self.class.instrument_script(text, instrument_filename, true)
          end

          # Execute the script with warnings disabled
          OpenC3.disable_warnings do
            @pre_line_time = Time.now.sys
            Object.class_eval(instrumented_script, instrument_filename, 1)
          end
        end

        handle_output_io()
        scriptrunner_puts "Script completed: #{@script_status.filename}"

      rescue Exception => e # rubocop:disable Lint/RescueException
        if e.class <= OpenC3::StopScript or e.class <= OpenC3::SkipScript
          handle_output_io()
          scriptrunner_puts "Script stopped: #{@script_status.filename}"
        else
          filename, line_number = e.source
          handle_exception(e, true, filename, line_number)
          handle_output_io()
          scriptrunner_puts "Exception in Control Statement - Script stopped: #{@script_status.filename}"
          mark_crashed()
        end
      ensure
        # Stop Capturing STDOUT and STDERR
        # Check for remove_stream because if the tool is quitting the
        # OpenC3::restore_io may have been called which sets $stdout and
        # $stderr to the IO constant
        $stdout.remove_stream(@output_io) if $stdout.respond_to? :remove_stream
        $stderr.remove_stream(@output_io) if $stderr.respond_to? :remove_stream
        @capturing_output = false

        # Clear run thread and instance to indicate we are no longer running
        @@instance = saved_instance
        @@run_thread = saved_run_thread
        @active_script = @script
        @script_binding = nil
        # Set the current_filename to the original file and the line_no to 0
        # so the mark_complete method will signal the frontend to reset to the original
        @script_status.current_filename = @script_status.filename
        @script_status.line_no = 0
        if @@output_thread and not @@instance
          @@cancel_output = true
          @@output_sleeper.cancel
          OpenC3.kill_thread(self, @@output_thread)
          @@output_thread = nil
        end
        mark_completed()
      end
    end
  end

  def handle_potential_tab_change(filename)
    # Make sure the correct file is shown in script runner
    if @current_file != filename
      if @call_stack.include?(filename)
        index = @call_stack.index(filename)
      else # new file
        @call_stack.push(filename.dup)
        load_file_into_script(filename)
      end

      @current_file = filename
    end
  end

  def handle_pause(filename, line_number)
    breakpoint = false
    breakpoint = true if @@breakpoints[filename] and @@breakpoints[filename][line_number]

    filename = File.basename(filename)
    if @pause
      @pause = false unless @step
      if breakpoint
        perform_breakpoint(filename, line_number)
      else
        perform_pause()
      end
    else
      perform_breakpoint(filename, line_number) if breakpoint
    end
  end

  def handle_line_delay
    if @@line_delay > 0.0
      sleep_time = @@line_delay - (Time.now.sys - @pre_line_time)
      sleep(sleep_time) if sleep_time > 0.0
    end
  end

  def handle_exception(error, fatal, filename = nil, line_number = 0)
    @exceptions ||= []
    @exceptions << error
    @script_status.errors ||= []
    @script_status.errors << error.formatted
    @@error = error

    if error.class == DRb::DRbConnError
      OpenC3::Logger.error("Error Connecting to Command and Telemetry Server")
    elsif error.class == OpenC3::CheckError
      OpenC3::Logger.error(error.message)
    else
      OpenC3::Logger.error(error.class.to_s.split('::')[-1] + ' : ' + error.message)
      if ENV['OPENC3_FULL_BACKTRACE']
        OpenC3::Logger.error(error.backtrace.join("\n\n"))
      end
    end
    handle_output_io(filename, line_number)

    raise error if !@@pause_on_error and !@continue_after_error and !fatal

    if !fatal and @@pause_on_error
      mark_error()
      wait_for_go_or_stop_or_retry(error)
    end

    if @retry_needed
      @retry_needed = false
      true
    else
      false
    end
  end

  def load_file_into_script(filename)
    mark_breakpoints(filename)
    breakpoints = @@breakpoints[filename]&.filter { |_, present| present }&.map { |line_number, _| line_number - 1 } # -1 because frontend lines are 0-indexed
    breakpoints ||= []
    cached = @@file_cache[filename]
    if cached
      @body = cached
      running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :file, filename: filename, text: @body.to_utf8, breakpoints: breakpoints })
    else
      text = ::Script.body(@script_status.scope, filename)
      raise "Script not found during load/require: #{filename}" if text.nil?
      @@file_cache[filename] = text
      @body = text
      running_script_anycable_publish("running-script-channel:#{@script_status.id}", { type: :file, filename: filename, text: @body.to_utf8, breakpoints: breakpoints })
    end
  end

  def mark_breakpoints(filename)
    breakpoints = @@breakpoints[filename]
    if breakpoints
      breakpoints.each do |line_number, present|
        RunningScript.set_breakpoint(filename, line_number) if present
      end
    else
      ::Script.get_breakpoints(@script_status.scope, filename).each do |line_number|
        RunningScript.set_breakpoint(filename, line_number + 1)
      end
    end
  end

  def redirect_io
    # Redirect Standard Output and Standard Error
    $stdout = OpenC3::Stdout.instance
    $stderr = OpenC3::Stderr.instance
    OpenC3::Logger.stdout = true
    OpenC3::Logger.level = OpenC3::Logger.default_level
  end

  def output_thread
    @@cancel_output = false
    @@output_sleeper = OpenC3::Sleeper.new
    begin
      loop do
        break if @@cancel_output
        handle_output_io() if (Time.now.sys - @output_time) > 5.0
        break if @@cancel_output
        break if @@output_sleeper.sleep(1.0)
      end # loop
    rescue => e
      # Qt.execute_in_main_thread(true) do
      #  ExceptionDialog.new(self, error, "Output Thread")
      # end
    end
  end

end
