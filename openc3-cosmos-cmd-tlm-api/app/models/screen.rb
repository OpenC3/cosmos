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

require 'openc3/utilities/target_file'
require 'openc3/models/target_model'

class Screen < OpenC3::TargetFile
  def self.all(scope)
    result = super(scope, ['screens'])
    # Only list screens belonging to currently installed targets. Modified
    # screens for uninstalled targets remain in storage so they're restored
    # if the target is reinstalled, but they aren't displayed in TlmViewer.
    installed_targets = OpenC3::TargetModel.names(scope: scope)
    screens = []
    result.each do |path|
      filename = strip_modified(path) # Don't differentiate modified - TODO: Should we?
      next unless File.extname(filename) == ".txt"
      next if File.basename(filename, ".txt")[0] == '_' # underscore filenames are partials
      parts = filename.split('/')
      # Screens live in TARGET/screens/, optionally nested in subdirectories
      # (TARGET/screens/sub/foo.txt). A 'screens' folder elsewhere in the
      # target isn't a screen location.
      next unless parts[1] == 'screens' and parts.length >= 3

      target = parts[0]
      next unless installed_targets.include?(target)
      screens << filename
    end
    screens
  end

  # Screen names are the path relative to TARGET/screens/ without the .txt
  # extension, e.g. 'FOO' or 'SUB/FOO' for TARGET/screens/sub/foo.txt
  def self.find(scope, target, screen)
    name = strip_modified(screen) # Remove '*' that indicates modified
    body(scope, screen_path(target, name))
  end

  def self.create(scope, target, screen, text)
    super(scope, screen_path(target, screen), text)
  end

  def self.destroy(scope, target, screen)
    super(scope, screen_path(target, screen))
  end

  # Filenames are lowercase. Validate here, not only in TargetFile.create and
  # destroy, because body doesn't check and a nested name could otherwise
  # contain '..' or empty segments.
  def self.screen_path(target, screen)
    name = "#{target}/screens/#{screen.downcase}.txt"
    validate_name(name)
    name
  end
end
