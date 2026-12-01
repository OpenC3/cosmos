# encoding: ascii-8bit

# Create the overall gemspec
Gem::Specification.new do |s|
  s.name = '<%= plugin_name %>'
  s.summary = 'OpenC3 <%= plugin_name %> plugin'
  s.description = <<-EOF
    <%= plugin_name %> plugin for deployment to OpenC3
  EOF
  s.licenses = 'MIT'
  s.authors = ['Anonymous']
  s.email = ['name@domain.com']
  s.homepage = 'https://github.com/OpenC3/cosmos'
  s.platform = Gem::Platform::RUBY
  s.required_ruby_version = '>= 3.0'

  # The version lives in the Rakefile's PLUGIN_VERSION (change it with `rake
  # version`). `rake build VERSION=X.Y.Z` overrides it for one build.
  s.version = (ENV['VERSION'] || File.read(File.join(__dir__, 'Rakefile'))[/^PLUGIN_VERSION\s*=\s*['"]([^'"]+)['"]/, 1]).dup
<% if @@language == 'py' -%>
  # pyproject.toml and uv.lock must be in the gem for COSMOS to install the
  # plugin's python dependencies: install only sees files the gem contains.
  # Globbed rather than listed so the gem still builds before `uv lock` is run.
  # python_wheels/ holds the wheels `rake build` bundles when pyproject.toml
  # sets [tool.openc3] offline_install, and is absent otherwise.
<% end -%>
  s.files = Dir.glob("{targets,lib,public,tools,microservices}/**/*") + %w(Rakefile README.md LICENSE.md plugin.txt)<% if @@language == 'py' %> + Dir.glob("{pyproject.toml,uv.lock}") + Dir.glob("python_wheels/*")<% end %>
<% if @@language == 'py' -%>
  # Running tests or scripts locally writes bytecode next to the source; keep it out of the gem.
  s.files = s.files.reject { |file| file.include?('__pycache__') }
<% end -%>

  s.metadata = {
    # These fields are used when you submit your plugin to the OpenC3 Store at store.openc3.com
    # See this help page for more detail: https://store.openc3.com/help/guidelines
    "source_code_uri" => "https://github.com/your-github/plugin-repo",
    "openc3_store_title" => "<%= plugin_orig %>",
    "openc3_store_description" => "Describe what your plugin does here.",
    "openc3_store_keywords" => "some, comma-delimited, search terms",
    "openc3_store_image" => "public/store_img.png",
    "openc3_cosmos_minimum_version" => "6.0.0", # OPTIONAL
    "openc3_store_access_type" => "public" # OPTIONAL
  }
end
