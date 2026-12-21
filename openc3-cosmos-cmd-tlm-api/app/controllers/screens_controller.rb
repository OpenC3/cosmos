# encoding: ascii-8bit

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

class ScreensController < ApplicationController
  def index
    return unless authorization('system')
    scope = sanitize_params([:scope])
    return unless scope
    scope = scope[0]
    render json: Screen.all(scope)
  end

  def show
    return unless authorization('system')
    result = screen_params()
    return unless result
    screen = Screen.find(*result)
    if screen
      render json: screen
    else
      head :not_found
    end
  rescue ArgumentError => e
    render json: { status: 'error', message: e.message }, status: :bad_request
  end

  def create
    return unless authorization('script_edit')
    result = screen_params()
    return unless result
    text = params.require([:text])[0]
    result << text
    screen = Screen.create(*result)
    OpenC3::Logger.info("Screen saved: #{params[:target]} #{params[:screen]}", scope: params[:scope], user: username())
    render json: screen
  rescue ArgumentError => e
    render json: { status: 'error', message: e.message }, status: :bad_request
  rescue => e
    log_error(e)
    render json: { status: 'error', message: e.message }, status: :internal_server_error
  end

  def destroy
    return unless authorization('script_edit')
    result = screen_params()
    return unless result
    screen = Screen.destroy(*result)
    OpenC3::Logger.info("Screen deleted: #{params[:target]} #{params[:screen]}", scope: params[:scope], user: username())
    head :ok
  rescue ArgumentError => e
    render json: { status: 'error', message: e.message }, status: :bad_request
  rescue => e
    log_error(e)
    render json: { status: 'error', message: e.message }, status: :internal_server_error
  end

  private

  # Screen names can include subdirectories of TARGET/screens/ (SUB/FOO) so
  # allow '/' in the screen but not in the scope or target. Parent directory
  # references are still rejected by sanitize_params and Screen.screen_path.
  def screen_params
    result = sanitize_params([:scope, :target])
    return false unless result

    screen = sanitize_params([:screen], allow_forward_slash: true)
    return false unless screen

    result + screen
  end
end
