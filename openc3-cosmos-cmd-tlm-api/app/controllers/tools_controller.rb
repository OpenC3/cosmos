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

require 'openc3/models/tool_model'
require 'openc3/models/widget_model'
require 'openc3/models/panel_model'
require 'openc3/models/scope_model'
require 'openc3/utilities/frontend_runtime'

class ToolsController < ModelController
  def initialize
    @model_class = OpenC3::ToolModel
  end

  def show
    # No authorization required
    if params[:id].downcase == 'all'
      render json: @model_class.all(scope: params[:scope])
    else
      render json: @model_class.get(name: params[:id], scope: params[:scope])
    end
  end

  # Set the tools position in the list
  # Passed position is an integer index starting with 0 being first in the list
  def position
    return unless authorization('admin')
    @model_class.set_position(name: params[:id], position: params[:position], scope: params[:scope])
    head :ok
  end

  def importmap
    result = {}
    result["imports"] = {}

    tools = @model_class.all_scopes
    inline_tools = {}
    tools.each do |key, tool|
      if tool['import_map_items']
        tool['import_map_items'].each do |item_key, item|
          result["imports"][item_key] = item
        end
      end
      if tool['inline_url']
        result["imports"]["@openc3/tool-#{tool['folder_name']}"] = "/tools/#{tool['folder_name']}/#{tool['inline_url']}"
      end
    end
    # Tools, widgets and panels built against a frontend runtime other than
    # the default one resolve vue, vuetify, js-common, ... to that runtime
    panels = {}
    OpenC3::ScopeModel.names.each { |scope| panels.merge!(OpenC3::PanelModel.all(scope: scope)) }
    scopes = OpenC3::FrontendRuntime.scopes(tools: tools, widgets: OpenC3::WidgetModel.all_scopes, panels: panels)
    result["scopes"] = scopes unless scopes.empty?
    render json: result
  end

  def auth
    url = ENV.fetch('OPENC3_KEYCLOAK_EXTERNAL_URL', nil)
    unless url
      url = ENV.fetch('OPENC3_KEYCLOAK_URL', nil)
      if url == "http://openc3-keycloak:8080"
        # Externally should be just /auth
        url = "/auth"
      end
    end
    realm = ENV.fetch('OPENC3_KEYCLOAK_REALM', 'openc3')
    render js: "var openc3_keycloak_url = \"#{url}\"; var openc3_keycloak_realm = \"#{realm}\"; var openc3_keycloak_client_id = \"#{ENV.fetch('OPENC3_API_CLIENT', nil)}\""
  end
end
