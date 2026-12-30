# encoding: utf-8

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

module OpenC3
  # The part of OntologyGenerator which finds out which versions of an ontology a target meets
  module OntologyConformance
    # What readers and senders rely on. The rest is the layout, or only shown to users.
    MEANING_KEYS = %w(data_type array_size minimum maximum units units_full states semantic).freeze

    private

    # @param versions [Hash<String=>Hash>] Definitions by version
    # @param implemented [Hash] The definition the target was checked against
    # @param provided [Hash<String=>Hash>] What the target has: for 'commands' and
    #   'telemetry', its packet definitions by name
    # @return [Array<String>] Every version the target meets
    def versions_met(implementation, versions, implemented, provided)
      versions.select do |version, definition|
        next true if definition.equal?(implemented)

        problems = version_problems(definition, provided)
        add_note(implementation, problems.empty? ? "also meets #{version}" : "doesn't meet #{version}: #{problems.join(', ')}")
        problems.empty?
      end.keys
    end

    # @return [Array<String>] Why something written for this version wouldn't work with the target
    def version_problems(definition, provided)
      [%w(commands command), %w(telemetry packet)].flat_map do |kind, label|
        definition[kind].flat_map do |name, packet|
          provided_packet = provided[kind][name]
          next packet['optional'] ? [] : ["the #{label} #{name} is missing"] unless provided_packet

          items = provided_packet['items'].to_h { |item| [item['name'], item] }
          problems = packet['items'].filter_map do |item|
            problem = kind == 'commands' ? parameter_problem(item, items[item['name']], provided_packet['supported']) : item_problem(item, items[item['name']])
            "#{name} #{item['name']} #{problem}" if problem
          end
          # Senders of this version don't know them
          required = (items.keys - item_names(packet)).select { |item_name| items[item_name]['required'] }
          problems + required.map { |item_name| "#{name} #{item_name} is REQUIRED" }
        end
      end
    end

    def item_problem(item, provided_item)
      if provided_item.nil?
        'is missing' unless item['optional']
      elsif !same_meaning?(item, provided_item)
        'is defined differently'
      end
    end

    def parameter_problem(item, provided_item, supported)
      # A target has to accept the default of an optional parameter too
      if provided_item.nil? or (!item['optional'] and !supported.include?(item['name']))
        'is missing'
      elsif !same_meaning?(item, provided_item) or !accepts_omission?(item, provided_item)
        'is defined differently'
      end
    end

    def same_meaning?(item, provided_item)
      MEANING_KEYS.all? { |key| item[key] == provided_item[key] }
    end

    # Whether leaving out the parameter does the same
    def accepts_omission?(item, provided_item)
      item['required'] or (!provided_item['required'] and item['default'] == provided_item['default'])
    end
  end
end
