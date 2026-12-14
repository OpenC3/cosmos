require 'open3'

PLUGIN_NAME = Dir['*.gemspec'][0].split('.')[0..-2].join('.')

# Matches offline_install = true outside a comment, or a \u escape that could
# spell the key. A missing key or `= false` means false, as it does in COSMOS.
OFFLINE_INSTALL = /^[^#\n]*(?:offline_install|\\[uU])[^#\n]*=\s*true\b/

task :require_version do
  unless ENV['VERSION']
    puts "VERSION is required: rake build VERSION=X.Y.Z"
    exit 1
  end
end

# Note: The sh command is built into Rake:
# https://rubydoc.info/gems/rake/FileUtils#sh-instance_method
task :build => [:require_version] do
  _, platform, *_ = RUBY_PLATFORM.split("-")
  if platform == 'mswin32' or platform == 'mingw32'
    puts "Warning: Building gem on Windows will lose file permissions"
  end

  # Run pnpm build if we have a package.json
  if File.exist?('package.json')
    sh('pnpm run build') do |ok, status|
      raise "pnpm run build failed" if !ok
    end
  end

  split_version = ENV['VERSION'].to_s.split('.')
  major = split_version[0]
  minor = split_version[1]
  if ENV['VERSION'] =~ /[a-zA-Z]+/
    # Prerelease version
    remainder = split_version[2..-1].join(".")
    remainder.gsub!('-', '.pre.') # Rubygems replaces dashes with .pre.
    remainder_split = remainder.split('.')
    patch = remainder_split[0]
    other = remainder_split[1..-1].join('.')
    gem_version = "#{major}.#{minor}.#{patch}.#{other}"
  else
    gem_version = ENV['VERSION']
  end
  gem_name = PLUGIN_NAME + '-' + gem_version + '.gem'

  # Bundle the locked Python wheels into python_wheels/ when pyproject.toml sets
  # [tool.openc3] offline_install = true, so the gem installs on an air-gapped
  # COSMOS. Only then is bundlewheels run, so a plugin that doesn't opt in still
  # builds with an openc3cli that predates it.
  if File.exist?('pyproject.toml')
    if File.read('pyproject.toml').match?(OFFLINE_INSTALL)
      begin
        output, status = Open3.capture2e('openc3cli', 'bundlewheels')
      rescue Errno::ENOENT
        raise "offline_install needs the openc3 gem to bundle Python wheels (gem install openc3)"
      end
      puts output
      unless status.success?
        if output.include?('Unknown task: bundlewheels')
          raise "This openc3cli can't bundle wheels for offline_install. Build with a COSMOS version that supports offline_install."
        end

        raise "openc3cli bundlewheels failed"
      end
    elsif Dir.exist?('python_wheels')
      puts "Warning: python_wheels/ exists but pyproject.toml does not set [tool.openc3] offline_install = true. " \
           "The gem will include these wheels, but COSMOS won't use them. Delete python_wheels/ to leave them out."
    end
  end

  sh('gem', 'build', PLUGIN_NAME)
  sh("openc3cli validate #{gem_name}") do |ok, status|
    if !ok && status.exitstatus == 127 # command not found
      puts "Install the openc3 gem to validate! (gem install openc3)"
    end
  end
end
