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
require 'openc3/utilities/script'
require 'openc3/utilities/script_env'
require 'openc3/utilities/config_overlay'
require 'openc3/models/setting_model'
require 'openc3/models/target_model'

class ScriptsController < ApplicationController
  # This REGEX is also found in running_script.rb
  # Matches the following test cases:
  # class  MySuite  <  TestSuite
  #   class MySuite < OpenC3::Suite
  # class MySuite < Suite # comment
  # # class MySuite < Suite # <-- doesn't match commented out
  SUITE_REGEX = /^\s*class\s+\w+\s+<\s+(OpenC3::)?(Suite|TestSuite)/
  PYTHON_SUITE_REGEX = /^\s*class\s+\w+\s*\(\s*(Suite|TestSuite)\s*\)/
  MAX_LIFECYCLE_COMMENT_LENGTH = 1000
  # Script Runner identifies its tab's script locks with a UUID
  LOCK_ID_REGEX = /\A[A-Za-z0-9-]{1,64}\z/

  # These are also enforced in OpenC3::SuiteRunner.validate_identifiers.
  # Suite / Group are class names (Ruby '::' or Python '.' qualified),
  # script is a method name, method is one of the SuiteRunner entry points.
  SUITE_RUNNER_CLASS_REGEX = /\A[A-Za-z_][A-Za-z0-9_]*((::|\.)[A-Za-z_][A-Za-z0-9_]*)*\z/
  SUITE_RUNNER_SCRIPT_REGEX = /\A[A-Za-z_][A-Za-z0-9_]*[?!]?\z/
  SUITE_RUNNER_METHODS = ['start', 'setup', 'teardown'].freeze

  def ping
    render plain: 'OK'
  end

  def index
    return unless authorization('script_view')
    scope = sanitize_params([:scope])
    return unless scope
    scope = scope[0]
    target = params[:target]
    render json: Script.all(scope, target)
  end

  def plugin_python_venvs
    return unless authorization('script_view')
    scope = sanitize_params([:scope])
    return unless scope
    scope = scope[0]
    venvs_dir = OpenC3::PythonVenv::PLUGIN_VENVS_DIR
    result = []
    if File.directory?(venvs_dir)
      # Matching the scope prefix keeps each scope's venvs private to it. The
      # prefix is sanitized like a venv name, so it has no glob metacharacters.
      prefix = OpenC3::PythonVenv.scope_prefix(scope)
      Dir.glob("#{venvs_dir}/#{prefix}*/").each do |plugin_dir|
        name = File.basename(plugin_dir)
        # The glob also matches scope "<scope>_"'s venvs, so check the name too
        next unless OpenC3::PythonVenv.scope_venv_name?(name, scope)

        # Only venvs whose uvinstall finished, the same ones scripts can run in
        venv = OpenC3::PythonVenv.complete_venv(name)
        result << { name: name, venv: venv } if venv
      end
    end
    render json: result
  end

  def delete_temp
    return unless authorization('script_edit')
    scope = sanitize_params([:scope])
    return unless scope
    scope = scope[0]
    render json: Script.delete_temp(scope)
  end

  def body
    return unless authorization('script_view')
    scope, name = sanitize_params([:scope, :name], :allow_forward_slash => true)
    return unless scope

    file = Script.body(scope, name)
    if file
      # Enterprise-only: seed Version History with the deployed body so
      # plugin-installed scripts have a baseline commit before any user edit.
      # Constant only loaded by the openc3-enterprise gem. Skip __TEMP__
      # scratch scripts — they are throwaway and need no history.
      if defined?(::VersionStore) && !name.start_with?("#{OpenC3::TargetFile::TEMP_FOLDER}/")
        plugin = OpenC3::TargetModel.plugin_version_label(name.split('/')[0], scope: scope)
        ::VersionStore.seed_initial_if_empty(scope: scope, name: name, body: file, plugin: plugin)
      end
      # Opening a script doesn't lock it. Script Runner takes the lock when the
      # user edits or runs the script (see #lock), so anyone can read a script
      # without locking out the people who edit it. Report who holds the lock so
      # the editor opens read-only for everyone else.
      locked = Script.locked?(scope, name)
      breakpoints = Script.get_breakpoints(scope, name)
      results = {
        contents: file,
        breakpoints: breakpoints,
        locked: locked
      }
      # Viewers without script_run still get the file contents, just no suite chrome.
      if suite_with_run_permission?(name, file)
        results_suites, results_error, success = Script.process_suite(name, file, username: username(), scope: scope, python_venv: params[:pythonVenv])
        results['suites'] = results_suites
        results['error'] = results_error
        results['success'] = success
      end
      # Using 'render json: results' results in a raw json string like:
      # {"contents":"{\"json_class\":\"String\",\"raw\":[35,226,128...]}","breakpoints":[],"locked":false}
      render plain: JSON.generate(results, allow_nan: true)
    else
      head :not_found
    end
  end

  def lifecycle
    return unless authorization('script_view')
    scope, name = sanitize_params([:scope, :name], :allow_forward_slash => true)
    return unless scope
    unless Script.lifecycle_enabled?
      render json: { status: 'error', message: 'Script lifecycle is not enabled' }, status: :bad_request
      return
    end
    render json: Script.lifecycle(scope, name)
  end

  def set_lifecycle
    # All transitions require at least script_edit; transitions involving
    # 'approved' additionally require the script_approver permission (checked
    # below once the current state is known).
    return unless authorization('script_edit')
    scope, name = sanitize_params([:scope, :name], :allow_forward_slash => true)
    return unless scope
    unless Script.lifecycle_enabled?
      render json: { status: 'error', message: 'Script lifecycle is not enabled' }, status: :bad_request
      return
    end
    if Script.temp_file?(name)
      render json: { status: 'error', message: 'Cannot set lifecycle on temporary files' }, status: :bad_request
      return
    end
    state = params[:state]
    comment = params[:comment].to_s.strip
    unless Script::LIFECYCLE_STATES.include?(state)
      render json: { status: 'error', message: "Invalid lifecycle state: #{state}" }, status: :bad_request
      return
    end
    if comment.length > MAX_LIFECYCLE_COMMENT_LENGTH
      render json: { status: 'error', message: "Comment must be #{MAX_LIFECYCLE_COMMENT_LENGTH} characters or less" }, status: :bad_request
      return
    end
    current = Script.lifecycle(scope, name)['state']
    unless Script::LIFECYCLE_TRANSITIONS[current].include?(state)
      render json: { status: 'error', message: "Cannot move script from #{current} to #{state}" }, status: :bad_request
      return
    end
    if (state == 'approved' or current == 'approved') and !authorization('script_approver')
      return
    end
    result = Script.set_lifecycle(scope, name, state, username(), comment, current: current)
    # The Enterprise store logs-and-swallows backend failures, returning nil.
    # Render an error instead of `json: nil`, which the ScriptLifecycleDialog
    # would try to read as `response.data.state` and crash on.
    if result.nil?
      render json: { status: 'error', message: 'Failed to change lifecycle' }, status: :internal_server_error
      return
    end
    OpenC3::Logger.info("Script lifecycle changed from #{current} to #{state}: #{name} (#{comment})", scope: scope, user: username())
    render json: result
  rescue => e
    log_error(e)
    render json: { status: 'error', message: e.message }, status: :internal_server_error
  end

  def create
    return unless authorization('script_edit')
    scope, name = sanitize_params([:scope, :name], :allow_forward_slash => true)
    return unless scope
    return unless authorize_overlay_write(name)
    if Script.lifecycle_enabled? and lifecycle_state(scope, name) == 'approved'
      render json: { status: 'error', message: 'Script is approved and cannot be modified. Move it back to review to edit.' }, status: :forbidden
      return
    end
    args = params.permit(:text, breakpoints: [])
    args[:scope] = scope
    args[:name] = name
    Script.create(args)
    results = {}
    # Enterprise-only: capture a git commit alongside the bucket write so
    # the new version_id can travel back to the editor. Skip __TEMP__ scratch
    # scripts — they are throwaway and would only add history noise.
    if defined?(::VersionStore) && !name.start_with?("#{OpenC3::TargetFile::TEMP_FOLDER}/")
      sha = ::VersionStore.commit(scope: scope, name: name, text: params[:text], username: username())
      results['version_id'] = sha if sha
    end
    # The file is still saved above; only the suite chrome is omitted when the editor lacks script_run.
    if suite_with_run_permission?(name, params[:text])
      results_suites, results_error, success = Script.process_suite(name, params[:text], username: username(), scope: scope, python_venv: params[:pythonVenv])
      results['suites'] = results_suites
      results['error'] = results_error
      results['success'] = success
    end
    OpenC3::Logger.info("Script created: #{name}", scope: scope, user: username()) if success
    render json: results
  rescue => e
    log_error(e)
    render json: { status: 'error', message: e.message }, status: :internal_server_error
  end

  def run
    scope, name = sanitize_params([:scope, :name], :allow_forward_slash => true)
    line_no = params[:line_no] ? params[:line_no].to_i : 1
    end_line_no = params[:end_line_no] ? params[:end_line_no].to_i : nil

    return unless scope
    # Extract the target that this script lives under
    target_name = name.split('/')[0]
    return unless authorization('script_run', target_name: target_name)
    # Users with only the script_run (runner) permission may only run
    # approved scripts. Users who can edit may run any lifecycle state.
    if Script.lifecycle_enabled? and (state = lifecycle_state(scope, name)) and state != 'approved' and !authorization('script_edit')
      return
    end
    # TODO 7.0: Should suiteRunner be snake case?
    suite_runner = params[:suiteRunner] ? params[:suiteRunner].as_json() : nil
    # The suite / group / script / method values are interpolated into the code
    # snippet the running script evaluates, so reject anything that isn't a
    # bare identifier here (defense in depth, also validated in SuiteRunner).
    if suite_runner
      error = validate_suite_runner(suite_runner)
      if error
        render json: { status: 'error', message: error }, status: :bad_request
        return
      end
    end
    disconnect = params[:disconnect] == 'disconnect'
    environment = params[:environment]
    # Check the type before presence, which turns false and " " into nil
    unless environment.nil? or environment.is_a?(Array)
      render json: { status: 'error', message: 'environment must be an array of key / value pairs' }, status: :bad_request
      return
    end
    environment = environment.presence
    # Reserved names (OPENC3_*, LD_*, proxies, etc.) are also skipped when the
    # script spawns, but reject them here so the caller sees why
    if environment
      key_error = environment.lazy.filter_map { |env| OpenC3::ScriptEnv.key_error(env.respond_to?(:key?) ? env['key'] : nil) }.first
      if key_error
        render json: { status: 'error', message: key_error }, status: :bad_request
        return
      end
    end
    python_venv = params[:pythonVenv]
    # COSMOS Enterprise timelines and reactions say which of them runs the script
    interactive = (params[:timeline].blank? and params[:reaction].blank?)
    running_script_id = Script.run(scope, name, suite_runner, disconnect, environment, user_full_name(), username(), line_no, end_line_no, python_venv, interactive: interactive)
    if running_script_id
      OpenC3::Logger.info("Script started: #{name}", scope: scope, user: username())
      render plain: running_script_id.to_s
    else
      render plain: "Script not found: #{name}", status: :not_found
    end
  rescue => e
    log_error(e)
    render json: { status: 'error', message: e.message }, status: :internal_server_error
  end

  # Script Runner passes the lock_id of its tab when the user edits or runs a
  # script. The lock is then only taken if no one else holds it, and a 409
  # names the holder, unless force is set (Force Unlock). Without a lock_id
  # (script_lock and other API clients) the lock is taken from whoever holds it.
  def lock
    return unless authorization('script_edit')
    scope, name = sanitize_params([:scope, :name], :allow_forward_slash => true)
    return unless scope
    lock_id = lock_id_param
    return if lock_id == false

    if lock_id.nil? or params[:force].to_s == 'true'
      Script.lock(scope, name, username(), lock_id: lock_id)
    else
      holder = Script.try_lock(scope, name, username(), lock_id: lock_id)
      if holder != true
        render json: { status: 'error', message: "#{holder} is editing #{name}", locked_by: holder }, status: :conflict
        return
      end
    end
    broadcast_lock(scope, name, 'lock', locked_by: username(), lock_id: lock_id)
    # Script Runner opens a script without locking it, so someone else may have
    # saved it since. It sends the contents it has open when it takes the lock,
    # and gets back the saved contents and their breakpoints if they differ,
    # so it doesn't save or run its old copy over them.
    contents = params[:contents]
    if contents.is_a?(String)
      saved = Script.body(scope, name)
      if saved and saved.b != contents.b
        breakpoints = Script.get_breakpoints(scope, name)
        # See #body for why this isn't render json:
        render plain: JSON.generate({ contents: saved, breakpoints: breakpoints }, allow_nan: true)
        return
      end
    end
    render status: :ok
  end

  # Releases the lock only if this user holds it, and with a lock_id only if
  # that Script Runner tab holds it, so closing one tab can't release the lock
  # another tab (or another browser sharing the Core user) is editing under.
  def unlock
    return unless authorization('script_edit')
    scope, name = sanitize_params([:scope, :name], :allow_forward_slash => true)
    return unless scope
    lock_id = lock_id_param
    return if lock_id == false

    if Script.unlock(scope, name, username: username(), lock_id: lock_id)
      broadcast_lock(scope, name, 'unlock')
    end
    render status: :ok
  end

  def destroy
    return unless authorization('script_edit')
    scope, name = sanitize_params([:scope, :name], :allow_forward_slash => true)
    return unless scope
    return unless authorize_overlay_write(name)
    if Script.lifecycle_enabled? and lifecycle_state(scope, name) == 'approved'
      render json: { status: 'error', message: 'Script is approved and cannot be deleted. Move it back to review to delete.' }, status: :forbidden
      return
    end
    Script.destroy(scope, name)
    # Deleting a script releases its lock
    broadcast_lock(scope, name, 'unlock')
    # Enterprise-only: record the deletion in git history.
    if defined?(::VersionStore)
      ::VersionStore.delete(scope: scope, name: name, username: username())
    end
    OpenC3::Logger.info("Script destroyed: #{name}", scope: scope, user: username())
    head :ok
  rescue => e
    log_error(e)
    render json: { status: 'error', message: e.message }, status: :internal_server_error
  end

  def mnemonics
    name = sanitize_params([:name], :allow_forward_slash => true)
    return unless name
    name = name[0]
    # Extract the target that this script lives under
    target_name = name.split('/')[0]
    return unless authorization('script_run', target_name: target_name)
    script = Script.mnemonics(name, request.body.read)
    if script
      render json: script
    else
      head :error
    end
  end

  def syntax
    name = sanitize_params([:name], :allow_forward_slash => true)
    return unless name
    name = name[0]
    # Extract the target that this script lives under
    target_name = name.split('/')[0]
    return unless authorization('script_run', target_name: target_name)
    script = Script.syntax(name, request.body.read)
    if script
      render json: script
    else
      head :error
    end
  end

  def instrumented
    return unless authorization('script_view')
    name = sanitize_params([:name], :allow_forward_slash => true)
    return unless name
    name = name[0]
    script = Script.instrumented(name, request.body.read)
    if script
      render json: script
    else
      head :error
    end
  end

  def delete_all_breakpoints
    return unless authorization('script_edit')
    scope = sanitize_params([:scope])
    return unless scope
    scope = scope[0]
    OpenC3::Store.del("#{scope}__script-breakpoints")
    head :ok
  end

  private

  # Tells Script Runners a script's lock was taken ('lock') or released
  # ('unlock'), so one with the script open shows who holds it now: a tab
  # that lost its lock to a Force Unlock stops showing it as its own. Sent on
  # all-scripts-channel, which every scope shares, so it carries the scope.
  # lock_id is the Script Runner tab that took the lock, if any, so a tab can
  # tell its own lock from another tab of the same user. Lock ids grant
  # nothing: releasing a lock also needs its user, and anyone who can edit can
  # force a lock.
  def broadcast_lock(scope, name, type, locked_by: nil, lock_id: nil)
    message = { type: type, filename: Script.strip_modified(name), scope: scope, locked_by: locked_by, lock_id: lock_id }
    ActionCable.server.broadcast(AllScriptsChannel::STREAM, message)
  rescue StandardError => e
    # Script Runner also checks the lock when it next edits, saves or reloads,
    # so a lost notice isn't worth failing the request
    OpenC3::Logger.error("Script lock broadcast failed: #{e.message}", scope: scope)
  end

  # Returns the lock_id param, nil if none was given, or false after rendering
  # a 400 if it isn't a short id (Script Runner sends a UUID)
  def lock_id_param
    lock_id = params[:lock_id]
    return nil if lock_id.blank?
    return lock_id if lock_id.is_a?(String) and lock_id.match?(LOCK_ID_REGEX)

    render json: { status: 'error', message: 'Invalid lock_id' }, status: :bad_request
    false
  end

  # Gates the Script writers (create, destroy) that funnel through
  # TargetFile.create/destroy into the targets_modified overlay. Script.all lists
  # every target file with no path matchers, so the Script Runner editor can reach
  # targets_modified/<TARGET>/cmd_tlm/... and <TARGET>/tables/config/..., whose
  # GENERIC_*_CONVERSION blocks are evaluated as code (see
  # OpenC3::ConfigOverlay). Writing those areas therefore requires admin even though script editing only requires
  # 'script_edit'. Mirrors tables_controller#authorize_overlay_write and
  # storage_controller#non_admin_config_overlay_write?, the other two writers.
  # `name` is the overlay-relative path (e.g. "<TARGET>/procedures/x.rb").
  # Returns true if allowed; otherwise renders the 401/403 and returns false.
  def authorize_overlay_write(name)
    return true unless OpenC3::ConfigOverlay.code_overlay?(name)
    return false unless authorization('admin')
    true
  end

  # Suite analysis executes the file, so it is gated at the script_run tier rather
  # than the read-only script_view / script_edit endpoints that call this. Returns
  # true only when the text defines a suite AND the user has script_run permission.
  #
  # Only .rb and .py files are ever analyzed: suite analysis requires the file in a
  # child process, and RunningScript.spawn only runs those two extensions, so a
  # suite in any other file could never be run anyway. Refusing every other
  # extension here is defense in depth: an overlay file that is not a loadable
  # script (a screen or dashboard .txt, say) must never reach suite analysis and
  # become code execution, even if a writer gate is missed (GHSA-h8vr-r8jw-w3f3).
  def suite_with_run_permission?(name, text)
    is_suite = case File.extname(name).to_s.downcase
    when '.py'
      text =~ PYTHON_SUITE_REGEX
    when '.rb'
      text =~ SUITE_REGEX
    else
      false
    end
    is_suite && authorized?('script_run', target_name: name.split('/')[0])
  end
  
  # Returns an error message if any suiteRunner value isn't a bare identifier,
  # else nil. suite is required; group / script / method are optional.
  def validate_suite_runner(suite_runner)
    return "suiteRunner must be a Hash" unless suite_runner.is_a?(Hash)
    suite = suite_runner['suite']
    return "Invalid Suite name: #{suite.inspect}" unless suite.is_a?(String) and SUITE_RUNNER_CLASS_REGEX.match?(suite)
    group = suite_runner['group']
    if group and !(group.is_a?(String) and SUITE_RUNNER_CLASS_REGEX.match?(group))
      return "Invalid Group name: #{group.inspect}"
    end
    script = suite_runner['script']
    if script and !(script.is_a?(String) and SUITE_RUNNER_SCRIPT_REGEX.match?(script))
      return "Invalid Script name: #{script.inspect}"
    end
    method = suite_runner['method']
    if method and !SUITE_RUNNER_METHODS.include?(method.to_s)
      return "Invalid method: #{method.inspect}"
    end
    nil
  end

  # Current lifecycle state for the create/run/destroy gates. The lookup hits
  # git (VersionStore); a transient backend error must not 500 the hottest
  # paths (especially run), so we log and fail OPEN by returning nil. Every
  # gate treats nil as "no restriction" (nil != 'approved', nil is falsey), so
  # an outage never blocks work — approval enforcement resumes once git heals.
  def lifecycle_state(scope, name)
    Script.lifecycle(scope, name)['state']
  rescue => e
    log_error(e)
    nil
  end

end
