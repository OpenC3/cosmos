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

require 'tempfile'
require 'openc3/utilities/target_file'
require 'openc3/models/setting_model'
require 'openc3/utilities/python_venv'
require 'openc3/utilities/script_env'
require 'openc3/utilities/running_script'
require 'openc3/script/suite'
require 'openc3/script/suite_runner'
require 'openc3/tools/test_runner/test'

OpenC3.require_file 'openc3/utilities/store'

class Script < OpenC3::TargetFile
  # Script lifecycle states and the transitions allowed from each state
  LIFECYCLE_STATES = %w(development review approved)
  LIFECYCLE_TRANSITIONS = {
    'development' => %w(review approved),
    'review' => %w(development approved),
    'approved' => %w(review development),
  }

  def self.all(scope, target = nil)
    super(scope, nil, target: target) # No path matchers
  end

  # Times try_lock and unlock retry when another lock change in the scope
  # interrupts their transaction
  LOCK_RETRIES = 10

  # Script locks say who is editing or running a script. Each is stored as JSON
  # with the username and the lock_id of the Script Runner tab that holds it.
  # The lock_id is nil for locks taken by script_lock, which can't tell tabs
  # apart. COSMOS Core users all share one username, so the lock_id is what
  # keeps one tab from releasing a lock another tab holds.

  # Takes the lock, replacing anyone else's
  def self.lock(scope, name, username, lock_id: nil)
    OpenC3::Store.hset(lock_key(scope), strip_modified(name), lock_value(username, lock_id))
  end

  # Takes the lock unless someone else holds it. Returns true when the caller
  # holds the lock, otherwise the username of the holder.
  def self.try_lock(scope, name, username, lock_id: nil)
    key = lock_key(scope)
    field = strip_modified(name)
    value = lock_value(username, lock_id)
    OpenC3::Store.instance.redis_pool.with do |redis|
      LOCK_RETRIES.times do
        redis.watch(key) do
          holder = parse_lock(redis.hget(key, field))
          if holder and !(holder['username'] == username and holder['id'] == lock_id)
            redis.unwatch
            return holder['username']
          end
          # multi returns nil if another lock change in the scope got in first
          return true if redis.multi { |multi| multi.hset(key, field, value) }
        end
      end
    end
    raise "Unable to lock #{name}, please try again"
  end

  # Without a username, releases the lock whoever holds it. With a username,
  # releases it only if that user holds it, and with a lock_id only if that
  # tab holds it. Returns true if the lock was released.
  def self.unlock(scope, name, username: nil, lock_id: nil)
    key = lock_key(scope)
    field = strip_modified(name)
    return OpenC3::Store.hdel(key, field) > 0 unless username

    OpenC3::Store.instance.redis_pool.with do |redis|
      LOCK_RETRIES.times do
        redis.watch(key) do
          holder = parse_lock(redis.hget(key, field))
          if holder.nil? or holder['username'] != username or (lock_id and holder['id'] != lock_id)
            redis.unwatch
            return false
          end
          return true if redis.multi { |multi| multi.hdel(key, field) }
        end
      end
    end
    raise "Unable to unlock #{name}, please try again"
  end

  # Returns the username holding the lock, or false if the script is unlocked
  def self.locked?(scope, name)
    holder = parse_lock(OpenC3::Store.hget(lock_key(scope), strip_modified(name)))
    holder ? holder['username'] : false
  end

  def self.lock_key(scope)
    "#{scope}__script-locks"
  end

  def self.lock_value(username, lock_id)
    JSON.generate({ 'username' => username, 'id' => lock_id })
  end

  # Returns the lock as a hash with 'username' and 'id', or nil if unlocked.
  # Older locks hold only a username. Those were taken whenever an editor
  # opened a script and were often never released, so they're ignored.
  def self.parse_lock(value)
    return nil unless value

    lock = JSON.parse(value)
    lock.is_a?(Hash) && lock['username'] ? lock : nil
  rescue JSON::ParserError
    nil
  end

  def self.get_breakpoints(scope, name)
    breakpoints = OpenC3::Store.hget("#{scope}__script-breakpoints", strip_modified(name))
    return JSON.parse(breakpoints, allow_nan: true, create_additions: true) if breakpoints
    []
  end

  def self.temp_file?(name)
    strip_modified(name).start_with?("#{TEMP_FOLDER}/")
  end

  # Whether the Script Lifecycle feature is active: the Admin/Settings flag is
  # on AND the git-backed version store is available (Enterprise). Both are
  # required since the lifecycle is tracked as git commits/tags.
  def self.lifecycle_enabled?
    return false unless defined?(::VersionStore) && ::VersionStore.enabled?

    setting = OpenC3::SettingModel.get(name: 'script_runner_lifecycle')
    return false unless setting

    setting['data'] == true || setting['data'] == 'true'
  end

  def self.lifecycle(scope, name)
    return { 'state' => 'development', 'history' => [] } if temp_file?(name)
    return { 'state' => 'development', 'history' => [] } unless lifecycle_enabled?
    ::VersionStore.lifecycle(scope: scope, name: strip_modified(name))
  end

  # current: the caller-known current state; pass it to avoid a redundant git
  # read when the controller has already fetched it for transition validation.
  def self.set_lifecycle(scope, name, state, username, comment, current: nil)
    raise "Cannot set lifecycle on temporary files" if temp_file?(name)
    raise "Script lifecycle is not enabled" unless lifecycle_enabled?

    name = strip_modified(name)
    current ||= lifecycle(scope, name)['state']
    ::VersionStore.set_lifecycle(scope: scope, name: name, from: current, to: state,
                                 username: username, comment: comment)
  end

  def self.process_suite(name, contents, new_process: true, username: nil, scope:, python_venv: nil)
    python = false
    python = true if File.extname(name) == '.py'

    start = Time.now

    if python
      temp = Tempfile.new(%w[suite .py])
    else
      temp = Tempfile.new(%w[suite .rb])
    end

    # Remove any carriage returns which ruby doesn't like
    temp.write(contents.gsub(/\r/, ' '))
    temp.close

    # We open a new process so as to not pollute the API with require
    success = true
    if new_process or python
      if python
        runner_path = File.join(RAILS_ROOT, 'scripts', 'run_suite_analysis.py')
        process_name = ENV['OPENC3_PYTHON_BIN'] || '/openc3/python/.venv/bin/python'
        process = ChildProcess.build(process_name, runner_path.to_s, scope, temp.path)
      else
        runner_path = File.join(RAILS_ROOT, 'scripts', 'run_suite_analysis.rb')
        process = ChildProcess.build('ruby', runner_path.to_s, scope, temp.path)
      end
      process.cwd = File.join(RAILS_ROOT, 'scripts')

      # Check for offline access token
      model = nil
      model = OpenC3::OfflineAccessModel.get_model(name: username, scope: scope) if username and username != ''

      # Keep secrets out of the child's environment (/proc/<pid>/environ keeps it
      # even after the child deletes them from ENV); the ones it needs go over stdin
      OpenC3::ScriptEnv.scrub_spawn_environment(process.environment)
      process.environment['OPENC3_API_CLIENT'] = ENV['OPENC3_API_CLIENT'] || 'api'
      if model and model.offline_access_token
        auth = OpenC3::OpenC3KeycloakAuthentication.new(ENV['OPENC3_KEYCLOAK_URL'])
        valid_token = auth.get_token_from_refresh_token(model.offline_access_token)
        if valid_token
          auth_secret = { 'token' => model.offline_access_token }
        else
          model.offline_access_token = nil
          model.update
          raise "offline_access token invalid for script"
        end
      else
        process.environment['OPENC3_API_USER'] = ENV['OPENC3_API_USER'] || nil
        if ENV['OPENC3_SERVICE_PASSWORD']
          auth_secret = { 'user' => ENV.fetch('OPENC3_API_USER', nil), 'password' => ENV.fetch('OPENC3_SERVICE_PASSWORD') }
        else
          # The viewer user doesn't have an offline access token (because they can't run scripts)
          # but they still want to be able to view suite files
          # Since processing a suite file requires running it they won't get the Suite chrome
          # so return nothing here and allow Script Runner to simply view the suite file
          return '', '', false
        end
      end
      process.environment['GEM_HOME'] = ENV['GEM_HOME'] || '/gems'
      process.environment['PYTHONUSERBASE'] = ENV['PYTHONUSERBASE'] || OpenC3::PythonVenv::DEFAULT_PYTHONUSERBASE
      # Preserve PYTHONPATH to ensure Python can find both UV venv and user packages
      process.environment['PYTHONPATH'] = ENV['PYTHONPATH'] || '.'

      # Suite analysis executes Python in a separate process before the script
      # itself is started. Give that process the same plugin venv visibility as
      # RunningScript so imports used while defining a suite can be resolved.
      if python
        OpenC3::PythonVenv.configure_for_script(
          process.environment, name: name, scope: scope, python_venv: python_venv
        )
      end

      # Spawned process should not be controlled by same Bundler constraints as spawning process
      ENV.each do |key, _value|
        if key =~ /^BUNDLE/
          process.environment[key] = nil
        end
      end
      process.environment['RUBYOPT'] = nil # Removes loading bundler setup
      process.environment['OPENC3_SCOPE'] = scope

      stdout = Tempfile.new("child-stdout")
      stdout.sync = true
      stderr = Tempfile.new("child-stderr")
      stderr.sync = true
      process.io.stdout = stdout
      process.io.stderr = stderr
      # Explicit stdout/stderr leave stdin free; duplex gives us a pipe to deliver auth
      process.duplex = true
      process.start
      begin
        # Secrets go over stdin (not env, which is readable via /proc/<pid>/environ)
        begin
          process.io.stdin.puts(JSON.generate({ 'auth' => auth_secret, 'env' => OpenC3::ScriptEnv.stdin_secrets }))
          process.io.stdin.close
        rescue StandardError
          process.stop # don't leave a child running without credentials
          [stdout, stderr].each do |f|
            f.close
            f.unlink
          rescue StandardError
            nil
          end
          raise
        end
        process.poll_for_exit(10) # wait for max 10s
      rescue ChildProcess::TimeoutError
        process.stop
        stderr_results = "Suite analysis timed out - possible infinite loop in script\n"
        success = false
      end
      stdout.rewind
      stdout_results = stdout.read
      stdout.close
      stdout.unlink
      stderr.rewind
      stderr_results ||= ""
      stderr_results += stderr.read
      stderr.close
      stderr.unlink
      success = process.exit_code == 0 if success
    else
      require temp.path
      stdout_results = OpenC3::SuiteRunner.build_suites.as_json().to_json(allow_nan: true)
    end
    temp.delete
    puts "Processed #{name} in #{Time.now - start} seconds"
    # Make sure we're getting the last line which should be the suite
    puts "Stdout Results:#{stdout_results}:"
    puts "Stderr Results:#{stderr_results}:"
    stdout_results = stdout_results.split("\n")[-1] if stdout_results
    return stdout_results, stderr_results, success
  end

  def self.create(params)
    existing = body(params[:scope], params[:name])
    # Commit if there is no existing or something has changed
    if existing.nil? or existing != params[:text]
      super(params[:scope], params[:name], params[:text])
    end
    breakpoints = params[:breakpoints]
    if breakpoints
      if breakpoints.empty?
        OpenC3::Store.hdel("#{params[:scope]}__script-breakpoints", params[:name])
      else
        OpenC3::Store.hset("#{params[:scope]}__script-breakpoints", params[:name],
          breakpoints.as_json().to_json(allow_nan: true))
      end
    end
  end

  def self.delete_temp(scope)
    files = super(scope)
    files.each do |name|
      OpenC3::Store.hdel("#{scope}__script-breakpoints", "#{TEMP_FOLDER}/#{File.basename(name)}")
    end
  end

  def self.destroy(scope, name)
    super(scope, name)
    OpenC3::Store.hdel("#{scope}__script-breakpoints", name)
    # Nobody can be editing a script that's gone, and a lock left behind would
    # lock out whoever next saves a script with the same name
    OpenC3::Store.hdel(lock_key(scope), strip_modified(name))
  end

  def self.run(
    scope,
    name,
    suite_runner = nil,
    disconnect = false,
    environment = nil,
    user_full_name = nil,
    username = nil,
    line_no = nil,
    end_line_no = nil,
    python_venv = nil
  )
    # Verify the script exists before spawning a run. Without this check a run
    # is started and the missing file only surfaces as a runtime error inside
    # the spawned process. Returning nil lets the caller return a 404.
    return nil unless Script.body(scope, name)
    RunningScript.spawn(scope, name, suite_runner, disconnect, environment, user_full_name, username, line_no, end_line_no, python_venv)
  end

  def self.instrumented(filename, text)
    language = detect_language(text, filename)
    if language == 'ruby'
      return {
        'title' => 'Instrumented Script',
        'description' =>
          RunningScript.instrument_script(
            text,
            filename,
            true,
          ).split("\n").as_json().to_json(allow_nan: true),
      }
    elsif language == 'python'
      start = Time.now
      temp = Tempfile.new(%w[instrument .py])
      temp.write(text)
      temp.close

      runner_path = File.join(RAILS_ROOT, 'scripts', 'run_instrument.py')
      process_name = ENV['OPENC3_PYTHON_BIN'] || '/openc3/python/.venv/bin/python'
      process = ChildProcess.build(process_name, runner_path.to_s, temp.path)
      process.cwd = File.join(RAILS_ROOT, 'scripts')
      # run_instrument.py is pure local AST work and needs no secrets
      OpenC3::ScriptEnv.scrub_spawn_environment(process.environment)

      stdout = Tempfile.new("child-stdout")
      stdout.sync = true
      stderr = Tempfile.new("child-stderr")
      stderr.sync = true
      process.io.stdout = stdout
      process.io.stderr = stderr
      process.start
      process.wait
      stdout.rewind
      stdout_results = stdout.read
      stdout.close
      stdout.unlink
      stderr.rewind
      stderr_results = stderr.read
      stderr.close
      stderr.unlink
      success = process.exit_code == 0
      puts "Processed Instrumenting #{filename} in #{Time.now - start} seconds"
      # Make sure we're getting the last line which should be the suite
      puts "Stdout Results:#{stdout_results}:"
      puts "Stderr Results:#{stderr_results}:"
      # stdout_results = stdout_results.split("\n")[-1] if stdout_results

      if success
        return {
          'title' => 'Instrumented Script',
          'description' =>
            stdout_results.to_s.split("\n").as_json().to_json(allow_nan: true),
        }
      else
        return {
          'title' => 'Error Instrumenting Script',
          'description' =>
            (stdout_results.to_s + stderr_results.to_s).split("\n").as_json().to_json(allow_nan: true),
        }
      end
    else
      return {
        'title' => 'Instrumenting Not Supported',
        'description' => ['Only Ruby and Python Support Viewing Instrumentation'].as_json.to_json,
      }
    end
  end

  def self.detect_language(text, filename = nil)
    if filename
      extension = File.extname(filename)
      if extension == '.rb'
        return 'ruby'
      elsif extension == '.py'
        return 'python'
      elsif extension.length > 0
        return 'other'
      end
    end

    return 'ruby' if text =~ /^\s*(require|load|puts) /
    return 'python' if text =~ /^\s*(import|from) /
    return 'ruby' if text =~ /^\s*end\s*$/
    return 'python' if text =~ /^\s*(if|def|while|else|elif|class).*:\s*$/
    return 'ruby' # otherwise guess Ruby
  end

  def self.mnemonics(filename, text)
    # Ruby and Python are currently handled in-browser
    # Script Engine Possibly
    extension = File.extname(filename).to_s.downcase
    script_engine_model = OpenC3::ScriptEngineModel.get_model(name: extension, scope: 'DEFAULT')
    if script_engine_model
      script_engine = script_engine_model.filename
      if File.extname(script_engine).to_s.downcase == '.py'
        process_name = ENV['OPENC3_PYTHON_BIN'] || '/openc3/python/.venv/bin/python'
        runner_path = File.join(RAILS_ROOT, 'scripts', 'script_engine_cmd.py')
      else
        process_name = 'ruby'
        runner_path = File.join(RAILS_ROOT, 'scripts', 'script_engine_cmd.rb')
      end

      tf = nil
      begin
        tf = Tempfile.new((['mnemonics', extension]))
        tf.write(text)
        tf.close()
        results, status = Open3.capture2e("#{process_name} \"#{runner_path}\" mnemonic_check \"#{tf.path}\"")
        lines = []
        if results and results.length > 0
          results.each_line do |line|
            lines << line
          end
          return(
            { 'title' => 'Mnemonics Check Failed', 'description' => lines.as_json().to_json(allow_nan: true) }
          )
        else
          return(
            {
              'title' => 'Mnemonics Check Successful',
              'description' => ["Mnemonics OK"].as_json().to_json(allow_nan: true),
            }
          )
        end
      ensure
        tf.unlink if tf
      end
    else
      raise "Unsupported script file type: #{extension}"
    end
  end

  def self.syntax(filename, text)
    if text.nil?
      return(
        { 'title' => 'Syntax Check Failed', 'description' => 'no text passed' }
      )
    end
    language = detect_language(text, filename)
    if language == 'ruby'
      check_process = IO.popen('ruby -c -rubygems 2>&1', 'r+')
      check_process.write("require 'openc3'; require 'openc3/script'; " + text)
      check_process.close_write
      results = check_process.readlines
      check_process.close
      if results
        if results.any?(/Syntax OK/)
          return(
            {
              'title' => 'Syntax Check Successful',
              'description' => results.as_json().to_json(allow_nan: true),
            }
          )
        else
          # Results is an array of strings like this: ":2: syntax error ..."
          # Normally the procedure comes before the first colon but since we
          # are writing to the process this is blank so we throw it away
          results.map! { |result| result.split(':')[1..-1].join(':') }
          return(
            { 'title' => 'Syntax Check Failed', 'description' => results.as_json().to_json(allow_nan: true) }
          )
        end
      else
        return(
          {
            'title' => 'Syntax Check Exception',
            'description' => 'Ruby syntax check unexpectedly returned nil',
          }
        )
      end
    elsif language == 'python'
      # Python
      tf = nil
      begin
        tf = Tempfile.new((['syntax', '.py']))
        tf.write(text)
        tf.close()
        process_name = ENV['OPENC3_PYTHON_BIN'] || '/openc3/python/.venv/bin/python'
        results, status = Open3.capture2e("#{process_name} -m py_compile #{tf.path}")
        lines = []
        success = status.respond_to?(:success?) ? status.success? : status == 0
        if !success || (results and results.length > 0)
          results.each_line do |line|
            lines << line
          end
          lines << "Syntax Error" if lines.empty?
          return(
            { 'title' => 'Syntax Check Failed', 'description' => lines.as_json().to_json(allow_nan: true) }
          )
        else
          return(
            {
              'title' => 'Syntax Check Successful',
              'description' => ["Syntax OK"].as_json().to_json(allow_nan: true),
            }
          )
        end
      ensure
        tf.unlink if tf
      end
    else
      # Script Engine Possibly
      extension = File.extname(filename).to_s.downcase
      script_engine_model = OpenC3::ScriptEngineModel.get_model(name: extension, scope: 'DEFAULT')
      if script_engine_model
        script_engine = script_engine_model.filename
        if File.extname(script_engine).to_s.downcase == '.py'
          process_name = ENV['OPENC3_PYTHON_BIN'] || '/openc3/python/.venv/bin/python'
          runner_path = File.join(RAILS_ROOT, 'scripts', 'script_engine_cmd.py')
        else
          process_name = 'ruby'
          runner_path = File.join(RAILS_ROOT, 'scripts', 'script_engine_cmd.rb')
        end

        tf = nil
        begin
          tf = Tempfile.new((['syntax', extension]))
          tf.write(text)
          tf.close()
          results, status = Open3.capture2e("#{process_name} \"#{runner_path}\" syntax_check \"#{tf.path}\"")
          lines = []
          if results and results.length > 0
            results.each_line do |line|
              lines << line
            end
            return(
              { 'title' => 'Syntax Check Failed', 'description' => lines.as_json().to_json(allow_nan: true) }
            )
          else
            return(
              {
                'title' => 'Syntax Check Successful',
                'description' => ["Syntax OK"].as_json().to_json(allow_nan: true),
              }
            )
          end
        ensure
          tf.unlink if tf
        end
      else
        raise "Unsupported script file type: #{extension}"
      end
    end
  end
end
