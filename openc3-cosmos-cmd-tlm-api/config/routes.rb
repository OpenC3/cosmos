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

# For details on the DSL available within this file, see https://guides.rubyonrails.org/routing.html

Rails.application.routes.draw do
  # This is a route only utilized by COSMOS Enterprise when OPENC3_TOOLS_BUCKET_PRIVATE is enabled
  # Served at the root (not under /openc3-api) so traefik can pass /tools/* through verbatim
  # format: false preserves file extensions (e.g. .js, .css, .woff2) in the path.
  get '/tools/*path', to: 'tools_bucket#show', format: false

  scope "openc3-api" do
    resources :routers, only: [:index, :create]
    get '/routers/:id', to: 'routers#show', id: /[^\/]+/
    match '/routers/:id', to: 'routers#update', id: /[^\/]+/, via: [:patch, :put]
    delete '/routers/:id', to: 'routers#destroy', id: /[^\/]+/

    resources :interfaces, only: [:index, :create]
    get '/interfaces/:id', to: 'interfaces#show', id: /[^\/]+/
    match '/interfaces/:id', to: 'interfaces#update', id: /[^\/]+/, via: [:patch, :put]
    delete '/interfaces/:id', to: 'interfaces#destroy', id: /[^\/]+/

    resources :targets, only: [:index, :create]
    get '/targets/:id', to: 'targets#show', id: /[^\/]+/
    get '/targets/:id/modified_files', to: 'targets#modified_files', id: /[^\/]+/
    get '/targets_modified', to: 'targets#all_modified'
    match '/targets/:id', to: 'targets#update', id: /[^\/]+/, via: [:patch, :put]
    delete '/targets/:id', to: 'targets#destroy', id: /[^\/]+/
    post '/targets/:id/download', to: 'targets#download', id: /[^\/]+/
    post '/targets/:id/delete_modified', to: 'targets#delete_modified', id: /[^\/]+/

    get '/packages/trees', to: 'packages#trees' # Per-plugin Python dependency lists for Admin UI
    get '/packages/system', to: 'packages#system_packages' # System venv packages for Admin UI
    resources :packages, only: [:index, :create]
    delete '/packages/:id', to: 'packages#destroy', id: /[^\/]+/
    post '/packages/:id/download', to: 'packages#download', id: /[^\/]+/

    resources :microservices, only: [:index, :create]
    get '/microservices/:id', to: 'microservices#show', id: /[^\/]+/
    match '/microservices/:id', to: 'microservices#update', id: /[^\/]+/, via: [:patch, :put]
    delete '/microservices/:id', to: 'microservices#destroy', id: /[^\/]+/
    post '/microservices/:id/start', to: 'microservices#start', id: /[^\/]+/
    post '/microservices/:id/stop', to: 'microservices#stop', id: /[^\/]+/

    resources :bridges, only: [:index, :create]
    get '/bridges/:id', to: 'bridges#show', id: /[^\/]+/
    post '/bridges/:id/token', to: 'bridges#token', id: /[^\/]+/
    delete '/bridges/:id', to: 'bridges#destroy', id: /[^\/]+/
    post '/discovery', to: 'discovery#create'
    post '/discovery/scan', to: 'discovery#scan'

    resources :process_status, only: [:index]
    get '/process_status/:id', to: 'process_status#show', id: /[^\/]+/

    get '/microservice_status/:id', to: 'microservice_status#show', id: /[^\/]+/

    post '/tools/position/:id', to: 'tools#position', id: /[^\/]+/
    resources :tools, only: [:index, :create]
    get '/tools/:id', to: 'tools#show', id: /[^\/]+/
    match '/tools/:id', to: 'tools#update', id: /[^\/]+/, via: [:patch, :put]
    delete '/tools/:id', to: 'tools#destroy', id: /[^\/]+/

    resources :scopes, only: [:index, :create]
    get '/scopes/:id', to: 'scopes#show', id: /[^\/]+/
    match '/scopes/:id', to: 'scopes#update', id: /[^\/]+/, via: [:patch, :put]
    delete '/scopes/:id', to: 'scopes#destroy', id: /[^\/]+/

    resources :widgets, only: [:index, :create]
    get '/widgets/:id', to: 'widgets#show', id: /[^\/]+/
    match '/widgets/:id', to: 'widgets#update', id: /[^\/]+/, via: [:patch, :put]
    delete '/widgets/:id', to: 'widgets#destroy', id: /[^\/]+/

    # resources :queues, only: [:index, :create]
    get '/queues', to: 'queues#index'
    post '/queues/:name', to: 'queues#create', name: /[^\/]+/
    get '/queues/:name', to: 'queues#show', name: /[^\/]+/
    get '/queues/:name/list', to: 'queues#list', name: /[^\/]+/
    delete '/queues/:name', to: 'queues#destroy', name: /[^\/]+/
    post '/queues/:name/hold', to: 'queues#hold', name: /[^\/]+/
    post '/queues/:name/release', to: 'queues#release', name: /[^\/]+/
    post '/queues/:name/disable', to: 'queues#disable', name: /[^\/]+/
    post '/queues/:name/insert_command', to: 'queues#insert_command', name: /[^\/]+/
    post '/queues/:name/remove_command', to: 'queues#remove_command', name: /[^\/]+/
    post '/queues/:name/update_command', to: 'queues#update_command', name: /[^\/]+/
    post '/queues/:name/exec_command', to: 'queues#exec_command', name: /[^\/]+/

    resources :permissions, only: [:index]

    post '/plugins/install/:id', to: 'plugins#install', id: /[^\/]+/
    post '/plugins/modified_diff', to: 'plugins#modified_diff'
    post '/plugins/preview', to: 'plugins#preview'
    post '/plugins/validate', to: 'plugins#validate'
    post '/plugins/files', to: 'plugins#upload_file'
    post '/plugins/:id/migrate_to_uv', to: 'plugins#migrate_to_uv', id: /[^\/]+/ # Migrate legacy plugin to per-plugin UV venv
    resources :plugins, only: [:index, :create]
    get '/plugins/:id', to: 'plugins#show', id: /[^\/]+/
    match '/plugins/:id', to: 'plugins#update', id: /[^\/]+/, via: [:patch, :put]
    delete '/plugins/:id', to: 'plugins#destroy', id: /[^\/]+/

    resources :environment, only: [:index, :create]
    delete '/environment/:name', to: 'environment#destroy', name: /[^\/]+/

    resources :timeline, only: [:index, :create]
    get '/timeline/:name', to: 'timeline#show', name: /[^\/]+/
    post '/timeline/:name/color', to: 'timeline#color', name: /[^\/]+/
    post '/timeline/:name/execute', to: 'timeline#execute', name: /[^\/]+/
    delete '/timeline/:name', to: 'timeline#destroy', name: /[^\/]+/

    get '/timeline/:name/count', to: 'activity#count', name: /[^\/]+/
    get '/timeline/:name/activities', to: 'activity#index', name: /[^\/]+/
    post '/timeline/:name/activities', to: 'activity#create', name: /[^\/]+/
    get '/timeline/:name/activity/:id(/:uuid)', to: 'activity#show', name: /[^\/]+/, id: /[^\/]+/, uuid: /[^\/]+/
    post '/timeline/:name/activity/:id(/:uuid)', to: 'activity#event', name: /[^\/]+/, id: /[^\/]+/, uuid: /[^\/]+/
    match '/timeline/:name/activity/:id(/:uuid)', to: 'activity#update', name: /[^\/]+/, id: /[^\/]+/, uuid: /[^\/]+/, via: [:patch, :put]
    # NOTE: uuid is new as of 5.19.0
    delete '/timeline/:name/activity/:id(/:uuid)', to: 'activity#destroy', name: /[^\/]+/, id: /[^\/]+/, uuid: /[^\/]+/

    get '/autonomic/group', to: 'trigger_group#index'
    post '/autonomic/group', to: 'trigger_group#create'
    get '/autonomic/group/:name', to: 'trigger_group#show', name: /[^\/]+/
    delete '/autonomic/group/:name', to: 'trigger_group#destroy', name: /[^\/]+/

    get '/autonomic/:group/trigger', to: 'trigger#index', group: /[^\/]+/
    post '/autonomic/:group/trigger', to: 'trigger#create', group: /[^\/]+/
    get '/autonomic/:group/trigger/:name', to: 'trigger#show', group: /[^\/]+/, name: /[^\/]+/
    post '/autonomic/:group/trigger/:name/enable', to: 'trigger#enable', group: /[^\/]+/, name: /[^\/]+/
    post '/autonomic/:group/trigger/:name/disable', to: 'trigger#disable', group: /[^\/]+/, name: /[^\/]+/
    match '/autonomic/:group/trigger/:name', to: 'trigger#update', group: /[^\/]+/, name: /[^\/]+/, via: [:patch, :put]
    delete '/autonomic/:group/trigger/:name', to: 'trigger#destroy', group: /[^\/]+/, name: /[^\/]+/

    get '/autonomic/reaction', to: 'reaction#index'
    post '/autonomic/reaction', to: 'reaction#create'
    get '/autonomic/reaction/:name', to: 'reaction#show', name: /[^\/]+/
    post '/autonomic/reaction/:name/enable', to: 'reaction#enable', name: /[^\/]+/
    post '/autonomic/reaction/:name/disable', to: 'reaction#disable', name: /[^\/]+/
    post '/autonomic/reaction/:name/execute', to: 'reaction#execute', name: /[^\/]+/
    match '/autonomic/reaction/:name', to: 'reaction#update', name: /[^\/]+/, via: [:patch, :put]
    delete '/autonomic/reaction/:name', to: 'reaction#destroy', name: /[^\/]+/

    get '/notes', to: 'notes#index'
    post '/notes', to: 'notes#create'
    # get '/note/_search', to: 'note#search'
    get '/notes/:id', to: 'notes#show', id: /[^\/]+/
    match '/notes/:id', to: 'notes#update', id: /[^\/]+/, via: [:patch, :put]
    delete '/notes/:id', to: 'notes#destroy', id: /[^\/]+/

    get '/metadata', to: 'metadata#index'
    post '/metadata', to: 'metadata#create'
    get '/metadata/latest', to: 'metadata#latest', name: /[^\/]+/
    # get '/metadata/_search', to: 'metadata#search'
    get '/metadata/:id', to: 'metadata#show', id: /[^\/]+/
    match '/metadata/:id', to: 'metadata#update', id: /[^\/]+/, via: [:patch, :put]
    delete '/metadata/:id', to: 'metadata#destroy', id: /[^\/]+/

    get '/autocomplete/reserved-item-names', to: 'script_autocomplete#reserved_item_names'
    get '/autocomplete/keywords/:type', to: 'script_autocomplete#keywords', type: /[^\/]+/
    get '/autocomplete/data/:type', to: 'script_autocomplete#ace_autocomplete_data', type: /[^\/]+/

    # format: false to ensure the full path is used and not interpreted as a format (.xxx)
    scope format: false do
      get '/storage/buckets', to: 'storage#buckets'
      get '/storage/volumes', to: 'storage#volumes'
      get '/storage/files/:root/(*path)', to: 'storage#files'
      get '/storage/exists/:object_id', to: 'storage#exists', object_id: /.*/
      get '/storage/download_file/:object_id', to: 'storage#download_file', object_id: /.*/
      post '/storage/download_multiple_files', to: 'storage#download_multiple_files'
      post '/storage/reingest', to: 'storage#reingest_files'
      get '/storage/reingest/:job_id', to: 'storage#reingest_status'
      get '/storage/repair_candidates', to: 'storage#repair_candidates'
      get '/storage/download/:object_id', to: 'storage#get_download_presigned_request', object_id: /.*/
      get '/storage/volume_download/:object_id', to: 'storage#get_volume_download_token', object_id: /.*/
      get '/storage/stream/:token', to: 'storage#stream_volume_file', token: /[A-Za-z0-9_-]+/
      get '/storage/upload/:object_id', to: 'storage#get_upload_presigned_request', object_id: /.*/
      put '/storage/upload_file/:object_id', to: 'storage#upload_file', object_id: /.*/
      delete '/storage/delete/:object_id', to: 'storage#delete', object_id: /.*/
      delete '/storage/delete_directory/(*object_id)', to: 'storage#delete_directory', object_id: /.*/
    end

    get  '/tables', to: 'tables#index'
    # format: false to ensure the file extension (.bin, .txt) remains and is passed to 'name'
    get  '/tables/*name', to: 'tables#body', format: false, defaults: { format: 'html' }
    post '/tables/*name/lock', to: 'tables#lock'
    post '/tables/*name/unlock', to: 'tables#unlock'
    post '/tables/binary', to: 'tables#binary'
    post '/tables/definition', to: 'tables#definition'
    post '/tables/report', to: 'tables#report'
    post '/tables/load', to: 'tables#load'
    post '/tables/generate', to: 'tables#generate'
    # Allow new_name to contain anything (including a dot '.')
    put '/tables/*name/save-as/*new_name', to: 'tables#save_as', new_name: /.*/
    # Must be last post /tables/*name so others will match first
    post '/tables/*name', to: 'tables#save'
    delete '/tables/*name', to: 'tables#destroy', format: false

    get "/screens", to: "screens#index"
    # Glob the screen so it can include subdirectories of TARGET/screens/
    # like SUB/FOO. format: false keeps a '.' in the name instead of treating
    # it as a format extension.
    get "/screen/:target/*screen", to: "screens#show", format: false
    post "/screen", to: "screens#create"
    delete '/screen/:target/*screen', to: 'screens#destroy', format: false

    # Custom panel types from plugins (PANEL)
    get "/panels", to: "panels#index"
    get "/dashboards", to: "dashboards#index"
    get "/dashboard/:target/:dashboard", to: "dashboards#show"
    post "/dashboard", to: "dashboards#create"
    delete "/dashboard/:target/:dashboard", to: "dashboards#destroy"
    # Enterprise version history (DashboardVersionController)
    get "/dashboard/:target/:dashboard/versions", to: "dashboard_version#versions"
    get "/dashboard/:target/:dashboard/version", to: "dashboard_version#version_body"
    post "/dashboard/:target/:dashboard/restore", to: "dashboard_version#restore"

    # Enterprise TSDB partition management (TsdbPartitionsController)
    get "/tsdb/partitions/destinations", to: "tsdb_partitions#destinations"
    get "/tsdb/partitions/settings", to: "tsdb_partitions#settings"
    put "/tsdb/partitions/settings", to: "tsdb_partitions#update_settings"
    get "/tsdb/partitions/schedule/preview", to: "tsdb_partitions#preview"
    get "/tsdb/partitions/status", to: "tsdb_partitions#status"
    get "/tsdb/partitions/archived", to: "tsdb_partitions#archived"
    post "/tsdb/partitions/run", to: "tsdb_partitions#run"
    post "/tsdb/partitions/restore", to: "tsdb_partitions#restore"
    post "/tsdb/partitions/release", to: "tsdb_partitions#release"
    post "/tsdb/partitions/rescan", to: "tsdb_partitions#rescan"
    post "/tsdb/partitions/unblock", to: "tsdb_partitions#unblock"
    get "/tsdb/partitions/jobs/:id", to: "tsdb_partitions#job"
    post "/tsdb/partitions/jobs/:id/cancel", to: "tsdb_partitions#cancel"

    get "/notebooks", to: "notebooks#index"
    get "/notebooks/running", to: "notebooks#running"
    get "/notebooks/completed", to: "notebooks#completed"
    get "/notebook/:target/:notebook", to: "notebooks#show"
    get "/notebook/:target/:notebook/:id", to: "notebooks#show"
    post "/notebook", to: "notebooks#create"
    post "/notebook/run", to: "notebooks#run"
    post "/notebook/complete/:id", to: "notebooks#complete"
    delete '/notebook/:target/:notebook', to: 'notebooks#destroy'

    get "/secrets", to: "secrets#index"
    post "/secrets/:key", to: "secrets#create", key: /[^\/]+/
    delete '/secrets/:key', to: 'secrets#destroy', key: /[^\/]+/

    # This route handles all the JSON DRB requests
    # It gets routed to the api_controller.rb api method which
    # ultimately calls OpenC3::Cts.instance.json_drb.process_request
    # to do the remote procedure call
    post "/api" => "api#api"
    get "/ping" => "api#ping"
    get "/tsdb" => "api#tsdb"

    get "/auth/token-exists" => "auth#token_exists"
    post "/auth/verify" => "auth#verify"
    post "/auth/verify-token" => "auth#verify_token"
    post "/auth/verify_service" => "auth#verify_service"
    post "/auth/set" => "auth#set"
    get "/auth/otp" => "auth#get_otp"

    get "/internal/health" => "internal_health#health"
    get "/internal/metrics" => "internal_metrics#index"
    get "/internal/status" => "internal_status#status"

    get "/news" => "news#index"
    get "/pluginstore" => "plugin_store#index"
    get "/time" => "time#get_current"
    get "map.json" => "tools#importmap"
    get "auth.js" => "tools#auth"
    get "/traefik" => "microservices#traefik"

    post "/redis/exec" => "redis#execute_raw"
    post "/tsdb/exec" => "tsdb#execute_raw"

    ##########################
    # COSMOS Enterprise Routes
    ##########################
    get "/users/active" => "users#active"
    match "/users/logout/:user", to: "users#logout", id: /[^\/]+/, via: [:patch, :put]

    get "/info" => "info#info"

    resources :roles, only: [:index, :create]
    get '/roles/:id', to: 'roles#show', id: /[^\/]+/
    match '/roles/:id', to: 'roles#update', id: /[^\/]+/, via: [:patch, :put]
    delete '/roles/:id', to: 'roles#destroy', id: /[^\/]+/

    get '/cmdauth', to: 'cmd_authority#index'
    post '/cmdauth/take', to: 'cmd_authority#take'
    post '/cmdauth/release', to: 'cmd_authority#release'
    post '/cmdauth/take-all', to: 'cmd_authority#take_all'
    post '/cmdauth/release-all', to: 'cmd_authority#release_all'

    get '/criticalcmd/status/:id', to: 'critical_cmd#status'
    post '/criticalcmd/approve/:id', to: 'critical_cmd#approve'
    post '/criticalcmd/reject/:id', to: 'critical_cmd#reject'
    get '/criticalcmd/canapprove/:id', to: 'critical_cmd#canapprove'

    post '/chat/stream', to: 'chat#stream'
    get '/chat/config', to: 'chat#config_show'
    post '/chat/config', to: 'chat#config_update'
    post '/chat/models', to: 'chat#models'
  end
end
