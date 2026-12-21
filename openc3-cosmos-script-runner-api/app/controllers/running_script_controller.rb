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

require 'openc3/utilities/script'
require 'openc3/utilities/script_message_signing'

class RunningScriptController < ApplicationController
  # Methods #prompt may send: replies to the script's user input prompts
  PROMPT_METHODS = OpenC3::Script::SCRIPT_METHODS.map(&:to_s).freeze
  # Methods #method sends for any user with script_run
  CONTROL_METHODS = %w[backtrace].freeze
  # Methods #method sends only for the user who started the script, who also
  # needs script_edit
  STARTER_ONLY_METHODS = %w[debug executewhilepaused].freeze

  def index
    return unless authorization('script_view')
    limit = params[:limit] || 10
    offset = params[:offset] || 0
    search = params[:search]
    items, total = OpenC3::ScriptStatusModel.page(scope: params[:scope], offset: offset, limit: limit, type: 'running', search: search)
    render json: { items: items, total: total }
  end

  def show
    return unless authorization('script_view')
    running_script = OpenC3::ScriptStatusModel.get(name: params[:id], scope: params[:scope])
    if running_script
      # If this is a suite being run, pull the file and process the suites for the
      # frontend. Suite analysis executes the file, so it is gated at the script_run
      # tier rather than this read-only script_view endpoint.
      if running_script['suite_runner']
        name = running_script['filename']
        if authorized?('script_run', target_name: name.split('/')[0])
          file = Script.body(params[:scope], name)
          # Since this is a running script the suite should process successfully
          results_suites, _results_error, _success = Script.process_suite(name, file, username: username(), scope: params[:scope])
          running_script['suites'] = results_suites
        end
      end
      render json: running_script
    else
      head :not_found
    end
  end

  def stop
    running_script = OpenC3::ScriptStatusModel.get(name: params[:id], scope: params[:scope])
    if running_script
      target_name = running_script['filename'].split('/')[0]
      return unless authorization('script_run', target_name: target_name)
      publish_signed_command(params[:id], params[:scope], "stop")
      OpenC3::Logger.info("Script stopped: #{running_script['filename']}", scope: params[:scope], user: username())
      head :ok
    else
      head :not_found
    end
  end

  def delete
    running_script = OpenC3::ScriptStatusModel.get_model(name: params[:id], scope: params[:scope])
    if running_script
      target_name = running_script.filename.split('/')[0]
      pid = running_script.pid&.to_i
      return unless authorization('script_run', target_name: target_name)
      publish_signed_command(params[:id], params[:scope], "stop")

      stopped = false
      if pid and pid > 0
        # Give the process 1 second to stop from stop message
        start_time = Time.now
        while Time.now - start_time < 1.0
          begin
            Process.getpgid(pid)
            sleep 0.1
          rescue Errno::ESRCH
            stopped = true
            break
          end
        end

        # If the process is still running
        # Send a SIGINT and give it one more second
        if not stopped
          begin
            Process.kill("SIGINT", pid)
          rescue Errno::ESRCH
            stopped = true
          end
          start_time = Time.now
          while Time.now - start_time < 1.0
            begin
              Process.getpgid(pid)
              sleep 0.1
            rescue Errno::ESRCH
              stopped = true
              break
            end
          end
        end

        # If the process is still running send a hard kill signal
        if not stopped
          begin
            Process.kill("SIGKILL", pid)
          rescue Errno::ESRCH
            stopped = true
          end
        end
      end

      # Re-fetch because the process may have updated the model while stopping.
      # If the process was killed by a signal (or never died) it never moved
      # itself from running to completed so do that here. Setting state is a
      # no-op if the process already reached a complete state.
      running_script = OpenC3::ScriptStatusModel.get_model(name: params[:id], scope: params[:scope]) || running_script
      if not running_script.is_complete?
        running_script.end_time ||= Time.now.utc.iso8601
        running_script.state = "killed"
        running_script.update
      end

      # Free the per-script signing key now that the run is gone
      OpenC3::Store.hdel(OpenC3::ScriptMessageSigning.keys_hash(params[:scope]), params[:id].to_s)

      OpenC3::Logger.info("Script deleted: #{running_script.filename}", scope: params[:scope], user: username())
      head :ok
    else
      head :not_found
    end
  end

  def pause
    running_script = OpenC3::ScriptStatusModel.get(name: params[:id], scope: params[:scope])
    if running_script
      target_name = running_script['filename'].split('/')[0]
      return unless authorization('script_run', target_name: target_name)
      publish_signed_command(params[:id], params[:scope], "pause")
      OpenC3::Logger.info("Script paused: #{running_script['filename']}", scope: params[:scope], user: username())
      head :ok
    else
      head :not_found
    end
  end

  def retry
    running_script = OpenC3::ScriptStatusModel.get(name: params[:id], scope: params[:scope])
    if running_script
      target_name = running_script['filename'].split('/')[0]
      return unless authorization('script_run', target_name: target_name)
      publish_signed_command(params[:id], params[:scope], "retry")
      OpenC3::Logger.info("Script retried: #{running_script['filename']}", scope: params[:scope], user: username())
      head :ok
    else
      head :not_found
    end
  end

  def go
    running_script = OpenC3::ScriptStatusModel.get(name: params[:id], scope: params[:scope])
    if running_script
      target_name = running_script['filename'].split('/')[0]
      return unless authorization('script_run', target_name: target_name)
      publish_signed_command(params[:id], params[:scope], "go")
      OpenC3::Logger.info("Script resumed: #{running_script['filename']}", scope: params[:scope], user: username())
      head :ok
    else
      head :not_found
    end
  end

  def step
    running_script = OpenC3::ScriptStatusModel.get(name: params[:id], scope: params[:scope])
    if running_script
      target_name = running_script['filename'].split('/')[0]
      return unless authorization('script_run', target_name: target_name)
      publish_signed_command(params[:id], params[:scope], "step")
      OpenC3::Logger.info("Script stepped: #{running_script['filename']}", scope: params[:scope], user: username())
      head :ok
    else
      head :not_found
    end
  end

  def prompt
    running_script = OpenC3::ScriptStatusModel.get(name: params[:id], scope: params[:scope])
    if running_script
      target_name = running_script['filename'].split('/')[0]
      return unless authorization('script_run', target_name: target_name)
      unless PROMPT_METHODS.include?(params[:method].to_s)
        render json: { status: 'error', message: "Invalid prompt method: #{params[:method]}" }, status: :bad_request
        return
      end
      if params[:password]
        # TODO: ActionCable is logging this ... probably shouldn't
        publish_signed_command(params[:id], params[:scope], { method: params[:method], password: params[:password], prompt_id: params[:prompt_id] })
      elsif params[:multiple]
        publish_signed_command(params[:id], params[:scope], { method: params[:method], multiple: JSON.generate(params[:answer], allow_nan: true), prompt_id: params[:prompt_id] })
      else
        # Convert ActionController::Parameters to a plain hash for nested objects (e.g. open_bucket_dialog)
        answer = params[:answer].respond_to?(:to_unsafe_h) ? params[:answer].to_unsafe_h : params[:answer]
        # The message signer rejects Floats (their text form differs across languages).
        # A numeric ask reply like 1.5 would otherwise raise; send it as a string, which
        # the runners convert back to a value like every other ask reply.
        answer = answer.to_s if answer.is_a?(Float)
        publish_signed_command(params[:id], params[:scope], { method: params[:method], answer: answer, prompt_id: params[:prompt_id] })
      end
      OpenC3::Logger.info("Script prompt action #{params[:method]}: #{running_script['filename']}", scope: params[:scope], user: username())
      head :ok
    else
      head :not_found
    end
  end

  def method
    running_script = OpenC3::ScriptStatusModel.get(name: params[:id], scope: params[:scope])
    if running_script
      target_name = running_script['filename'].split('/')[0]
      return unless authorization('script_run', target_name: target_name)
      method_name = params[:method].to_s
      if STARTER_ONLY_METHODS.include?(method_name)
        if running_script['username'] != username()
          render json: { status: 'error', message: "Only the user who started the script can use #{method_name}" }, status: :forbidden
          return
        end
        return unless authorization('script_edit', target_name: target_name)
      elsif !CONTROL_METHODS.include?(method_name)
        render json: { status: 'error', message: "Invalid script method: #{method_name}" }, status: :bad_request
        return
      end
      publish_signed_command(params[:id], params[:scope], { method: params[:method], args: params[:args], prompt_id: params[:prompt_id] })
      OpenC3::Logger.info("Script method action #{params[:method]}: #{running_script['filename']}", scope: params[:scope], user: username())
      head :ok
    else
      head :not_found
    end
  end

  private

  # Signs and publishes a control message to the running script. The caller has
  # already authorized the user and resolved the script. Signing keys don't
  # expire; one is only removed once its script is no longer running, so a
  # missing key means there is nothing to publish to.
  def publish_signed_command(id, scope, payload)
    key = OpenC3::Store.hget(OpenC3::ScriptMessageSigning.keys_hash(scope), id.to_s)
    return if key.nil?

    envelope = OpenC3::ScriptMessageSigning.sign(key, payload)
    OpenC3::Store.publish("script-api:cmd-running-script-channel:#{id}", JSON.generate(envelope, allow_nan: true))
  end
end
