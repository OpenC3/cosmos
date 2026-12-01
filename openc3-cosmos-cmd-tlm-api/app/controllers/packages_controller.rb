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

require 'openc3/models/gem_model'
require 'openc3/models/python_package_model'

class PackagesController < ApplicationController
  # List the installed packages
  def index
    return unless authorization('system')
    gems = OpenC3::GemModel.names
    packages = OpenC3::PythonPackageModel.names(scope: params[:scope])
    render json: { ruby: gems, python: packages }
  end

  # Add a new package
  def create
    return unless authorization('admin')
    file = params[:package]
    if file
      temp_dir = Dir.mktmpdir
      result = false
      begin
        package_file_path = temp_dir + '/' + file.original_filename
        FileUtils.cp(file.tempfile.path, package_file_path)
        if File.extname(package_file_path) == '.gem'
          process_name = OpenC3::GemModel.put(package_file_path, gem_install: true, scope: params[:scope])
        else
          process_name = OpenC3::PythonPackageModel.put(package_file_path, package_install: true, scope: params[:scope], plugin: params[:plugin])
        end
        OpenC3::Logger.info("Package created: #{params[:package]}", scope: params[:scope], user: username())
        render json: process_name
      rescue => e
        OpenC3::Logger.error("Error installing package: #{file.original_filename}:#{e.formatted}", scope: params[:scope], user: username())
        render json: { status: 'error', message: e.message, type: e.class }, status: :bad_request
      ensure
        FileUtils.remove_entry_secure(temp_dir, true)
      end
    else
      OpenC3::Logger.error("Error installing package: Package file as params[:package] is required", scope: params[:scope], user: username())
      render json: { status: 'error', message: "Package file as params[:package] is required" }, status: :bad_request
    end
  end

  # Remove a package
  def destroy
    return unless authorization('admin')
    if params[:id]
      begin
        if params[:id] =~ /\.gem/
          OpenC3::GemModel.destroy(params[:id])
        else
          OpenC3::PythonPackageModel.destroy(params[:id], scope: params[:scope], plugin: params[:plugin])
        end
        OpenC3::Logger.info("Package destroyed: #{params[:id]}", scope: params[:scope], user: username())
        head :ok
      rescue => e
        OpenC3::Logger.error("Error destroying package: #{params[:id]}:#{e.formatted}", scope: params[:scope], user: username())
        render json: { status: 'error', message: e.message, type: e.class }, status: :bad_request
      end
    else
      OpenC3::Logger.error("Error destroying package: Package name as params[:id] is required", scope: params[:scope], user: username())
      render json: { status: 'error', message: "Package name as params[:id] is required" }, status: :bad_request
    end
  end

  # Return per-plugin Python dependency lists (package name + version) for each
  # plugin venv. Used by the Admin Packages tab to show installed dependencies
  # in a collapsible tree view per plugin.
  def trees
    return unless authorization('system')
    render json: OpenC3::PythonPackageModel.trees(scope: params[:scope])
  end

  # Return the packages in the system venv as "name-version" strings. The Admin
  # Packages tab warns when an upload into the shared folder names one of
  # these: the system venv comes first on PYTHONPATH, so the shared copy is
  # never imported. Not named `system`, which would shadow Kernel#system.
  def system_packages
    return unless authorization('system')

    render json: OpenC3::PythonPackageModel.system_venv_packages.sort
  end

  def download
    return unless authorization('admin')
    begin
      package_name = File.basename(params[:id]).split("__")[0]
      if package_name =~ /\.gem/
        package_file_path = OpenC3::GemModel.get(package_name)
      else
        package_file_path = OpenC3::PythonPackageModel.get(package_name)
      end
      file = File.read(package_file_path, mode: 'rb')
      render json: { filename: package_name, contents: Base64.encode64(file) }
    rescue Exception => e
      OpenC3::Logger.info("Package '#{params[:id]}' download failed: #{e.message}", user: username())
      render json: { status: 'error', message: e.message }, status: :internal_server_error
    end
  end
end
