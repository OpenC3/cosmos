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

# Create the overall gemspec
Gem::Specification.new do |s|
  s.name = 'openc3-cosmos-ontologies'
  s.summary = 'OpenC3 COSMOS Ontologies'
  s.description = 'This plugin defines the standard COSMOS ontologies which targets can implement, and their Dashboards panels'
  s.authors = ['OpenC3, Inc.']
  s.email = ['plugins@openc3.com']
  s.homepage = 'https://github.com/OpenC3/cosmos'

  s.platform = Gem::Platform::RUBY
  s.required_ruby_version = '>= 3.4'

  s.version = ENV['VERSION'] || "0.0.0.#{Time.now.strftime('%Y%m%d%H%M%S')}"
  s.license = "OpenC3"

  s.files = Dir.glob("{ontologies,tools}/**/*") + %w(Rakefile LICENSE.md README.md plugin.txt)
end
