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
  # extension, e.g. 'FOO' or 'SUB/FOO' for TARGET/screens/sub/foo.txt. Names
  # are shown and passed around in uppercase, so they're matched to files
  # without regard to case: 'MYDIR/SCREEN' finds TARGET/screens/MyDir/Screen.txt.
  # Lowercase files and subdirectories are recommended but any case works.
  def self.find(scope, target, screen)
    name = strip_modified(screen) # Remove '*' that indicates modified
    validate_name(name)
    # Screen files are usually lowercase so try that before listing the target
    text = body(scope, "#{target}/screens/#{name.downcase}.txt")
    return text if text

    path = existing_screen_path(target_screen_files(scope, target), target, name)
    path ? body(scope, path) : nil
  end

  def self.create(scope, target, screen, text)
    super(scope, screen_path(scope, target, screen), text)
  end

  def self.destroy(scope, target, screen)
    super(scope, screen_path(scope, target, screen))
  end

  # The storage path to write or delete a screen: the existing file that
  # matches without regard to case, or else a new lowercase file in the
  # existing subdirectory that matches without regard to case, or else in the
  # subdirectory as given
  def self.screen_path(scope, target, screen)
    # Check the name itself, not just the full path, so 'SUB/' (which would
    # become 'sub/.txt') is rejected along with '..', '.' and empty parts
    validate_name(screen)
    files = target_screen_files(scope, target)
    path = existing_screen_path(files, target, screen)
    unless path
      *dirs, basename = screen.split('/')
      dir = "#{target}/screens"
      unless dirs.empty?
        wanted = "#{dir}/#{dirs.join('/')}"
        dir = files.map { |file| File.dirname(file) }.find { |file_dir| file_dir.casecmp?(wanted) } || wanted
      end
      path = "#{dir}/#{basename.downcase}.txt"
    end
    validate_name(path)
    path
  end

  def self.existing_screen_path(files, target, screen)
    wanted = "#{target}/screens/#{screen}.txt"
    files.find { |file| file.casecmp?(wanted) }
  end

  # Every file under TARGET/screens/, nested ones included, without the
  # modified marker
  def self.target_screen_files(scope, target)
    OpenC3::TargetFile.all(scope, ['screens'], target: target).filter_map do |path|
      path = strip_modified(path)
      path if path.split('/')[1] == 'screens'
    end
  end
end
