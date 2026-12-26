# encoding: ascii-8bit

# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require 'erb'
require 'psych'
require 'tempfile'

class Array
  def to_meta_config_yaml(indentation = 0)
    Psych.dump(self).split("\n")[1..-1].join("\n#{' '*indentation}")
  end
end
class Hash
  def to_meta_config_yaml(indentation = 0)
    Psych.dump(self).split("\n")[1..-1].join("\n#{' '*indentation}")
  end
end

# Reads YAML formatted files describing a configuration file
class MetaConfigParser
  class System
    def self.targets
      { 'Any Target Name' => '' }
    end
  end

  def self.load(filename)
    data = nil
    tf = Tempfile.new("temp.yaml")
    cwd = Dir.pwd
    Dir.chdir(File.dirname(filename))
    data = File.read(File.basename(filename))
    output = ERB.new(data).result(binding)
    tf.write(output)
    tf.close
    begin
      data = Psych.load_file(tf.path, aliases: true)
    rescue => e
      error_file = "ERROR_#{filename}"
      File.open(error_file, 'w') { |file| file.puts output }
      raise e.exception("#{e.message}\n\nParsed output written to #{File.expand_path(error_file)}\n")
    end
    tf.unlink
    Dir.chdir(cwd)
    data
  end

  def self.dump(object, filename)
    File.open(filename, 'w') do |file|
      file.write Psych.dump(object)
    end
  end
end

class CosmosMetaTag
  def initialize(text)
    @yaml_file = text
    @modifiers = {}
    @collection = {}
    @settings = {}
    @level = 2
  end

  def render
    page = ''
    puts "Processing #{@yaml_file}"
    meta = MetaConfigParser.load(@yaml_file)
    build_page(meta, page)
    page
  end

  def build_page(meta, page)
    modifiers = {}
    meta.each do |keyword, data|
      page << "\n#{'#' * @level} #{keyword}\n"
      # Handle deprecated keyword with a note box
      if data['deprecated']
        page << ":::note[Deprecated]\n"
        page << "#{data['deprecated']}\n"
        page << ":::\n\n"
      end

      # The since badge is displayed on the right side of the summary line if it exists
      since_badge = data['since'] ? "<span class=\"badge badge--secondary since-right\">Since #{data['since']}</span>" : ""
      page << "#{since_badge}**#{data['summary']}**\n\n"

      page << "#{data['description']}\n\n" if data['description']

      # Handle warning keyword with a note box
      if data['warning']
        page << ":::warning\n"
        page << "#{data['warning']}\n"
        page << ":::\n\n"
      end
      if data['parameters']
        build_parameters(data['parameters'], page)
      end
      if data['example']
        page << "\nExample Usage:\n"
        page << "```cosmos\n"
        page << "#{data['example'].strip}\n"
        page << "```\n"
        # If this is a screen, check to see if there is an image for the widget
        if File.basename(@yaml_file) == 'screen.yaml' and File.exist?("../static/img/telemetry_viewer/widgets/#{keyword.downcase}.png")
          page << "![#{keyword}](/img/telemetry_viewer/widgets/#{keyword.downcase}.png)\n\n"
        end
        # A plugin keyword's example as the plugin install dialog shows it
        if File.basename(@yaml_file) == 'plugins.yaml' and File.exist?("../static/img/plugins/#{keyword.downcase}.png")
          page << "\nThe example in the plugin install dialog:\n\n"
          page << "![#{keyword}](/img/plugins/#{keyword.downcase}.png)\n\n"
        end
      end
      if data['ruby_example'] or data['python_example']
        page << "\n<Tabs groupId=\"script-language\">\n"
        if data['python_example']
          page << "<TabItem value=\"python\" label=\"Python\">\n"
          page << "```cosmos\n"
          page << "#{data['python_example'].strip}\n"
          page << "```\n"
          page << "</TabItem>\n"
        end
        if data['ruby_example']
          page << "<TabItem value=\"ruby\" label=\"Ruby\">\n"
          page << "```cosmos\n"
          page << "#{data['ruby_example'].strip}\n"
          page << "```\n"
          page << "</TabItem>\n"
        end
        page << "</Tabs>\n"
      end
      saved_level = @level
      if data['modifiers']
        bump_level = false
        keys = data['modifiers'].keys
        # A subset of an already documented modifier list (e.g. ROUTER vs INTERFACE)
        # is described by reference rather than repeated
        superset = @modifiers.find { |_, other| other != keys and (keys - other).empty? and (other - keys).length < keys.length }
        if superset
          missing = superset[1] - keys
          page << "\n#{keyword} accepts the [#{superset[0]} Modifiers](##{superset[0].downcase}-modifiers) except #{missing.join(', ')}.\n"
        elsif not @modifiers.values.include?(keys)
          if bump_level == false
            bump_level = true
            @level += 1
          end
          @modifiers[keyword] = keys
          page << "\n#{'#' * (@level - 1)} #{keyword} Modifiers\n"
          page << "The following keywords must follow a #{keyword} keyword.\n"
          build_page(data['modifiers'], page)
        end
      end
      if data['collection']
        bump_level = false
        unless @collection.values.include?(data['collection'].keys)
          if bump_level == false
            bump_level = true
            @level += 1
          end
          @collection[keyword] = data['collection'].keys
          build_page(data['collection'], page)
        end
      end
      if data['settings']
        bump_level = false
        # unless @settings.values.include?(data['settings'].keys)
          if bump_level == false
            bump_level = true
            @level += 1
          end
          # @settings[keyword] = data['settings'].keys
          # page << "\n#{'#' * (@level - 1)} #{keyword} Settings\n"
          page << "The following settings apply to #{keyword}. They are applied using the SETTING keyword."
          build_page(data['settings'], page)
        # end
      end
      @level = saved_level
    end
  end

  def build_parameters(parameters, page)
    page << "| Parameter | Description | Required |\n"
    page << "|-----------|-------------|----------|\n"
    parameters.each do |param|
      description = param['description']
      if param['warning']
        description << '<br/><br/><span class="param_warning">'
        description << "Warning: #{param['warning']}"
        description << "</span>"
      end
      if param['values'].is_a?(Hash)
        description << "<br/><br/>Valid Values: <span class=\"values\">#{param["values"].keys.join(", ")}</span>"
        page << "| #{param['name']} | #{description} | #{param['required'] ? 'True' : 'False'} |\n"
        subparams = {}
        param['values'].each do |keyword, data|
          subparams[data['parameters']] ||= []
          subparams[data['parameters']] << keyword
        end
        # Special key that means we don't traverse subparameters but instead
        # just use the special documentation given
        if param.keys.include?('documentation')
          page << "\n#{param['documentation']}\n"
        else
          subparams.each do |parameters, keywords|
            if parameters
              page << "\nWhen #{param['name']} is #{keywords.join(', ')} the remaining parameters are:\n\n"
              build_parameters(parameters, page)
            end
          end
        end
      elsif param['values'].is_a? Array
        description << "<br/><br/>Valid Values: <span class=\"values\">#{param["values"].join(", ")}</span>"
        page << "| #{param['name']} | #{description} | #{param['required'] ? 'True' : 'False'} |\n"
      else
        page << "| #{param['name']} | #{description} | #{param['required'] ? 'True' : 'False'} |\n"
      end
    end
  end
end

docs = [
  ['../docs/configuration/_target.md', '/openc3/data/config/target_config.yaml'],
  ['../docs/configuration/_table.md', '/openc3/data/config/table_manager.yaml'],
  ['../docs/configuration/_telemetry-screens.md', '/openc3/data/config/screen.yaml'],
  ['../docs/configuration/_command.md', '/openc3/data/config/command.yaml'],
  ['../docs/configuration/_plugins.md', '/openc3/data/config/plugins.yaml'],
  ['../docs/configuration/_telemetry.md', '/openc3/data/config/telemetry.yaml'],
  ['../docs/configuration/_conversions.md', '/openc3/data/config/conversions.yaml'],
  ['../docs/configuration/_processors.md', '/openc3/data/config/processors.yaml'],
  ['../docs/configuration/_ontology.md', '/openc3/data/config/ontology.yaml'],
]

docs.each do |partial, yaml_file|
  if ARGV[0] != 'PLUGIN'
    yaml_file = "../..#{yaml_file}"
  end
  tag = CosmosMetaTag.new(yaml_file)
  content = tag.render
  partial_contents = File.open(partial, "r:UTF-8", &:read)
  partial_contents.gsub!("COSMOS_META", content)
  dirname = File.dirname(partial)
  basename = File.basename(partial)
  new_basename = File.join(dirname, basename[1..-1])
  File.open(new_basename, 'w') do |file|
    file.write(partial_contents)
  end
  puts "Wrote: #{new_basename}"
end
