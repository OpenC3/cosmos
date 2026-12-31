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

# NOTE: Run this file from the root to get the .env vars set:
# cosmos % ruby scripts/release/package_audit.rb

require 'open3'
require 'fileutils'
require 'tmpdir'
require 'json'
require 'yaml'
require 'time'
require 'digest'

$overall_apk = []
$overall_apt = []
$overall_rpm = []
$overall_dnf = []
$overall_gems = []
$overall_wheels = []
$overall_pnpm = []

ROOT_DIR = File.expand_path(File.join(__dir__, '..', '..'))

def prompt_yes_no(message, default: true)
  default_str = default ? 'Y/n' : 'y/N'
  print "#{message} [#{default_str}]: "
  STDOUT.flush
  response = STDIN.gets&.strip&.downcase
  return default if response.nil? || response.empty?
  response.start_with?('y')
end

# True if `new_v` increments the major component of `old_v` (semver-shaped).
# Both can be plain "1.2.3" or have a "v" prefix and/or trailing suffix like
# "-alpine". Returns false if either string doesn't look like semver.
def major_version_change?(old_v, new_v)
  old_m = old_v.to_s.match(/v?(\d+)\.(\d+)\.(\d+)/)
  new_m = new_v.to_s.match(/v?(\d+)\.(\d+)\.(\d+)/)
  return false unless old_m && new_m
  new_m[1].to_i > old_m[1].to_i
end

# Leading numeric components of a version, ignoring a "v" prefix and any
# trailing suffix. "v1.8.1.1-alpine" => [1, 8, 1, 1], "7.1.2.pre.beta0" => [7, 1, 2]
def version_parts(version)
  match = version.to_s.match(/\Av?(\d+(?:\.\d+)*)/)
  return [] unless match
  match[1].split('.').map(&:to_i)
end

# True if the first two components (major.minor) are identical, i.e. the change
# is a patch/build level bump like 1.8.1 -> 1.8.1.1, 1.8.1.1 -> 1.8.2, or
# 2026.8.23 -> 2026.8.24. Returns false if either version lacks two components
# so we fall back to prompting when we can't tell.
def patch_version_change?(old_v, new_v)
  old_parts = version_parts(old_v)
  new_parts = version_parts(new_v)
  return false if old_parts.length < 2 || new_parts.length < 2
  old_parts[0, 2] == new_parts[0, 2]
end

# Upgrade-aware prompt. Patch level changes (same major.minor) apply without
# asking. Otherwise defaults to yes; if the change crosses a major version
# boundary, asks a follow-up "Are you sure?" that defaults to no.
def prompt_update?(message, current, new_version)
  if patch_version_change?(current, new_version)
    puts "#{message} [auto-yes: patch update #{current} -> #{new_version}]"
    return true
  end
  return false unless prompt_yes_no(message)
  return true unless major_version_change?(current, new_version)
  prompt_yes_no("  Major version change (#{current} -> #{new_version}). Are you sure?", default: false)
end

# Update `KEY=value` (no quotes) on the same line. Used for Dockerfile ARGs,
# shell script variable assignments, --build-arg flags, and .env entries.
# Skips lines where the value is a shell variable expansion (`=${FOO}` or `=$FOO`)
# since those should stay as references, not be rewritten to a literal.
def update_key_value(path, key, new_value)
  unless File.exist?(path)
    puts "WARN: #{path} does not exist"
    return false
  end
  content = File.read(path)
  pattern = /^(.*\b#{Regexp.escape(key)})=(\S+)/
  matched = false
  new_content = content.gsub(pattern) do |full|
    value = $2
    if value.start_with?('$')
      full # leave shell-var references alone
    else
      matched = true
      "#{$1}=#{new_value}"
    end
  end
  unless matched
    puts "WARN: #{key} not found in #{path}"
    return false
  end
  return true if content == new_content
  File.write(path, new_content)
  puts "  Updated #{key}=#{new_value} in #{path.sub(ROOT_DIR + '/', '')}"
  true
end

def get_docker_version(path, arg: nil)
  args = {}
  version = ''
  File.open(path) do |file|
    file.each do |line|
      if line.include?("ARG")
        parts = line.split("ARG")[1].strip.split('=')
        args[parts[0]] = parts[1]
        if arg and line.include?(arg)
          return parts[1].strip
        end
      end
      if line.include?("FROM")
        # Remove "AS ..." qualifiers in the FROM line
        line.gsub!(/as\s+.*/i, '')
        version = line.split(':')[-1].strip
        # Check for an ARG variable
        if version.include?("${")
          version = args[version[2..-2]]
        end
        # Stop at the first FROM
        break
      end
    end
  end
  return version
end

def make_sorted_hash(name_versions)
  result = {}
  name_versions.sort!
  name_versions.each do |name, version, package|
    result[name] ||= [[], []]
    result[name][0] << version
    result[name][1] << package
  end
  result.each do |_name, data|
    data[0].uniq!
    data[1].uniq!
  end
  result
end

def breakup_versioned_package(line, name_versions, package)
  split_line = line.split('-')
  found = false
  (split_line.length - 1).times do |index|
    i = index + 1
    if (split_line[i][0] =~ /\d/) or split_line[i -1] == 'pubkey'
      name = split_line[0..(i - 1)].join('-')
      version = split_line[i..-1].join('-')
      name_versions << [name, version, package]
      found = true
      break
    end
  end
  raise "Couldn't breakup version for #{package}" unless found
end

def extract_apk(container)
  container_name = container[:name]
  name_versions = []
  results, stderr, status = Open3.capture3("docker run --entrypoint '' --rm --user root #{container_name} apk list -I")
  if status.exitstatus != 0
    puts "apk command failed with exit status #{status.exitstatus} for container #{container_name}"
    puts "Raw apk output:\n#{results}"
    puts "Raw apk error output:\n#{stderr}" unless stderr.strip.empty?
  end
  results.each_line do |line|
    package = line.split(' ')[0]
    breakup_versioned_package(package, name_versions, package)
  end
  $overall_apk.concat(name_versions)
  make_sorted_hash(name_versions)
end

def extract_apt(container)
  container_name = container[:name]
  results, stderr, status = Open3.capture3("docker run --entrypoint '' --rm --user root #{container_name} apt list --installed")
  if status.exitstatus != 0
    puts "apt command failed with exit status #{status.exitstatus} for container #{container_name}"
    puts "Raw apt output:\n#{results}"
    puts "Raw apt error output:\n#{stderr}" unless stderr.strip.empty?
  end
  name_versions = []
  results.each_line do |line|
    next if line =~ /Listing/
    name = line.split("/now")[0]
    version = line.split(' ')[1]
    name_versions << [name, version, nil]
  end
  $overall_apt.concat(name_versions)
  make_sorted_hash(name_versions)
end

def extract_rpm(container)
  container_name = container[:name]
  name_versions = []
  results, stderr, status = Open3.capture3("docker run --entrypoint '' --rm --user root #{container_name} rpm -qa")
  if status.exitstatus != 0
    puts "rpm command failed with exit status #{status.exitstatus} for container #{container_name}"
    puts "Raw rpm output:\n#{results}"
    puts "Raw rpm error output:\n#{stderr}" unless stderr.strip.empty?
  end
  results.each_line do |line|
    full_package = line.strip
    split_line = full_package.split('.')
    if split_line.length > 1
      split_line = split_line[0..-3] # Remove el8 and arch
    end
    line = split_line.join('.')
    breakup_versioned_package(line, name_versions, full_package)
  end
  $overall_rpm.concat(name_versions)
  make_sorted_hash(name_versions)
end

def extract_dnf(container)
  container_name = container[:name]
  name_versions = []
  results, stderr, status = Open3.capture3("docker run --entrypoint '' --rm --user root #{container_name} dnf list --installed")
  if status.exitstatus != 0
    puts "dnf command failed with exit status #{status.exitstatus} for container #{container_name}"
    puts "Raw dnf output:\n#{results}"
    puts "Raw dnf error output:\n#{stderr}" unless stderr.strip.empty?
  end
  results.each_line do |line|
    next if line =~ /Installed Packages/ || line.strip.empty?
    parts = line.split(' ')
    name_versions << [parts[0], parts[1], nil]
  end
  $overall_dnf.concat(name_versions)
  make_sorted_hash(name_versions)
end

def extract_gems(container)
  container_name = container[:name]
  name_versions = []
  lines = `docker run --rm #{container_name} gem list --local`
  lines.each_line do |line|
    split_line = line.strip.split(' ')
    name = split_line[0]
    rest = split_line[1..-1].join(' ')
    versions = rest[1..-2]
    versions.gsub!("default: ", "")
    versions = versions.split(',')
    name_versions << [name, versions, nil]
  end
  $overall_gems.concat(name_versions)
  make_sorted_hash(name_versions)
end

def extract_wheels(container)
  container_name = container[:name]
  name_versions = []
  lines = `docker run --rm #{container_name} pip list`
  lines.each_line do |line|
    split_line = line.strip.split(' ')
    name = split_line[0]
    version = split_line[1]
    name_versions << [name, version, nil]
  end
  $overall_wheels.concat(name_versions)
  make_sorted_hash(name_versions)
end

def extract_pnpm(container)
  container_name = container[:name]
  name_versions = []
  pnpm_lock_paths = container[:pnpm]
  pnpm_lock_paths.each do |path|
    local_name = path.split('/')[-1]
    id = `docker create #{container_name}`.strip
    `docker cp #{id}:#{path} .`
    `docker rm -v #{id}`
    begin
      data = File.read(local_name)
      name_versions.concat(process_pnpm(data))
    ensure
      FileUtils.rm_f(local_name)
    end
  end
  $overall_pnpm.concat(name_versions)
  make_sorted_hash(name_versions)
end

def process_pnpm(data)
  result = []
  begin
    lock_data = YAML.safe_load(data)
    if lock_data['packages']
      lock_data['packages'].each do |package_key, _package_info|
        next if package_key.nil? || package_key.empty?

        if package_key.start_with?('@') && package_key.count('@') >= 2 # like '@babel/core@7.28.4'
          last_at_index = package_key.rindex('@')
          name = package_key[0...last_at_index]
          version = package_key[last_at_index + 1..-1]
        elsif !package_key.start_with?('@') && package_key.include?('@') # like 'vue@3.5.21'
          parts = package_key.split('@')
          name = parts[0]
          version = parts[1]
        else
          name = package_key
          version = 'unknown'
        end
        result << [name, version, nil] if !name&.empty? && !version&.empty?
      end
    end
  rescue StandardError => e
    puts "Error parsing pnpm-lock.yaml: #{e.message}"
  end

  result
end

def build_section(title, name_version_hash, show_full_packages = false)
  report = ""
  report << "#{title}:\n"
  name_version_hash.each do |name, data|
    versions = data[0]
    packages = data[1]
    if show_full_packages
      report << "  #{name} (#{versions.join(', ')}) [#{packages.join(', ')}]\n"
    else
      report << "  #{name} (#{versions.join(', ')})\n"
    end
  end
  report
end

def build_summary_report(containers)
  report = ""
  report << "OpenC3 COSMOS Package Report Summary\n"
  report << ("-" * 80)
  report << "\n\nCreated: #{Time.now}\n\n"
  report << "Containers:\n"
  containers.each do |container|
    if container[:base_image]
      report << "  #{container[:name]} - Base Image: #{container[:base_image]}\n"
    else
      report << "  #{container[:name]}\n"
    end
  end
  report << "\n"
  if $overall_apk.length > 0
    report << build_section("APK Packages", make_sorted_hash($overall_apk), false)
    report << "\n"
  end
  if $overall_apt.length > 0
    report << build_section("APT Packages", make_sorted_hash($overall_apt), false)
    report << "\n"
  end
  if $overall_rpm.length > 0
    report << build_section("RPM Packages", make_sorted_hash($overall_rpm), true)
    report << "\n"
  end
  if $overall_dnf.length > 0
    report << build_section("DNF Packages", make_sorted_hash($overall_dnf), true)
    report << "\n"
  end
  if $overall_gems.length > 0
    report << build_section("Ruby Gems", make_sorted_hash($overall_gems), false)
    report << "\n"
  end
  if $overall_wheels.length > 0
    report << build_section("Python Wheels", make_sorted_hash($overall_wheels), false)
    report << "\n"
  end
  if $overall_pnpm.length > 0
    report << build_section("Node Packages", make_sorted_hash($overall_pnpm), false)
    report << "\n"
  end
  report
end

def build_container_report(container)
  report = ""
  report << "Container: #{container[:name]}\n"
  report << "Base Image: #{container[:base_image]}\n" if container[:base_image]
  report << build_section("APK Packages", extract_apk(container), false) if container[:apk]
  report << build_section("APT Packages", extract_apt(container), false) if container[:apt]
  report << build_section("RPM Packages", extract_rpm(container), true) if container[:rpm]
  report << build_section("DNF Packages", extract_dnf(container), true) if container[:dnf]
  report << build_section("Ruby Gems", extract_gems(container), false) if container[:gems]
  report << build_section("Python Wheels", extract_wheels(container), false) if container[:python]
  report << build_section("Node Packages", extract_pnpm(container), false) if container[:pnpm]
  report << "\n"
  report
end

def build_report(containers)
  report = ""
  report << "Individual Container Reports\n"
  report << ("-" * 80)
  report << "\n\n"
  containers.each do |container|
    report << build_container_report(container)
  end
  report
end

# The current point release of a Debian suite, e.g. "13.7" for trixie today.
# It is the `Version:` field of the archive's signed Release file. Returns nil
# if the archive is unreachable or the field is missing - a release audit
# should report that, not die on it.
def debian_point_release(client, release)
  resp = client.get("https://deb.debian.org/debian/dists/#{release}/Release")
  return nil unless resp.status == 200
  resp.body[/^Version:\s*(\S+)/, 1]
rescue StandardError => e
  puts "WARN: Could not read the Debian '#{release}' Release file: #{e.message}"
  nil
end

# root_dir is the repo whose .env and Dockerfiles get rewritten when a bump is
# accepted. Enterprise passes its own root since it loads this lib from core.
def check_debian(client, root_dir: ROOT_DIR)
  release = ENV.fetch('DEBIAN_RELEASE')
  ruby_version = ENV.fetch('RUBY_VERSION')

  # Verify the pinned base image tags actually exist on Docker Hub.
  # RUBY_PATCH_VERSION is optional so callers whose .env predates it still work.
  ruby_tag = "#{ENV.fetch('RUBY_PATCH_VERSION', ruby_version)}-slim-#{release}"
  unless docker_tag_exists?(client, 'library/ruby', ruby_tag)
    puts "ERROR: Could not find ruby image tag: #{ruby_tag}"
  end
  debian_tag = "#{release}-slim"
  unless docker_tag_exists?(client, 'library/debian', debian_tag)
    puts "ERROR: Could not find debian image tag: #{debian_tag}"
  end

  # Check for a newer Ruby minor/major line built on the same Debian release.
  # Patch releases are handled by check_ubi_ruby and check_ruby_patch.
  major, minor = ruby_version.split('.').map(&:to_i)
  new_ruby = nil
  [[major, minor + 1], [major + 1, 0]].each do |mj, mn|
    candidate = "#{mj}.#{mn}"
    if docker_tag_exists?(client, 'library/ruby', "#{candidate}-slim-#{release}")
      new_ruby = candidate
      break
    end
  end
  puts "NOTE: Ruby has a newer version available: #{new_ruby} (current #{ruby_version})" if new_ruby

  # Debian stable releases roll on a multi-year cadence and require manual review
  # of the release notes (codenames don't sort by version), so just remind.
  puts "NOTE: Building on Debian '#{release}'. Verify it is still the current stable release: https://www.debian.org/releases/"

  # The base image tags are rolling and carry no point release, and Docker
  # Official Images lags a point release by days or weeks, so DEBIAN_POINT_RELEASE
  # is what actually decides which one we ship: it busts the apt layer cache in
  # the Debian Dockerfiles and those builds assert they reached it. Nothing else
  # notices when Debian rolls one, hence this check.
  point_release = ENV.fetch('DEBIAN_POINT_RELEASE', nil)
  current_point = debian_point_release(client, release)
  if current_point.nil?
    puts "WARN: Could not determine the current Debian '#{release}' point release"
  elsif point_release.nil? || point_release.empty?
    puts "ERROR: DEBIAN_POINT_RELEASE is not set in .env (Debian '#{release}' is at #{current_point})"
  elsif point_release != current_point
    puts "NOTE: Debian '#{release}' is at point release #{current_point}, building #{point_release}"
    if prompt_update?("Update Debian point release from #{point_release} to #{current_point}?", point_release, current_point)
      update_debian_files('DEBIAN_POINT_RELEASE', current_point, root_dir: root_dir)
    end
  end

  # Verify the roadmap.md documents the current Debian release
  roadmap_path = File.join(ROOT_DIR, 'docs.openc3.com/docs/development/roadmap.md')
  if File.exist?(roadmap_path)
    roadmap = File.read(roadmap_path)
    unless roadmap.include?("Debian release is [#{release}]")
      puts "WARN: roadmap.md does not mention Debian #{release}. Update the base OS version in docs.openc3.com/docs/development/roadmap.md"
    end
  else
    puts "WARN: Could not find roadmap.md at #{roadmap_path}"
  end

  return unless new_ruby
  if prompt_update?("Update Ruby from #{ruby_version} to #{new_ruby}?", ruby_version, new_ruby)
    update_debian_files('RUBY_VERSION', new_ruby, root_dir: root_dir)
  end
end

# Update a build variable (RUBY_VERSION, RUBY_PATCH_VERSION, DEBIAN_POINT_RELEASE) in the .env and any
# Dockerfile that pins it as a default ARG, then reload the in-process ENV.
def update_debian_files(key, new_value, root_dir: ROOT_DIR)
  update_key_value(File.join(root_dir, '.env'), key, new_value)
  Dir.glob(File.join(root_dir, '**', 'Dockerfile*')).each do |path|
    next unless File.read(path).match?(/^ARG\s+#{Regexp.escape(key)}=/)
    update_key_value(path, key, new_value)
  end
  ENV[key] = new_value
  puts "  NOTE: also update docs.openc3.com/docs/development/roadmap.md and openc3-ruby/Dockerfile-ubi if needed"
end

# Returns the new version selected by the user (and applied), or nil
# npm ships its whole dependency tree inside its published tarball, so what
# openc3-node is exposed to is whatever those bundled copies are - no lockfile
# in this repo controls them. These are the ones that have carried advisories.
NPM_BUNDLED_DEPS = %w[brace-expansion ip-address tar undici].freeze

# Versions of NPM_BUNDLED_DEPS inside the published npm tarball, e.g.
# {"tar" => "7.5.22", ...}. npm can ship more than one copy of a dep; the
# oldest is reported, since that is the copy that decides the exposure.
# Returns nil if the tarball cannot be fetched or unpacked.
def npm_bundled_deps(version)
  Dir.mktmpdir do |dir|
    tgz = File.join(dir, 'npm.tgz')
    url = "https://registry.npmjs.org/npm/-/npm-#{version}.tgz"
    unless system('curl', '-sfL', url, '-o', tgz, out: File::NULL, err: File::NULL)
      puts "WARN: Could not download #{url}"
      return nil
    end
    unless system('tar', 'xzf', tgz, '-C', dir, out: File::NULL, err: File::NULL)
      puts "WARN: Could not unpack the npm #{version} tarball"
      return nil
    end
    NPM_BUNDLED_DEPS.to_h do |dep|
      found = Dir.glob(File.join(dir, 'package', '**', 'node_modules', dep, 'package.json')).filter_map do |path|
        begin
          JSON.parse(File.read(path))['version']
        rescue JSON::ParserError
          nil
        end
      end
      [dep, found.min_by { |v| Gem::Version.new(v) }]
    end
  end
end

# The bundled deps `candidate` moves BACKWARDS relative to `baseline`, as
# "tar 7.5.19 < 7.5.22" strings. Empty means the bump is safe to take.
#
# This is why npm cannot be audited by recency like every other pin in this
# file. npm 12.0.2 is the newest npm and bundles OLDER brace-expansion,
# ip-address and tar than 11.19.1 does, so "take the latest" would quietly
# reintroduce the advisories openc3-node is pinned to escape.
def npm_bundled_regressions(baseline, candidate)
  NPM_BUNDLED_DEPS.filter_map do |dep|
    old = baseline[dep]
    new = candidate[dep]
    # A dep npm stopped bundling is not a regression - the exposure is gone.
    next if old.nil? || new.nil?
    next if Gem::Version.new(new) >= Gem::Version.new(old)
    "#{dep} #{new} < #{old}"
  end
end

def describe_bundled(deps)
  deps.map { |dep, version| "#{dep} #{version || '(not bundled)'}" }.join(', ')
end

# openc3-node pins three things by hand - the node runtime, npm and pnpm - and
# nothing else in this audit looks at that Dockerfile.
def check_node(client)
  dockerfile = File.join(ROOT_DIR, 'openc3-node/Dockerfile')
  check_node_runtime(client, dockerfile)
  check_npm(client, dockerfile)
  check_pnpm(client, dockerfile)
end

# Stay on the pinned major: it is an LTS line, and moving off it is a deliberate
# decision rather than something to accept mid-audit.
def check_node_runtime(client, dockerfile)
  current = get_docker_version(dockerfile, arg: 'NODE_VERSION')
  return puts("WARN: NODE_VERSION not found in openc3-node/Dockerfile") if current.nil?
  puts "Checking node against version: #{current}"
  resp = client.get('https://nodejs.org/dist/index.json')
  return puts("WARN: Could not read https://nodejs.org/dist/index.json") unless resp.status == 200
  major = current.split('.').first
  newest = JSON.parse(resp.body)
               .map { |release| release['version'].to_s.sub(/\Av/, '') }
               .select { |v| v.split('.').first == major && !v.include?('-') }
               .max_by { |v| Gem::Version.new(v) }
  if newest.nil? || newest == current
    puts "node is up to date with #{current}"
    return
  end
  puts "NOTE: node #{major}.x has a newer release: #{newest}, Current Version: #{current}"
  return unless prompt_update?("Update node from #{current} to #{newest}?", current, newest)
  update_key_value(dockerfile, 'NODE_VERSION', newest)
end

# Only two candidates are ever worth weighing: the newest npm overall and the
# newest on the pinned major. Each one costs a tarball download to inspect, and
# a candidate is offered only if it regresses none of NPM_BUNDLED_DEPS.
def check_npm(client, dockerfile)
  current = get_docker_version(dockerfile, arg: 'NPM_VERSION')
  return puts("WARN: NPM_VERSION not found in openc3-node/Dockerfile") if current.nil?
  puts "Checking npm against version: #{current}"
  resp = client.get('https://registry.npmjs.org/npm')
  return puts("WARN: Could not read the npm registry metadata") unless resp.status == 200
  released = JSON.parse(resp.body)['versions'].keys.reject { |v| v.include?('-') }
  newer = released.select { |v| Gem::Version.new(v) > Gem::Version.new(current) }
  if newer.empty?
    puts "npm is up to date with #{current}"
    return
  end

  baseline = npm_bundled_deps(current)
  return puts("WARN: Could not inspect the bundled dependencies of npm #{current}") if baseline.nil?
  puts "  npm #{current} bundles #{describe_bundled(baseline)}"

  major = current.split('.').first
  candidates = [
    newer.max_by { |v| Gem::Version.new(v) },
    newer.select { |v| v.split('.').first == major }.max_by { |v| Gem::Version.new(v) },
  ].compact.uniq.sort_by { |v| Gem::Version.new(v) }.reverse

  candidates.each do |candidate|
    deps = npm_bundled_deps(candidate)
    next if deps.nil?
    regressions = npm_bundled_regressions(baseline, deps)
    if regressions.any?
      puts "NOTE: npm #{candidate} is newer but bundles older #{regressions.join(', ')} - not offering it"
      next
    end
    puts "NOTE: npm has a newer version: #{candidate}, Current Version: #{current}"
    puts "  npm #{candidate} bundles #{describe_bundled(deps)}"
    next unless prompt_update?("Update npm from #{current} to #{candidate}?", current, candidate)
    update_key_value(dockerfile, 'NPM_VERSION', candidate)
    return
  end
  puts "npm stays at #{current}"
end

# pnpm is pinned in both node Dockerfiles and they have to agree - the UBI image
# is the same tool on a different base.
def check_pnpm(client, dockerfile)
  ubi = File.join(ROOT_DIR, 'openc3-node/Dockerfile-ubi')
  current = get_docker_version(dockerfile, arg: 'PNPM_VERSION')
  return puts("WARN: PNPM_VERSION not found in openc3-node/Dockerfile") if current.nil?
  ubi_pinned = File.read(ubi)[/^ARG\s+PNPM_VERSION=(\S+)/, 1]
  if ubi_pinned && ubi_pinned != current
    puts "WARN: Dockerfile-ubi pins pnpm #{ubi_pinned} but Dockerfile pins #{current}; both get set from Dockerfile"
  end
  puts "Checking pnpm against version: #{current}"
  resp = client.get('https://registry.npmjs.org/pnpm')
  return puts("WARN: Could not read the pnpm registry metadata") unless resp.status == 200
  major = current.split('.').first
  newest = JSON.parse(resp.body).dig('dist-tags', "latest-#{major}")
  if newest.nil? || newest == current
    puts "pnpm is up to date with #{current}"
    return
  end
  puts "NOTE: pnpm #{major}.x has a newer release: #{newest}, Current Version: #{current}"
  return unless prompt_update?("Update pnpm from #{current} to #{newest}?", current, newest)
  update_key_value(dockerfile, 'PNPM_VERSION', newest)
  update_key_value(ubi, 'PNPM_VERSION', newest)
end

def check_versitygw(client, versitygw_version)
  puts "Checking versitygw against version: #{versitygw_version}"
  resp = client.get('https://api.github.com/repos/versity/versitygw/releases').body
  releases = JSON.parse(resp)
  versions = releases.map { |r| r['tag_name'] }
  candidates = validate_versions(versions, versitygw_version, 'versitygw')
  new_version = prompt_for_upgrade('versitygw (will download binaries)', versitygw_version, candidates)

  # Self-heal: even when up to date, (re)download if the configured version's
  # tarballs are missing from openc3-buckets (e.g. the version string was bumped
  # without the matching binaries being fetched).
  if new_version.nil?
    return nil if versitygw_binaries_present?(versitygw_version)
    puts "versitygw #{versitygw_version} binaries missing from openc3-buckets; downloading."
    new_version = versitygw_version
  end

  return nil unless download_versitygw_binaries(new_version)
  update_key_value(File.join(ROOT_DIR, 'openc3-buckets/Dockerfile'), 'OPENC3_VERSITYGW_VERSION', new_version)
  update_key_value(File.join(ROOT_DIR, 'openc3-buckets/Dockerfile-ubi'), 'OPENC3_VERSITYGW_VERSION', new_version)
  update_key_value(File.join(ROOT_DIR, 'scripts/release/build_multi_arch.sh'), 'OPENC3_VERSITYGW_VERSION', new_version)
  update_key_value(File.join(ROOT_DIR, 'scripts/linux/openc3_build_ubi.sh'), 'OPENC3_VERSITYGW_VERSION', new_version)
  new_version
end

# True if both Linux release tarballs for `version` already exist in openc3-buckets.
def versitygw_binaries_present?(version)
  %w[arm64 x86_64].all? do |arch|
    File.exist?(File.join(ROOT_DIR, 'openc3-buckets', "versitygw_#{version}_Linux_#{arch}.tar.gz"))
  end
end

# Download both Linux versitygw release tarballs (arm64 + x86_64) into
# openc3-buckets/ and remove any other-version versitygw Linux tarballs left
# behind. Returns true on success. On any download failure the partial new files
# are removed and the existing tarballs are left untouched so the build still has
# a working version.
def download_versitygw_binaries(version)
  buckets_dir = File.join(ROOT_DIR, 'openc3-buckets')
  arches = %w[arm64 x86_64]
  new_paths = arches.map { |arch| File.join(buckets_dir, "versitygw_#{version}_Linux_#{arch}.tar.gz") }
  arches.zip(new_paths).each do |arch, path|
    url = "https://github.com/versity/versitygw/releases/download/#{version}/versitygw_#{version}_Linux_#{arch}.tar.gz"
    puts "  Downloading #{url}"
    unless system("curl -fSL #{url} -o #{path}")
      puts "ERROR: failed to download #{url}"
      new_paths.each { |p| FileUtils.rm_f(p) }
      return false
    end
  end
  if new_paths.any? { |p| File.size(p) < 1_000_000 }
    puts "ERROR: downloaded versitygw tarball looks invalid (too small) - check the release URL"
    new_paths.each { |p| FileUtils.rm_f(p) }
    return false
  end
  # Remove tarballs for any other version so only the current pair remains.
  Dir.glob(File.join(buckets_dir, 'versitygw_*_Linux_*.tar.gz')).each do |p|
    FileUtils.rm_f(p) unless new_paths.include?(p)
  end
  puts "  Updated versitygw binaries to #{version}"
  true
end

def check_tsdb(client, tsdb_version)
  puts "Checking tsdb against version: #{tsdb_version}"
  resp = client.get('https://api.github.com/repos/questdb/questdb/releases').body
  releases = JSON.parse(resp)
  versions = releases.map { |r| r['tag_name'] }
  candidates = validate_versions(versions, tsdb_version, 'tsdb')
  new_version = prompt_for_upgrade('questdb/tsdb', tsdb_version, candidates)
  return nil unless new_version
  update_key_value(File.join(ROOT_DIR, 'openc3-tsdb/Dockerfile'), 'OPENC3_TSDB_VERSION', new_version)
  new_version
end

# The UBI image compiles Ruby from a source tarball committed to openc3-ruby/,
# so its patch version only moves when someone bumps it here. The Debian image
# follows it through check_ruby_patch. Stay on the RUBY_VERSION minor line: moving off it is a deliberate decision,
# not an audit-time one.
def check_ubi_ruby(client, ruby_version)
  dockerfile = File.join(ROOT_DIR, 'openc3-ruby/Dockerfile-ubi')
  return puts("WARN: openc3-ruby/Dockerfile-ubi does not exist") unless File.exist?(dockerfile)
  current = File.read(dockerfile)[/ruby-(\d+\.\d+\.\d+)\.tar\.gz/, 1]
  return puts("WARN: ruby-<version>.tar.gz not found in openc3-ruby/Dockerfile-ubi") if current.nil?
  puts "Checking ubi ruby against version: #{current}"
  releases = ruby_releases(client, ruby_version)
  return nil if releases.nil?
  newest = releases.keys.max_by { |v| Gem::Version.new(v) }
  return puts("WARN: no ruby #{ruby_version}.x releases found in index.txt") if newest.nil?
  if Gem::Version.new(newest) <= Gem::Version.new(current)
    puts "ubi ruby is up to date with #{current}"
    return nil
  end
  puts "NOTE: ruby #{ruby_version}.x has a newer release: #{newest}, Current Version: #{current}"
  return nil unless prompt_update?("Update ubi ruby from #{current} to #{newest}?", current, newest)
  return nil unless download_ubi_ruby(newest, releases[newest])
  # COPY *.tar.gz ships the whole directory but the build untars an exact
  # filename, so the Dockerfile and the tarball have to move together. The
  # negative lookahead keeps a 3.4.1 -> 3.4.2 bump from also rewriting a
  # "ruby-3.4.10" that happens to be in the file.
  content = File.read(dockerfile)
  File.write(dockerfile, content.gsub(/ruby-#{Regexp.escape(current)}(?!\d)/, "ruby-#{newest}"))
  puts "  Updated ruby-#{current} -> ruby-#{newest} in openc3-ruby/Dockerfile-ubi"
  newest
end

# Keep the Debian image's exact ruby:<RUBY_PATCH_VERSION>-slim-<release> tag on
# the same Ruby as Dockerfile-ubi. Docker Official Images can trail a Ruby
# release by a day or so, so a missing tag is reported and retried next audit.
def check_ruby_patch(client, root_dir: ROOT_DIR)
  current = ENV.fetch('RUBY_PATCH_VERSION', nil)
  return puts("ERROR: RUBY_PATCH_VERSION is not set in .env") if current.nil? || current.empty?
  ruby_version = ENV.fetch('RUBY_VERSION')
  release = ENV.fetch('DEBIAN_RELEASE')
  dockerfile = File.join(root_dir, 'openc3-ruby/Dockerfile-ubi')
  target = File.exist?(dockerfile) ? File.read(dockerfile)[/ruby-(\d+\.\d+\.\d+)\.tar\.gz/, 1] : nil
  if target.nil?
    puts "WARN: Could not read the ubi ruby version to compare RUBY_PATCH_VERSION against"
  elsif target != current
    if docker_tag_exists?(client, 'library/ruby', "#{target}-slim-#{release}")
      puts "NOTE: RUBY_PATCH_VERSION #{current} differs from ubi ruby #{target}"
      if prompt_update?("Update RUBY_PATCH_VERSION from #{current} to #{target}?", current, target)
        update_debian_files('RUBY_PATCH_VERSION', target, root_dir: root_dir)
        current = target
      end
    else
      puts "NOTE: ruby:#{target}-slim-#{release} is not on Docker Hub yet; RUBY_PATCH_VERSION stays #{current}. Rerun the audit later."
    end
  end
  return if current.start_with?("#{ruby_version}.")
  puts "ERROR: RUBY_PATCH_VERSION #{current} is not on the RUBY_VERSION #{ruby_version} line"
end

# index.txt is the canonical machine readable release list, one tab separated
# row per artifact: name, url, sha1, sha256, sha512. Returns only the .tar.gz
# rows on the pinned minor line, keyed by version.
def ruby_releases(client, ruby_version)
  resp = client.get('https://cache.ruby-lang.org/pub/ruby/index.txt')
  unless resp.status == 200
    puts "WARN: Could not read https://cache.ruby-lang.org/pub/ruby/index.txt"
    return nil
  end
  releases = {}
  resp.body.each_line do |line|
    name, url, _sha1, sha256, _sha512 = line.split("\t")
    next unless url.to_s.strip.end_with?('.tar.gz')
    version = name.to_s[/\Aruby-(\d+\.\d+\.\d+)\z/, 1]
    next if version.nil? || !version.start_with?("#{ruby_version}.")
    releases[version] = { url: url.strip, sha256: sha256.to_s.strip }
  end
  releases
end

# Fetch the Ruby source tarball into openc3-ruby/ and verify it against the
# sha256 from index.txt before it is allowed to replace the committed one. On
# any failure the partial download is removed and the existing tarball is left
# alone so the build still has a working source.
def download_ubi_ruby(version, release)
  ruby_dir = File.join(ROOT_DIR, 'openc3-ruby')
  path = File.join(ruby_dir, "ruby-#{version}.tar.gz")
  if release[:sha256].empty?
    puts "ERROR: index.txt has no sha256 for ruby-#{version}"
    return false
  end
  puts "  Downloading #{release[:url]}"
  # Argument form, not a command string: the URL comes out of the downloaded
  # index and this runs BEFORE the sha256 check below, so a compromised or
  # malformed index must not be able to reach a shell. Matches the argument
  # form used for the npm tarball download above.
  unless system('curl', '-fSL', release[:url], '-o', path)
    puts "ERROR: failed to download #{release[:url]}"
    FileUtils.rm_f(path)
    return false
  end
  actual = Digest::SHA256.file(path).hexdigest
  unless actual == release[:sha256]
    puts "ERROR: sha256 mismatch for ruby-#{version}.tar.gz"
    puts "  expected #{release[:sha256]}"
    puts "  actual   #{actual}"
    FileUtils.rm_f(path)
    return false
  end
  puts "  Verified sha256 #{actual}"
  # Only one ruby tarball can remain: COPY *.tar.gz would otherwise ship both
  # and leave the old vulnerable source in the build context.
  Dir.glob(File.join(ruby_dir, 'ruby-*.tar.gz')).each do |other|
    next if other == path
    FileUtils.rm_f(other)
    puts "  Removed #{File.basename(other)}"
  end
  # openc3-ruby/.gitignore ignores *.tar.gz, so the old tarball shows up as a
  # deletion while the new one is invisible to git status. Force-add it so the
  # replacement is staged alongside the deletion instead of silently dropped.
  if system('git', '-C', ROOT_DIR, 'add', '-f', path)
    puts "  Staged #{File.basename(path)} (git add -f)"
  else
    puts "  WARN: could not stage, run: git add -f openc3-ruby/#{File.basename(path)}"
  end
  true
end

OPENC3_RUBY_DIR = File.join(ROOT_DIR, 'openc3-ruby')
OPENC3_RUBY_DOCKERFILES = %w(Dockerfile Dockerfile-ubi).map { |f| File.join(OPENC3_RUBY_DIR, f) }

# Stage a vendored file replacement. openc3-ruby/.gitignore ignores *.tar.gz, so
# without -f the new file is invisible to git status and only the deletion of
# the old one shows up.
def stage_vendored_files(new_paths, old_paths)
  new_paths.each do |path|
    next if system('git', '-C', ROOT_DIR, 'add', '-f', '--', path)
    puts "  WARN: could not stage, run: git add -f #{path.sub(ROOT_DIR + '/', '')}"
  end
  old_paths.each do |path|
    system('git', '-C', ROOT_DIR, 'rm', '-q', '--cached', '--ignore-unmatch', '--', path)
  end
end

# rbspy is not packaged by Debian or UBI, so both Dockerfiles install the
# prebuilt release binary committed to openc3-ruby/ (the Debian image needs both
# arches for multi-arch builds). Both Dockerfiles pin it with ARG RBSPY_VERSION.
def check_rbspy(client)
  # Not get_docker_version: it stops reading at the first FROM, and this ARG is
  # declared inside the build stage.
  versions = OPENC3_RUBY_DOCKERFILES.select { |p| File.exist?(p) }.filter_map { |p| File.read(p)[/^ARG RBSPY_VERSION=(\S+)/, 1] }.uniq
  return puts("WARN: ARG RBSPY_VERSION not found in the openc3-ruby Dockerfiles") if versions.empty?
  puts "WARN: openc3-ruby Dockerfiles pin different rbspy versions: #{versions.join(', ')}" if versions.length > 1
  current = versions.first
  puts "Checking rbspy against version: #{current}"
  resp = client.get('https://api.github.com/repos/rbspy/rbspy/releases/latest')
  return puts("WARN: Could not read the latest rbspy release (HTTP #{resp.status})") unless resp.status == 200
  tag = JSON.parse(resp.body)['tag_name'].to_s
  latest = tag.delete_prefix('v')
  if Gem::Version.new(latest) <= Gem::Version.new(current)
    return nil if rbspy_binaries_present?(current)
    # Self-heal like versitygw: the ARG was bumped without fetching the binaries
    puts "rbspy #{current} binaries missing from openc3-ruby; downloading."
    tag = "v#{current}"
    latest = current
  else
    puts "NOTE: rbspy has a newer release: #{latest}, Current Version: #{current}"
    return nil unless prompt_update?("Update rbspy from #{current} to #{latest}?", current, latest)
  end
  return nil unless download_rbspy_binaries(client, tag, latest)
  OPENC3_RUBY_DOCKERFILES.each { |path| update_key_value(path, 'RBSPY_VERSION', latest) }
  latest
end

RBSPY_ARCHES = %w(x86_64 aarch64).freeze

def rbspy_path(arch, version)
  File.join(OPENC3_RUBY_DIR, "rbspy-#{arch}-unknown-linux-gnu-#{version}.tar.gz")
end

def rbspy_binaries_present?(version)
  RBSPY_ARCHES.all? { |arch| File.exist?(rbspy_path(arch, version)) }
end

# Download both rbspy release tarballs, verify each against the .sha256 file
# published with the release, and replace the old ones. On any failure the new
# downloads are removed and the existing binaries are left in place.
def download_rbspy_binaries(client, tag, version)
  new_paths = RBSPY_ARCHES.map { |arch| rbspy_path(arch, version) }
  RBSPY_ARCHES.zip(new_paths).each do |arch, path|
    asset = "rbspy-#{arch}-unknown-linux-gnu.tar.gz"
    url = "https://github.com/rbspy/rbspy/releases/download/#{tag}/#{asset}"
    sha_resp = client.get("#{url}.sha256")
    expected = sha_resp.status == 200 ? sha_resp.body.to_s.split.first.to_s.downcase : ''
    puts "  Downloading #{url}"
    ok = !expected.empty? && system('curl', '-fSL', url, '-o', path)
    actual = ok ? Digest::SHA256.file(path).hexdigest : nil
    if ok && actual == expected
      puts "  Verified sha256 #{actual}"
      next
    end
    puts(expected.empty? ? "ERROR: could not read #{url}.sha256" : "ERROR: failed to download or verify #{url}")
    new_paths.each { |p| FileUtils.rm_f(p) }
    return false
  end
  old_paths = Dir.glob(File.join(OPENC3_RUBY_DIR, 'rbspy-*-unknown-linux-gnu-*.tar.gz')) - new_paths
  old_paths.each do |path|
    FileUtils.rm_f(path)
    puts "  Removed #{File.basename(path)}"
  end
  stage_vendored_files(new_paths, old_paths)
  true
end

# Third-party sources committed to openc3-ruby/ so the images build without
# reaching GitHub: an air-gapped build only has the apt/dnf, gem and PyPI
# mirrors. UBI repos package none of these and Debian packages only some (the
# Debian Dockerfile uses apt for those), so they are built from source. Each
# Dockerfile references them by exact filename, which is all this check edits.
# A 40 hex digit "version" is a commit pinned because no release had a fix we
# needed. Those stay pinned until a release contains the commit.
VENDORED_SOURCES = [
  { name: 'htop', repo: 'htop-dev/htop' },             # UBI only
  { name: 'tini', repo: 'krallin/tini' },              # UBI only
  { name: 'libzmq', repo: 'zeromq/libzmq' },           # UBI only
  { name: 'libsocketcan', repo: 'linux-can/libsocketcan' },
  { name: 'libcsp', repo: 'libcsp/libcsp' },
].freeze

def check_vendored_sources(client, sources: VENDORED_SOURCES)
  sources.each { |source| check_vendored_source(client, **source) }
end

# Every distinct [version_or_sha, extension] the openc3-ruby Dockerfiles
# reference for `name`. More than one means the Dockerfiles disagree.
def vendored_source_refs(name)
  pattern = /\b#{Regexp.escape(name)}-([0-9a-f]{40}|\d+(?:\.\d+)+)\.(tar\.gz|zip)\b/
  OPENC3_RUBY_DOCKERFILES.select { |p| File.exist?(p) }.flat_map { |p| File.read(p).scan(pattern) }.uniq
end

# Newest release tag that looks like a plain version (v1.2.3 or 1.2.3). Uses
# tags rather than releases since libsocketcan only publishes tags.
def latest_github_version_tag(client, repo)
  resp = client.get("https://api.github.com/repos/#{repo}/tags?per_page=100")
  unless resp.status == 200
    puts "WARN: Could not read #{repo} tags (HTTP #{resp.status})"
    return nil
  end
  tags = JSON.parse(resp.body).map { |t| t['name'] }.grep(/\Av?\d+(?:\.\d+)+\z/)
  tags.max_by { |t| Gem::Version.new(t.delete_prefix('v')) }
end

def check_vendored_source(client, name:, repo:)
  refs = vendored_source_refs(name)
  return puts("WARN: no #{name} source referenced in the openc3-ruby Dockerfiles") if refs.empty?
  # An update rewrites one version's references but removes every other
  # archive, which would leave the other Dockerfile copying a deleted file.
  if refs.length > 1
    puts "ERROR: openc3-ruby Dockerfiles reference different #{name} sources (#{refs.map(&:first).join(', ')}). Make them match, then re-run."
    return nil
  end
  current, ext = refs.first
  unless File.exist?(File.join(OPENC3_RUBY_DIR, "#{name}-#{current}.#{ext}"))
    puts "ERROR: openc3-ruby/#{name}-#{current}.#{ext} is referenced by the Dockerfiles but missing"
  end
  puts "Checking #{name} against version: #{current}"
  tag = latest_github_version_tag(client, repo)
  return puts("WARN: no release tags found for #{repo}") if tag.nil?
  latest = tag.delete_prefix('v')

  if current.match?(/\A[0-9a-f]{40}\z/)
    # base...head: 'behind' means the pinned commit is an ancestor of the tag
    resp = client.get("https://api.github.com/repos/#{repo}/compare/#{tag}...#{current}")
    return puts("WARN: Could not compare #{name} #{current[0, 12]} to #{tag} (HTTP #{resp.status})") unless resp.status == 200
    compare = JSON.parse(resp.body)
    case compare['status']
    when 'ahead', 'identical'
      puts "#{name} pinned commit #{current[0, 12]} already includes the latest release #{tag} (#{compare['ahead_by']} commits past it)"
      return nil
    when 'behind'
      puts "NOTE: #{name} release #{tag} includes pinned commit #{current[0, 12]} plus #{compare['behind_by']} commits"
      return nil unless prompt_yes_no("Switch #{name} from commit #{current[0, 12]} to release #{latest}? (review the Dockerfile build patches)")
    else
      puts "NOTE: #{name} pinned commit #{current[0, 12]} is not in the history of release #{tag}. Review manually: https://github.com/#{repo}/compare/#{tag}...#{current}"
      return nil
    end
  else
    if Gem::Version.new(latest) <= Gem::Version.new(current)
      puts "#{name} is up to date with #{current}"
      return nil
    end
    puts "NOTE: #{name} has a newer release: #{latest}, Current Version: #{current}"
    return nil unless prompt_update?("Update #{name} from #{current} to #{latest}?", current, latest)
  end
  return nil unless download_vendored_source(name, repo, tag, latest, ext)

  # The archive name doubles as its extracted directory name in the Dockerfiles
  # (GitHub archives unpack to <repo>-<version>/), so one substitution moves
  # both. The lookahead keeps 3.4.1 from also matching 3.4.10.
  old_ref = /\b#{Regexp.escape("#{name}-#{current}")}(?!\.?\d)/
  OPENC3_RUBY_DOCKERFILES.each do |path|
    next unless File.exist?(path)
    content = File.read(path)
    updated = content.gsub(old_ref, "#{name}-#{latest}")
    next if updated == content
    File.write(path, updated)
    puts "  Updated #{name}-#{current} -> #{name}-#{latest} in #{path.sub(ROOT_DIR + '/', '')}"
  end
  latest
end

# GitHub's archive of the tag, saved under the same <name>-<version>.<ext>
# layout as the committed file in `dir`. GitHub publishes no checksum for these,
# so verify `sha256` when the project publishes one elsewhere, and always check
# that it unpacks to the directory the Dockerfiles cd into before replacing the
# old archive.
def download_vendored_source(name, repo, tag, version, ext, dir: OPENC3_RUBY_DIR, sha256: nil)
  path = File.join(dir, "#{name}-#{version}.#{ext}")
  url = "https://github.com/#{repo}/archive/refs/tags/#{tag}.#{ext}"
  puts "  Downloading #{url}"
  unless system('curl', '-fSL', url, '-o', path)
    puts "ERROR: failed to download #{url}"
    FileUtils.rm_f(path)
    return false
  end
  if sha256
    actual = Digest::SHA256.file(path).hexdigest
    unless actual == sha256
      puts "ERROR: sha256 mismatch for #{File.basename(path)}"
      puts "  expected #{sha256}"
      puts "  actual   #{actual}"
      FileUtils.rm_f(path)
      return false
    end
    puts "  Verified sha256 #{actual}"
  end
  list_cmd = ext == 'zip' ? ['unzip', '-Z1', path] : ['tar', '-tzf', path]
  listing, status = Open3.capture2(*list_cmd)
  top_dir = listing.lines.first.to_s.strip.chomp('/')
  unless status.success? && top_dir == "#{name}-#{version}"
    puts "ERROR: #{File.basename(path)} unpacks to '#{top_dir}', expected '#{name}-#{version}'"
    FileUtils.rm_f(path)
    return false
  end
  old_paths = Dir.glob(File.join(dir, "#{name}-*.{tar.gz,zip}")).reject do |p|
    p == path || !File.basename(p).match?(/\A#{Regexp.escape(name)}-([0-9a-f]{40}|\d+(?:\.\d+)+)\./)
  end
  old_paths.each do |p|
    FileUtils.rm_f(p)
    puts "  Removed #{File.basename(p)}"
  end
  stage_vendored_files([path], old_paths)
  true
end

# openc3-redis/Dockerfile builds on the valkey/valkey Docker Hub image, which
# check_container_version moves. The UBI image compiles Valkey from a source
# tarball committed to openc3-redis/ instead, so it only moves when this check
# moves it. Keep it on the Debian image's version so both get the same fixes.
def check_ubi_valkey(client)
  redis_dir = File.join(ROOT_DIR, 'openc3-redis')
  dockerfile = File.join(redis_dir, 'Dockerfile-ubi')
  return puts("WARN: openc3-redis/Dockerfile-ubi does not exist") unless File.exist?(dockerfile)
  # e.g. 9.1.3-trixie -> 9.1.3
  wanted = get_docker_version(File.join(redis_dir, 'Dockerfile'), arg: 'OPENC3_REDIS_VERSION').to_s[/\A\d+\.\d+\.\d+/]
  return puts("WARN: OPENC3_REDIS_VERSION not found in openc3-redis/Dockerfile") if wanted.nil?
  current = File.read(dockerfile)[/valkey-(\d+\.\d+\.\d+)\.tar\.gz/, 1]
  return puts("WARN: valkey-<version>.tar.gz not found in openc3-redis/Dockerfile-ubi") if current.nil?
  puts "Checking ubi valkey against version: #{current}"
  if current == wanted
    if File.exist?(File.join(redis_dir, "valkey-#{current}.tar.gz"))
      puts "ubi valkey is up to date with #{current}"
      return nil
    end
    puts "valkey-#{current}.tar.gz missing from openc3-redis; downloading."
  else
    puts "NOTE: openc3-redis/Dockerfile-ubi builds valkey #{current} but openc3-redis/Dockerfile uses #{wanted}"
    return nil unless prompt_update?("Update ubi valkey from #{current} to #{wanted}?", current, wanted)
  end
  sha256 = valkey_sha256(client, wanted)
  return nil if sha256.nil?
  return nil unless download_vendored_source('valkey', 'valkey-io/valkey', wanted, wanted, 'tar.gz', dir: redis_dir, sha256: sha256)
  # The version also appears in VALKEY_VERSION, the SBOM and a build message,
  # not only the tarball name. The lookarounds keep 9.1.1 from matching 9.1.10.
  content = File.read(dockerfile)
  updated = content.gsub(/(?<![\d.])#{Regexp.escape(current)}(?!\.?\d)/, wanted)
  if updated != content
    File.write(dockerfile, updated)
    puts "  Updated valkey #{current} -> #{wanted} in openc3-redis/Dockerfile-ubi"
  end
  wanted
end

# Valkey publishes the sha256 of each release's GitHub source archive in the
# valkey-hashes repo (the official valkey-container images verify against it).
def valkey_sha256(client, version)
  resp = client.get('https://raw.githubusercontent.com/valkey-io/valkey-hashes/main/README')
  sha256 = resp.status == 200 ? resp.body[/^hash valkey-#{Regexp.escape(version)}\.tar\.gz sha256 (\h{64})\s/, 1] : nil
  puts "ERROR: no sha256 for valkey-#{version}.tar.gz in valkey-io/valkey-hashes" if sha256.nil?
  sha256
end

# Both openc3-ruby Dockerfiles run `gem update --system <version>`, which also
# sets the Bundler the images run. The justfile's bundler_version must match it
# so `just lock-ruby` writes the same BUNDLED WITH into the Gemfile.locks.
def check_rubygems(client, ruby_version: ENV.fetch('RUBY_VERSION', nil))
  pattern = /gem update --system (\d+\.\d+\.\d+)/
  versions = OPENC3_RUBY_DOCKERFILES.select { |p| File.exist?(p) }.filter_map { |p| File.read(p)[pattern, 1] }.uniq
  return puts("WARN: 'gem update --system <version>' not found in the openc3-ruby Dockerfiles") if versions.empty?
  puts "WARN: openc3-ruby Dockerfiles run different rubygems versions: #{versions.join(', ')}" if versions.length > 1
  current = versions.first
  puts "Checking rubygems against version: #{current}"
  resp = client.get('https://rubygems.org/api/v1/versions/rubygems-update.json')
  return puts("WARN: Could not read rubygems-update versions (HTTP #{resp.status})") unless resp.status == 200
  # Skip releases that need a newer Ruby than the images run
  ruby = ruby_version && Gem::Version.new("#{ruby_version}.99")
  latest = JSON.parse(resp.body).reject { |v| v['prerelease'] }.select do |v|
    ruby.nil? || Gem::Requirement.new(*Array(v['ruby_version'] || '>= 0').flat_map { |r| r.split(',') }).satisfied_by?(ruby)
  end.map { |v| v['number'] }.max_by { |v| Gem::Version.new(v) }
  if latest.nil? || Gem::Version.new(latest) <= Gem::Version.new(current)
    puts "rubygems is up to date with #{current}"
    return nil
  end
  puts "NOTE: rubygems has a newer release: #{latest}, Current Version: #{current}"
  return nil unless prompt_update?("Update rubygems from #{current} to #{latest}?", current, latest)
  OPENC3_RUBY_DOCKERFILES.each do |path|
    next unless File.exist?(path)
    content = File.read(path)
    updated = content.gsub("gem update --system #{current}", "gem update --system #{latest}")
    next if updated == content
    File.write(path, updated)
    puts "  Updated gem update --system #{latest} in #{path.sub(ROOT_DIR + '/', '')}"
  end
  # RubyGems 3.x shipped Bundler 2.x with the same minor and patch, 4.x onward match
  major, minor, patch = latest.split('.')
  bundler = major == '3' ? "2.#{minor}.#{patch}" : latest
  justfile = File.join(ROOT_DIR, 'justfile')
  if File.exist?(justfile)
    content = File.read(justfile)
    updated = content.sub(/^bundler_version := "[^"]*"/, %(bundler_version := "#{bundler}"))
                     .gsub(/(?<![\d.])#{Regexp.escape(current)}(?!\.?\d)/, latest)
    if updated != content
      File.write(justfile, updated)
      puts "  Updated bundler_version := \"#{bundler}\" in justfile"
    end
  end
  puts "  NOTE: run `just lock-ruby` so the Gemfile.lock BUNDLED WITH matches Bundler #{bundler}"
  latest
end

CACERT_BASE_URL = 'https://curl.se/ca'
# Service directories whose Dockerfiles COPY their own cacert.pem. Must match
# the copies made by scripts/linux/openc3_setup.sh and build_multi_arch.sh.
CACERT_COPY_DIRS = %w(openc3-ruby openc3-redis openc3-traefik openc3-buckets openc3-tsdb)

# cacert.pem is the Mozilla CA bundle published by curl. curl versions each
# conversion by date (cacert-YYYY-MM-DD.pem) and publishes a sha256 alongside
# it, so identify our copy by hashing it against those published sums rather
# than trusting the "as of" date in the file header.
def check_cacert(client, path: File.join(ROOT_DIR, 'cacert.pem'), copy_dirs: CACERT_COPY_DIRS.map { |d| File.join(ROOT_DIR, d) })
  new_version = check_root_cacert(client, path)
  sync_cacert_copies(path, copy_dirs)
  new_version
end

# Copy the root cacert.pem into each service directory that differs. Runs even
# when the root file is current so stale copies left by an earlier setup are fixed.
def sync_cacert_copies(path, copy_dirs)
  return unless File.exist?(path)
  sha256 = Digest::SHA256.file(path).hexdigest
  copy_dirs.each do |dir|
    next puts("WARN: #{dir} does not exist") unless File.directory?(dir)
    dest = File.join(dir, 'cacert.pem')
    next if File.exist?(dest) && Digest::SHA256.file(dest).hexdigest == sha256
    FileUtils.cp(path, dest)
    puts "  Copied cacert.pem to #{dest.sub(ROOT_DIR + '/', '')}"
  end
end

def check_root_cacert(client, path)
  resp = client.get('https://curl.se/docs/caextract.html')
  unless resp.status == 200
    puts "WARN: Could not read https://curl.se/docs/caextract.html"
    return nil
  end
  versions = resp.body.scan(%r{/ca/cacert-(\d{4}-\d{2}-\d{2})\.pem\b}).flatten.uniq.sort.reverse
  if versions.empty?
    puts "WARN: no cacert-YYYY-MM-DD.pem versions found in caextract.html"
    return nil
  end
  latest = versions.first
  latest_sha256 = cacert_sha256(client, latest)
  return nil if latest_sha256.nil?

  local_sha256 = File.exist?(path) ? Digest::SHA256.file(path).hexdigest : nil
  if local_sha256 == latest_sha256
    puts "cacert.pem is up to date with #{latest}"
    return nil
  end

  # Only walk the older releases when we're behind, to report what we have.
  current = if local_sha256.nil?
    'missing'
  else
    versions.drop(1).find { |v| cacert_sha256(client, v) == local_sha256 } || 'unknown (sha256 matches no curl release)'
  end
  puts "NOTE: cacert.pem has a newer release: #{latest}, Current Version: #{current}"
  return nil unless prompt_yes_no("Update cacert.pem from #{current} to #{latest}?")
  download_cacert(client, latest, latest_sha256, path) ? latest : nil
end

def cacert_sha256(client, version)
  url = "#{CACERT_BASE_URL}/cacert-#{version}.pem.sha256"
  resp = client.get(url)
  sha256 = resp.body.to_s[/\A\h{64}\b/] if resp.status == 200
  puts "WARN: Could not read sha256 from #{url}" if sha256.nil?
  sha256
end

# Download the dated (immutable) file rather than the floating cacert.pem so the
# bytes we verify are the ones the sha256 was published for. The existing file
# is only replaced after the sha256 matches.
def download_cacert(client, version, sha256, path)
  url = "#{CACERT_BASE_URL}/cacert-#{version}.pem"
  puts "  Downloading #{url}"
  resp = client.get(url)
  unless resp.status == 200
    puts "ERROR: failed to download #{url} (HTTP #{resp.status})"
    return false
  end
  actual = Digest::SHA256.hexdigest(resp.body)
  unless actual == sha256
    puts "ERROR: sha256 mismatch for cacert-#{version}.pem"
    puts "  expected #{sha256}"
    puts "  actual   #{actual}"
    return false
  end
  File.binwrite(path, resp.body)
  puts "  Verified sha256 #{actual}"
  puts "  Updated cacert.pem to #{version}"
  true
end

# Sync the traefik/versitygw versions referenced from the build scripts with
# whatever the canonical Dockerfile says (used as a safety check after the
# per-image prompts above run, in case the user previously edited only one).
def check_build_files(versitygw_version, traefik_version)
  build_multi = File.join(ROOT_DIR, 'scripts/release/build_multi_arch.sh')
  build_ubi = File.join(ROOT_DIR, 'scripts/linux/openc3_build_ubi.sh')
  [[build_multi, 'OPENC3_VERSITYGW_VERSION', versitygw_version, 'build_multi_arch.sh', 'openc3-buckets Dockerfile'],
   [build_multi, 'OPENC3_TRAEFIK_RELEASE',  traefik_version,  'build_multi_arch.sh', 'traefik Dockerfile'],
   [build_ubi,   'OPENC3_VERSITYGW_VERSION', versitygw_version, 'openc3_build_ubi.sh', 'openc3-buckets Dockerfile'],
   [build_ubi,   'OPENC3_TRAEFIK_RELEASE',  traefik_version,  'openc3_build_ubi.sh', 'traefik Dockerfile']].each do |path, key, target, short, source|
    next unless File.exist?(path)
    content = File.read(path)
    content.each_line do |line|
      m = line.match(/\b#{Regexp.escape(key)}=(\S+)/)
      next unless m
      current = m[1]
      next if current.start_with?('$') # skip shell variable references
      current = current.chomp('\\').strip
      next if current.empty? || current == target
      if prompt_yes_no("#{short}: #{key} is #{current} but #{source} is #{target}. Sync?")
        update_key_value(path, key, target)
      end
      break
    end
  end
end

# Returns an array of candidate upgrade versions from highest to lowest tier
# (major → minor → patch), each preserving any leading "v" prefix and trailing
# suffix (e.g. "-alpine"). Empty array if up to date or current is missing.
def validate_versions(versions, version, name)
  unless versions.include?(version)
    puts "ERROR: Could not find #{name} image: #{version}"
    return []
  end

  parts = version.match(/^(v?)(\d+)\.(\d+)\.(\d+)(.*)$/)
  unless parts
    puts "#{name} is up to date with #{version}"
    return []
  end
  prefix, major, minor, patch, suffix = parts.captures

  major_candidate = nil
  ["#{major.to_i + 1}.1.0", "#{major.to_i + 1}.0.1", "#{major.to_i + 1}.0.0"].each do |v|
    full = "#{prefix}#{v}#{suffix}"
    if versions.include?(full)
      major_candidate = full
      break
    end
  end

  minor_candidate = nil
  ["#{major}.#{minor.to_i + 1}.1", "#{major}.#{minor.to_i + 1}.0"].each do |v|
    full = "#{prefix}#{v}#{suffix}"
    if versions.include?(full)
      minor_candidate = full
      break
    end
  end

  # Offer the newest patch on the current minor line, not just patch + 1, so a
  # release that skipped an audit cycle doesn't need several runs to catch up.
  patch_re = /\A#{Regexp.escape(prefix)}#{major}\.#{minor}\.(\d+)#{Regexp.escape(suffix)}\z/
  newest_patch = versions.filter_map { |v| v[patch_re, 1]&.to_i }.select { |p| p > patch.to_i }.max
  patch_candidate = newest_patch ? "#{prefix}#{major}.#{minor}.#{newest_patch}#{suffix}" : nil

  candidates = [major_candidate, minor_candidate, patch_candidate].compact
  if candidates.empty?
    puts "#{name} is up to date with #{version}"
    return []
  end

  puts "NOTE: #{name} has a new major version: #{major_candidate}, Current Version: #{version}" if major_candidate
  puts "NOTE: #{name} has a new minor version: #{minor_candidate}, Current Version: #{version}" if minor_candidate
  puts "NOTE: #{name} has a new patch version: #{patch_candidate}, Current Version: #{version}" if patch_candidate

  candidates
end

# Walk candidate upgrades from highest to lowest tier, prompting per candidate.
# Returns the first version the user accepts, or nil if all are declined / list
# is empty.
def prompt_for_upgrade(name, current, candidates)
  candidates.each do |new_version|
    return new_version if prompt_update?("Update #{name} from #{current} to #{new_version}?", current, new_version)
  end
  nil
end

def check_grafana(client, containers, dockerfile_path: nil, build_files: [])
  container = containers.select { |val| val[:name].include?('grafana') }[0]
  version = container[:base_image].split(':')[-1]
  # grafana/grafana is the OSS build and is the actively tagged repo. Do NOT
  # switch this to grafana/grafana-oss: that repo stopped publishing tags after
  # 13.0.2 (2026-06), so it no longer shares version tags with grafana/grafana.
  versions = docker_hub_candidate_tags(client, 'grafana/grafana', version)
  candidates = validate_versions(versions, version, 'grafana')
  new_version = prompt_for_upgrade('grafana', version, candidates)
  return nil unless new_version
  if dockerfile_path && File.exist?(dockerfile_path)
    update_key_value(dockerfile_path, 'GRAFANA_VERSION', new_version)
  end
  build_files.each do |path|
    update_key_value(path, 'GRAFANA_VERSION', new_version)
  end
  new_version
end

def check_keycloak(client, containers, dockerfile_path: nil)
  container = containers.select { |val| val[:name].include?('keycloak') }[0]
  version = container[:base_image].split(':')[-1]
  versions = []
  # They only give us a partial list and then a Link in the header to request the rest
  url_root = 'https://quay.io'
  url = '/v2/keycloak/keycloak/tags/list'
  while true
    resp = client.get("#{url_root}#{url}")
    versions.concat(JSON.parse(resp.body)['tags'])
    if resp.headers["link"]
      url = resp.headers["link"].split(';')[0][1..-2]
    else
      break
    end
  end
  candidates = validate_versions(versions, version, 'keycloak')
  new_version = prompt_for_upgrade('keycloak', version, candidates)
  return nil unless new_version
  if dockerfile_path && File.exist?(dockerfile_path)
    update_key_value(dockerfile_path, 'OPENC3_KEYCLOAK_VERSION', new_version)
  end
  new_version
end

# Returns true if `tag` is an exact tag on the Docker Hub repository `repo`.
# Uses the `?name=` substring filter so we don't have to paginate through
# thousands of tags. The filter is substring-only, so we still verify an exact
# name match against each returned result.
def docker_tag_exists?(client, repo, tag)
  resp = client.get("https://registry.hub.docker.com/v2/repositories/#{repo}/tags?name=#{tag}&page_size=100")
  return false unless resp.status == 200
  data =
    begin
      JSON.parse(resp.body)
    rescue JSON::ParserError
      { 'results' => [] }
    end
  Array(data['results']).any? { |r| r['name'] == tag }
end

# Build the candidate set validate_versions cares about and ask Docker Hub
# whether each one exists, instead of fetching the full tag list (which is
# capped at 100 per page and contains thousands of variant tags).
def docker_hub_candidate_tags(client, repo, version)
  parts = version.match(/^(v?)(\d+)\.(\d+)\.(\d+)(.*)$/)
  return [] unless parts
  prefix, major, minor, patch, suffix = parts.captures
  candidates = [
    version,
    "#{prefix}#{major.to_i + 1}.1.0#{suffix}",
    "#{prefix}#{major.to_i + 1}.0.1#{suffix}",
    "#{prefix}#{major.to_i + 1}.0.0#{suffix}",
    "#{prefix}#{major}.#{minor.to_i + 1}.1#{suffix}",
    "#{prefix}#{major}.#{minor.to_i + 1}.0#{suffix}",
    "#{prefix}#{major}.#{minor}.#{patch.to_i + 1}#{suffix}",
  ]
  candidates.uniq.select { |c| docker_tag_exists?(client, repo, c) }
end

# The UBI images pull their bases from Ironbank, which lags Docker Hub and pins
# its own tags in the UBI Dockerfiles, build scripts and .env.
def ironbank_tag_exists?(repo, tag)
  # Ironbank's tag list APIs require authentication but manifests can be pulled
  # anonymously, so probe each candidate tag with docker
  _out, _err, status = Open3.capture3('docker', 'manifest', 'inspect', "registry1.dso.mil/ironbank/#{repo}:#{tag}")
  status.success?
end

# Walk each version component upward from most to least significant, e.g.
# 13.2.1 tries 13.3.0 / 13.3.1 then 13.2.2, 13.2.3, ... and returns the newest
# tag that exists. Major versions are skipped unless allow_major since a new
# major is often a different image (ubi10) or needs a migration (postgres).
def newest_ironbank_tag(repo, current, allow_major: false)
  newest = version_parts(current)
  return current if newest.empty?
  (allow_major ? 0 : 1).upto(newest.length - 1) do |i|
    loop do
      trailing = newest.length - i - 1
      tries =
        if trailing.zero?
          # Ironbank doesn't publish every patch (13.2.1 -> 13.2.3) so step over gaps
          (1..3).map { |step| newest[0...i] + [newest[i] + step] }
        else
          # A new minor can skip .0 so also try .1
          base = newest[0...i] + [newest[i] + 1]
          [base + [0] * trailing, base + [0] * (trailing - 1) + [1]]
        end
      found = tries.find { |candidate| ironbank_tag_exists?(repo, candidate.join('.')) }
      break unless found
      newest = found
    end
  end
  newest.join('.')
end

# Replace KEY=current with KEY=new_version. Only exact matches are replaced so
# lines like GRAFANA_VERSION='' or OPENC3_TAG=${OPENC3_TAG} are left alone.
def update_ironbank_version(path, key, current, new_version)
  content = File.read(path)
  new_content = content.gsub(/\b#{Regexp.escape(key)}=#{Regexp.escape(current)}(?![\w.])/, "#{key}=#{new_version}")
  if content == new_content
    puts "WARN: #{key}=#{current} not found in #{path.sub(Dir.pwd + '/', '')}"
  else
    File.write(path, new_content)
    puts "  Updated #{key}=#{new_version} in #{path.sub(Dir.pwd + '/', '')}"
  end
end

def ironbank_current_version(key, path)
  File.read(path)[/\b#{Regexp.escape(key)}=(\d[\w.]*)/, 1]
end

# Check the Ironbank image `repo` for a newer tag than KEY in files[0] and
# prompt to update KEY in every file. Returns the resulting version, or nil if
# the check was skipped.
def check_ironbank(name, repo, key, files, allow_major: false)
  current = ironbank_current_version(key, files[0])
  return puts("WARN: #{key} not found in #{files[0].sub(Dir.pwd + '/', '')}") unless current
  puts "Checking #{name} against version: #{current}"
  unless ironbank_tag_exists?(repo, current)
    return puts("WARN: Could not find registry1.dso.mil/ironbank/#{repo}:#{current}, skipping #{name}")
  end
  newest = newest_ironbank_tag(repo, current, allow_major: allow_major)
  if newest == current
    puts "#{name} is up to date with #{current}"
    return current
  end
  puts "NOTE: #{name} has a new version: #{newest}, Current Version: #{current}"
  return current unless prompt_update?("Update #{name} from #{current} to #{newest}?", current, newest)
  files.each { |path| update_ironbank_version(path, key, current, newest) }
  newest
end

def check_container_version(client, containers, image_name)
  container = containers.select { |val| val[:name].include?(image_name) }[0]
  name, version = container[:base_image].split(':')
  repo =
    case image_name
    when 'traefik' then 'library/traefik'
    when 'redis' then 'valkey/valkey'
    else raise "Unsupported image_name: #{image_name}"
    end
  versions = docker_hub_candidate_tags(client, repo, version)
  candidates = validate_versions(versions, version, name)
  new_version = prompt_for_upgrade(name, version, candidates)
  return nil unless new_version
  case image_name
  when 'traefik'
    update_key_value(File.join(ROOT_DIR, 'openc3-traefik/Dockerfile'), 'OPENC3_TRAEFIK_RELEASE', new_version)
    update_key_value(File.join(ROOT_DIR, 'scripts/release/build_multi_arch.sh'), 'OPENC3_TRAEFIK_RELEASE', new_version)
    update_key_value(File.join(ROOT_DIR, 'scripts/linux/openc3_build_ubi.sh'), 'OPENC3_TRAEFIK_RELEASE', new_version)
  when 'redis'
    update_key_value(File.join(ROOT_DIR, 'openc3-redis/Dockerfile'), 'OPENC3_REDIS_VERSION', new_version)
  else
    raise "Unsupported image_name: #{image_name}"
  end
  new_version
end

def check_anycable(client, container_names)
  # Both API images install the same binary from openc3-anycable/, so report
  # what each built image has, but audit the checked-in binary: that is what the
  # next build ships, and it's what an earlier accepted update rewrote. Auditing
  # the images instead re-offers the same update until they are rebuilt.
  versions = container_names.map do |name|
    [name, `docker run --rm #{name} /usr/bin/anycable-go --version`.strip]
  end
  versions.each { |name, version| puts "Raw anycable-go version (#{name}): #{version}" }
  # Audit both checked-in binaries, not just the host's arch: a failed or partial
  # update can leave them at different versions. They are static linux binaries,
  # so run each in busybox under its own --platform (Docker Desktop emulates the
  # foreign arch; a plain Linux Docker Engine needs qemu binfmt for it).
  anycable_dir = File.join(ROOT_DIR, 'openc3-anycable')
  local = %w[amd64 arm64].to_h do |arch|
    out, _stderr, status = Open3.capture3('docker', 'run', '--rm', '--platform', "linux/#{arch}",
                                          '-v', "#{anycable_dir}:/anycable:ro",
                                          '--entrypoint', "/anycable/anycable-go-linux-#{arch}",
                                          'busybox:1.37', '--version')
    [arch, status.success? && !out.strip.empty? ? out.strip.lines.last.strip : nil]
  end
  local.each { |arch, raw| puts "Raw anycable-go version (openc3-anycable/ #{arch}): #{raw || 'FAILED to run'}" }
  readable = local.values.compact
  if readable.empty?
    puts "ERROR: could not run either openc3-anycable/ binary; skipping anycable-go audit"
    return nil
  end
  parse_version = ->(raw) { raw.split('version:')[-1].split('-')[0].strip }
  if readable.length != local.length || readable.uniq.length != 1
    # Audit against the oldest binary so any newer release is offered, and
    # accepting it rewrites both. If the failure is the foreign arch not running
    # at all, check qemu/binfmt before trusting this.
    puts "ERROR: openc3-anycable/ binaries are not the same version; auditing against the oldest"
  end
  anycable = readable.min_by { |raw| Gem::Version.new(parse_version.(raw)) }
  if (versions.map(&:last) - [anycable]).any?
    puts "WARNING: built images don't match openc3-anycable/; rebuild them to pick up the binaries"
  end
  any_cable_version = parse_version.(anycable)
  # A fourth version component means this is one of our own anycable-go builds,
  # never an upstream release: every anycable/anycable release back to v0.5.0 is
  # three-part. 1.6.16.1 is built from anycable/anycable#334 while that PR is
  # unmerged. Audit such a build against the release it was cut from.
  #
  # Without this the pin is simply invisible to the audit: validate_versions
  # returns [] for a current version missing from the tag list, so it reports
  # the intentional pin as a missing image AND never offers an upgrade - not
  # even once a later release lands, because the check that bails is on the
  # CURRENT version. Its candidate regex would also read ".1" as the suffix and
  # carry it into every candidate (v1.6.17.1 and friends, which do not exist).
  audit_version = any_cable_version.sub(/\A(\d+\.\d+\.\d+)\.\d+\z/, '\\1')
  if audit_version != any_cable_version
    puts "  anycable-go #{any_cable_version} is a custom OpenC3 build; auditing against v#{audit_version}"
  end
  # The anycable-go binaries ship as release assets on the anycable/anycable repo
  # (the anycable-go repo's own tags lag behind).
  resp = client.get('https://api.github.com/repos/anycable/anycable/releases?per_page=30').body
  releases = JSON.parse(resp)
  versions = releases.map { |r| r['tag_name'] }.compact.reject { |v| v.include?('-') }
  candidates = validate_versions(versions, "v#{audit_version}", 'anycable-go')
  new_version = prompt_for_upgrade('anycable-go (will download binaries)', "v#{any_cable_version}", candidates)
  return nil unless new_version
  ver = new_version.sub(/^v/, '')
  amd_url = "https://github.com/anycable/anycable/releases/download/v#{ver}/anycable-go-linux-amd64"
  arm_url = "https://github.com/anycable/anycable/releases/download/v#{ver}/anycable-go-linux-arm64"
  amd_path = File.join(ROOT_DIR, 'openc3-anycable/anycable-go-linux-amd64')
  arm_path = File.join(ROOT_DIR, 'openc3-anycable/anycable-go-linux-arm64')
  system("curl -fSL #{amd_url} -o #{amd_path}") || (puts("ERROR: failed to download #{amd_url}"); return nil)
  system("curl -fSL #{arm_url} -o #{arm_path}") || (puts("ERROR: failed to download #{arm_url}"); return nil)
  if File.size(amd_path) < 1_000_000 || File.size(arm_path) < 1_000_000
    puts "ERROR: downloaded anycable-go binaries look invalid (check release URL)"
  else
    puts "  Updated anycable-go binaries to #{new_version}"
  end
  new_version
end

# Packages whose only vendored browser artifact is a stylesheet in public/css
# rather than a script in public/js. The key is the package.json name (scoped
# names included), the value is the basename used on disk and in index.html.
CSS_ONLY_PKGS = {
  '@astrouxds/astro-web-components' => 'astro-web-components',
}

# The basename a package is vendored under in public/js or public/css (dir).
# vue and vuetify don't ship the build we want under their own name, and the
# css-only packages drop their npm scope. The ES module builds of the import
# map packages carry .esm in the name because COSMOS 7 vendored their SystemJS
# builds as <package>-<version>.min.js: reusing that URL would let a browser
# cache hand the old System.register file to es-module-shims. Every place that
# has to build or match a vendored filename goes through here so index.html,
# importmap.json and the downloader can't disagree about what the file is called.
def tool_base_asset_name(package, dir = 'js')
  case package
  when 'vue'
    'vue.runtime.esm-browser.prod'
  when 'vuetify'
    dir == 'css' ? 'vuetify-labs' : 'vuetify-labs.esm'
  when 'single-spa', 'pinia', 'vue-router'
    "#{package}.esm"
  else
    CSS_ONLY_PKGS[package] || package
  end
end

# The runtimes tool-base serves (viteRuntimePlugin.mjs, read here) and where it
# vendors their packages: vuetify in public/js/runtime/<runtime>/, and vue,
# vue-router and pinia, which the runtimes of one vue major share, in
# public/js/runtime/vue<major>/. Plugins built against a runtime keep loading
# it, so it only takes backwards compatible updates. A major version of any of
# these packages needs a new runtime, and the old one moves to OLD_RUNTIMES.
# Runtimes are named vue<major>-vuetify<major>-v<n>: a vue or vuetify major
# starts a new name at v1, a vue-router or pinia major increments n.
RUNTIME_PLUGIN = File.read(File.join(ROOT_DIR, 'openc3-cosmos-init', 'plugins', 'packages', 'openc3-js-common', 'viteRuntimePlugin.mjs'))
TOOL_BASE_RUNTIME = RUNTIME_PLUGIN[/^export const RUNTIME = '([^']+)'/, 1] or raise('RUNTIME not found in viteRuntimePlugin.mjs')
# { older runtime => its version of @openc3/vue-common }
TOOL_BASE_OLD_RUNTIMES = RUNTIME_PLUGIN[/^export const OLD_RUNTIMES = \{(.*?)^\}/m, 1].to_s.scan(/'([^']+)':\s*'([^']+)'/).to_h
TOOL_BASE_RUNTIME_PKGS = %w(vue vuetify vue-router pinia)

# The folder under public/ a package's file is vendored into
def tool_base_asset_dir(package, dir = 'js', runtime: TOOL_BASE_RUNTIME)
  return "js/runtime/#{runtime}" if package == 'vuetify'
  return 'css' if dir == 'css' || CSS_ONLY_PKGS[package]
  return "js/runtime/#{runtime.split('-')[0]}" if TOOL_BASE_RUNTIME_PKGS.include?(package)

  'js'
end

# Vendor a runtime's vuetify, replacing the version that's there
def download_vuetify(version, runtime: TOOL_BASE_RUNTIME)
  dir = "public/#{tool_base_asset_dir('vuetify', runtime: runtime)}"
  # vuetify only publishes the labs ES module unminified. jsDelivr serves a
  # minified copy of any file when .min.js is requested.
  files = {
    "#{tool_base_asset_name('vuetify', 'css')}-#{version}.min.css" => 'vuetify-labs.min.css',
    "#{tool_base_asset_name('vuetify')}-#{version}.min.js" => 'vuetify-labs.esm.min.js',
  }
  files.each do |name, source|
    outfile = File.join(dir, name)
    system('curl', "https://cdn.jsdelivr.net/npm/vuetify@#{version}/dist/#{source}", '--output', outfile)
    validate_outfile(outfile, 'vuetify', version)
  end
  FileUtils.rm_f(Dir["#{dir}/vuetify-*"].reject { |file| files.key?(File.basename(file)) })
end

# Offer each older runtime the updates within its vuetify's major. Its
# vue-common package pins the version that tool-base vendors.
def check_old_runtimes(path, client, runtimes: TOOL_BASE_OLD_RUNTIMES)
  Dir.chdir(path) do
    runtimes.each do |runtime, common|
      package_json = File.join('..', common.sub('@openc3/', 'openc3-'), 'package.json')
      body = File.read(package_json)
      pinned = JSON.parse(body).values_at('dependencies', 'devDependencies').compact.filter_map { |deps| deps['vuetify'] }.first
      raise "#{package_json} has no vuetify version" unless pinned

      version = pinned
      npm_upgrade_candidates(client, 'vuetify', pinned).each do |candidate|
        next if candidate == pinned || major_version_change?(pinned, candidate)
        next unless prompt_update?("Update vuetify in #{runtime} from #{pinned} to #{candidate}?", pinned, candidate)

        version = candidate
        break
      end
      if version != pinned
        File.write(package_json, bump_pnpm_dep(body, 'vuetify', version))
        system('pnpm install')
      end
      folder = tool_base_asset_dir('vuetify', runtime: runtime)
      file = "#{tool_base_asset_name('vuetify')}-#{version}.min.js"
      download_vuetify(version, runtime: runtime) unless File.exist?("public/#{folder}/#{file}")
      importmap = JSON.parse(File.read('public/js/importmap.json'))
      importmap['scopes']["/js/runtime/#{runtime}/"]['vuetify'] = "/#{folder}/#{file}"
      File.write('public/js/importmap.json', JSON.pretty_generate(importmap) + "\n")
    end
    verify_tool_base_refs
  end
end

def check_tool_base(path, base_pkgs, force: false)
  Dir.chdir(path) do
    # List the remote tags and sort reverse order (latest on top)
    # Pipe to sed to get the second line because the output looks like:
    #   6b7bfd3c201c1185129e819e02dc2505dbb82994	refs/tags/v7.0.96^{}
    #   fd525f20da2351e5aa0f02f0640036ca7bd52f19	refs/tags/v7.0.96
    # Then get the second column which is the tag
    md = `git ls-remote --tags --sort=-v:refname https://github.com/Templarian/MaterialDesign-Webfont.git | sed -n 2p | awk '{print $2}'`
    # Process refs/tags/v7.0.96 into 7.0.96
    latest = md.split('/')[-1].strip[1..-1]
    existing = Dir['public/css/materialdesignicons-*'][-1]
    existing_version = existing.to_s[/(\d+\.\d+\.\d+)/, 1]
    if !existing.include?(latest) && prompt_update?("Update MaterialDesignIcons from #{existing} to #{latest}?", existing_version, latest)
      puts "Existing MaterialDesignIcons: #{existing}, doesn't match latest: #{latest}. Upgrading..."
      `curl https://cdnjs.cloudflare.com/ajax/libs/MaterialDesign-Webfont/#{latest}/css/materialdesignicons.min.css --output public/css/materialdesignicons-#{latest}.min.css`
      `curl https://cdnjs.cloudflare.com/ajax/libs/MaterialDesign-Webfont/#{latest}/css/materialdesignicons.css.map --output public/css/materialdesignicons.css.map`
      `curl https://cdnjs.cloudflare.com/ajax/libs/MaterialDesign-Webfont/#{latest}/fonts/materialdesignicons-webfont.eot --output public/fonts/materialdesignicons-webfont.eot`
      `curl https://cdnjs.cloudflare.com/ajax/libs/MaterialDesign-Webfont/#{latest}/fonts/materialdesignicons-webfont.ttf --output public/fonts/materialdesignicons-webfont.ttf`
      `curl https://cdnjs.cloudflare.com/ajax/libs/MaterialDesign-Webfont/#{latest}/fonts/materialdesignicons-webfont.woff --output public/fonts/materialdesignicons-webfont.woff`
      `curl https://cdnjs.cloudflare.com/ajax/libs/MaterialDesign-Webfont/#{latest}/fonts/materialdesignicons-webfont.woff2 --output public/fonts/materialdesignicons-webfont.woff2`
      FileUtils.rm(existing)

      # Now update the index.html references to materialdesignicons. Both core
      # and enterprise have exactly one, at public/index.html relative to the
      # tool-base this was called with.
      html = File.read("public/index.html")
      html.gsub!(/materialdesignicons-.+\.min\.css/, "materialdesignicons-#{latest}.min.css")
      # Stop at the closing quote: `.+` is greedy to end of line and ate it,
      # leaving an unterminated href attribute.
      html.gsub!(/woff2\?v=[^"]+/, "woff2?v=#{latest}")
      File.open("public/index.html", 'w') {|file| file.puts html }
    end

    # Ensure various js files match their package.json versions
    # This Hash syntax turns an array into a hash with the array values as keys
    packages = Hash[base_pkgs.each_with_object(nil).to_a]
    packages.keys.each do |package|
      File.open('package.json') do |file|
        file.each do |line|
          if line.include?("\"#{package}\":")
            packages[package] = line.split(':')[-1].strip.split('"')[1]
          end
        end
      end
    end
    packages.each do |package, latest|
      # vue and vuetify are special cases due to the package names
      alt_package = tool_base_asset_name(package)
      dir = tool_base_asset_dir(package)
      # Ensure we're only matching package names followed by numbers
      # This prevents vue- from matching vue-router-
      existing = Dir["public/#{dir}/#{alt_package}-[0-9]*"][0]
      if !latest
        puts "ERROR: Could not find latest version for #{package} in #{Dir.pwd}/package.json"
        next
      end
      if !existing && !force
        puts "ERROR: Could not find existing package #{alt_package} in #{Dir.pwd}/public/#{dir} (use FORCE=1 to download it fresh)"
        next
      end
      existing_version = existing.to_s[/(\d+\.\d+\.\d+)/, 1]
      if TOOL_BASE_RUNTIME_PKGS.include?(package) && major_version_change?(existing_version, latest)
        puts "ERROR: #{package} #{existing_version} => #{latest} is a major update, which breaks the plugins built against runtime #{TOOL_BASE_RUNTIME}. Add a new runtime instead (see TOOL_BASE_RUNTIME)."
        next
      end
      version_matches = existing && existing.include?(latest)
      from_label = existing || 'none'
      prompt = version_matches ? "Re-download #{package} (#{alt_package}) #{latest}?" : "Update #{package} (#{alt_package}) from #{from_label} to #{latest}?"
      if (force || !version_matches) && prompt_update?(prompt, existing_version || latest, latest)
        puts "Updating #{package} to #{latest} (existing: #{from_label})..."
        # Handle nuances in individual packages
        # Search here to get the URLs: https://cdnjs.com/
        # The shared dependencies in public/js/importmap.json are loaded as ES
        # modules through es-module-shims, so each one has to be the browser
        # ES module build: self-contained except for bare imports of the other
        # shared dependencies ('vue'), which the import map resolves.
        case package
        when 'vue'
          # Runtime-only (no template compiler) production ES module build
          outfile = "public/#{dir}/#{alt_package}-#{latest}.min.js"
          `curl https://cdn.jsdelivr.net/npm/#{package}@#{latest}/dist/#{package}.runtime.esm-browser.prod.js --output #{outfile}`
          validate_outfile(outfile, package, latest)
        when 'single-spa'
          outfile = "public/js/#{alt_package}-#{latest}.min.js"
          `curl https://cdn.jsdelivr.net/npm/#{package}@#{latest}/lib/es2015/esm/#{package}.min.js --output #{outfile}`
          validate_outfile(outfile, package, latest)
          # Point the sourceMappingURL at the renamed map
          File.write(outfile, File.read(outfile).sub("sourceMappingURL=#{package}.min.js.map", "sourceMappingURL=#{alt_package}-#{latest}.min.js.map"))
          outfile = "public/js/#{alt_package}-#{latest}.min.js.map"
          `curl https://cdn.jsdelivr.net/npm/#{package}@#{latest}/lib/es2015/esm/#{package}.min.js.map --output #{outfile}`
          validate_outfile(outfile, package, latest)
        when 'vuetify'
          download_vuetify(latest)
        when 'import-map-overrides'
          outfile = "public/js/#{package}-#{latest}.min.js"
          `curl https://cdn.jsdelivr.net/npm/#{package}@#{latest}/dist/import-map-overrides.js --output #{outfile}`
          validate_outfile(outfile, package, latest)
          outfile = "public/js/#{package}-#{latest}.min.js.map"
          `curl https://cdn.jsdelivr.net/npm/#{package}@#{latest}/dist/import-map-overrides.js.map --output #{outfile}`
          validate_outfile(outfile, package, latest)
        when 'keycloak-js'
          outfile = "public/js/#{package}-#{latest}.min.js"
          `curl https://cdn.jsdelivr.net/npm/#{package}@#{latest}/lib/keycloak.min.js --output #{outfile}`
          validate_outfile(outfile, package, latest)
        when 'pinia', 'vue-router'
          # Both ship the minified browser ES module at dist/<package>.esm-browser.prod.js
          outfile = "public/#{dir}/#{alt_package}-#{latest}.min.js"
          `curl https://cdn.jsdelivr.net/npm/#{package}@#{latest}/dist/#{package}.esm-browser.prod.js --output #{outfile}`
          validate_outfile(outfile, package, latest)
        when '@astrouxds/astro-web-components'
          # Only the global stylesheet (design tokens, .rux-* utility classes and
          # the :not(:defined) pre-hydration rules) has to be vendored. The
          # per-component styles ride along in the shadow DOM from the npm
          # package that main.js loads via defineCustomElements(), so nothing
          # here validates this file against package.json -- a stale copy drifts
          # silently, which is why the audit keeps it in sync. Stencil publishes
          # it unminified, so there is no .min in the filename.
          outfile = "public/css/#{alt_package}-#{latest}.css"
          `curl https://cdn.jsdelivr.net/npm/#{package}@#{latest}/dist/#{alt_package}/#{alt_package}.css --output #{outfile}`
          validate_outfile(outfile, package, latest)
        else
          # Includes es-module-shims, which is only published unminified:
          # jsDelivr minifies any file when .min.js is requested. That's its
          # default (CSP) build, not es-module-shims.wasm.js.
          outfile = "public/js/#{package}-#{latest}.min.js"
          `curl https://cdn.jsdelivr.net/npm/#{package}@#{latest}/dist/#{package}.min.js --output #{outfile}`
          validate_outfile(outfile, package, latest)
        end
        FileUtils.rm_f existing if existing && !version_matches
        # Now update the public/index.html with references to <package>-<version>.min.js
        html = File.read("public/index.html")
        if CSS_ONLY_PKGS[package]
          html.gsub!(/#{alt_package}-\d+\.\d+\.\d+\.css/, "#{alt_package}-#{latest}.css")
        else
          html.gsub!(/#{Regexp.escape(alt_package)}-\d+\.\d+\.\d+\.min\.js/, "#{alt_package}-#{latest}.min.js")
          css_package = tool_base_asset_name(package, 'css')
          html.gsub!(/#{Regexp.escape(css_package)}-\d+\.\d+\.\d+\.min\.css/, "#{css_package}-#{latest}.min.css")
        end
        File.open("public/index.html", 'w') {|file| file.puts html }
        if package == 'keycloak-js'
          html = File.read('public/js/auth.js')
          html.gsub!(/#{alt_package}-\d+\.\d+\.\d+\.min\.js/, "#{alt_package}-#{latest}.min.js")
          File.open('public/js/auth.js', 'w') {|file| file.puts html }
        end
      end
    end
    # index.html, auth.js and the import map are all separate from the
    # downloaded files, so a run that was interrupted (or declined) between the
    # download and the rewrite leaves them pointing at a version that is no
    # longer on disk -- which the browser only reports as a failed module
    # fetch at runtime. Sync all three unconditionally, not just on an accepted prompt,
    # so a previously missed update is repaired on the next run.
    sync_versioned_refs(packages)
    sync_versioned_refs(packages, path: 'public/js/auth.js')
    sync_importmap(packages)
    verify_tool_base_refs
  end
end

# Rewrite the hardcoded <package>-<version> filenames in an html/js file so
# they match the versions in package.json. The download loop already does this
# for a package it just downloaded; running it unconditionally repairs a file
# that was left behind because an earlier run died (or was Ctrl-C'd) after the
# download but before the rewrite.
# packages is a Hash of package name => version (from package.json)
def sync_versioned_refs(packages, path: 'public/index.html')
  return unless File.exist?(path)
  html = File.read(path)
  changed = false
  packages.each do |package, latest|
    next unless latest
    # Only rewrite once the file the new reference points at is actually on
    # disk, otherwise a failed download would swap a working reference for a
    # 404. Each package uses exactly one of these shapes, and vuetify uses two
    # (the labs js and its stylesheet).
    [['js', '.min.js'], ['css', '.min.css'], ['css', '.css']].each do |dir, ext|
      asset = tool_base_asset_name(package, dir)
      target = "#{asset}-#{latest}#{ext}"
      next unless File.exist?(File.join('public', tool_base_asset_dir(package, dir), target))

      updated = html.gsub(/#{Regexp.escape(asset)}-\d+\.\d+\.\d+#{Regexp.escape(ext)}/, target)
      next if updated == html
      html = updated
      changed = true
      puts "  Updated #{path}: #{package} => #{target}"
    end
  end
  File.write(path, html) if changed
end

# Last line of defense: every /js/... and /css/... reference in the tool-base
# entry points has to resolve to a file we actually vendored. A dangling one is
# invisible until the browser fails to boot, so fail loudly here instead.
# Returns the list of errors so callers can decide whether to keep going.
def verify_tool_base_refs(paths: ['public/index.html', 'public/js/importmap.json', 'public/js/auth.js'])
  errors = []
  paths.each do |path|
    next unless File.exist?(path)
    # Only local absolute references in quotes -- skips CDN urls and anything
    # with a cache-busting query string (the font files).
    File.read(path).scan(%r{["'](/(?:js|css)/[^"'?]+)["']}).flatten.uniq.each do |ref|
      local = File.join('public', ref.sub(%r{\A/}, ''))
      errors << "ERROR: #{Dir.pwd}/#{path} references #{ref} but #{local} doesn't exist" unless File.exist?(local)
    end
  end
  errors.each { |error| puts error }
  puts "ERROR: tool-base references are broken, the browser will fail to load" unless errors.empty?
  errors
end

# Update public/js/importmap.json so every import points at the versioned file
# we have on disk. The import map keys are the bare package names ('vue') while
# the values are the on-disk filenames ('/js/vue.runtime.esm-browser.prod-X.Y.Z.min.js'),
# so match on the key and only swap the version out of the path.
# packages is a Hash of package name => version (from package.json)
def sync_importmap(packages, path: 'public/js/importmap.json')
  return unless File.exist?(path)
  importmap = JSON.parse(File.read(path))
  imports = importmap['imports'] || {}
  changed = false
  imports.each do |package, url|
    latest = packages[package]
    if latest.nil?
      # Anything not in base_pkgs isn't version managed here
      local = File.join('public', url.sub(%r{\A/}, ''))
      puts "ERROR: #{path} references #{url} which doesn't exist" unless File.exist?(local)
      next
    end
    updated = url.sub(/-\d+\.\d+\.\d+/, "-#{latest}")
    local = File.join('public', updated.sub(%r{\A/}, ''))
    if !File.exist?(local)
      puts "ERROR: #{path} needs #{updated} for #{package} #{latest} but #{local} doesn't exist"
      next
    end
    next if updated == url
    imports[package] = updated
    changed = true
    puts "  Updated #{path}: #{package} => #{updated}"
  end
  File.write(path, JSON.pretty_generate(importmap) + "\n") if changed
end

def validate_outfile(outfile, package, latest)
  data = File.read(outfile)
  if data.length < 100
    puts "ERROR: While updating #{package} to #{latest} got the following:\n#{data}\n\nCheck the package and version."
    FileUtils.rm outfile
    exit 1
  end
end

# Walk `bundle outdated --strict` (only gems whose newest version is reachable
# under the current Gemfile constraints) and prompt for each. Without --strict,
# bundle lists gems where a newer version exists on rubygems even when the
# Gemfile constraint blocks the bump, so `bundle update <gem>` becomes a no-op
# and the user thinks acceptance did nothing.
#
# Pass the same `approved` hash across calls to reuse the answers given in an
# earlier directory (keyed by "name installed newest", true for yes and false
# for no), so overlapping gems in cmd-tlm-api and script-runner-api are only
# prompted once.
#
# `reference_versions` (name => [versions], see core_gem_versions) carries the
# choices already made in core into enterprise, whose images install on top of
# core's: a gem core already moved to `newest` is updated without asking, and
# one core kept at `installed` is skipped. Anything else is prompted, and shared
# gems still on a different version than core are reported at the end.
def update_outdated_gems(dir, extra_env = {}, approved: {}, reference_versions: nil)
  label = dir.sub(ROOT_DIR + '/', '')
  puts "\nChecking outdated gems in #{label}:"
  updated = 0
  env = extra_env
  Dir.chdir(dir) do
    system(env, 'bundle install') unless File.exist?('Gemfile.lock')

    strict_output, _stderr, _status = Open3.capture3(env, 'bundle outdated --parseable --strict')
    strict_output.each_line do |line|
      m = line.match(/^([\w\-.]+)\s*\(newest\s+([\w\-.]+),\s*installed\s+([\w\-.]+)/)
      next unless m
      name, newest, installed = m.captures
      next if newest == installed
      key = "#{name} #{installed} #{newest}"
      core = reference_versions&.fetch(name, nil)
      if core&.include?(newest)
        puts "  [#{label}] Updating gem #{name} #{installed} -> #{newest} (matches core)"
        approved[key] = true
      elsif core&.include?(installed)
        puts "  [#{label}] Skipping gem #{name} #{installed} -> #{newest} (core is still on #{installed})"
        approved[key] = false
      elsif approved.key?(key)
        answer = approved[key] ? 'approved' : 'declined'
        puts "  [#{label}] #{answer.capitalize} gem #{name} #{installed} -> #{newest} (previously #{answer})"
      else
        hint = core ? " (core has #{core.join(', ')})" : ''
        approved[key] = prompt_update?("[#{label}] Update gem #{name} from #{installed} to #{newest}?#{hint}", installed, newest)
      end
      next unless approved[key]

      system(env, "bundle update #{name}")
      updated += 1
    end

    report_gem_mismatches(label, 'Gemfile.lock', reference_versions) if reference_versions
  end
  puts "  No updatable gems." if updated == 0
  updated
end

# Core directories with a committed Gemfile.lock, in the order the core audit
# walks them.
CORE_GEM_DIRS = %w[openc3 openc3-cosmos-cmd-tlm-api openc3-cosmos-script-runner-api].freeze

# Gem name => the versions locked across core's Gemfile.locks (platform
# suffixes dropped), for update_outdated_gems' reference_versions.
def core_gem_versions(root_dir: ROOT_DIR)
  lockfile_gem_versions(CORE_GEM_DIRS.map { |dir| File.join(root_dir, dir, 'Gemfile.lock') })
end

# Reads the four-space-indented "name (version)" spec lines directly, because
# Bundler::LockfileParser resolves PATH sources (the openc3 path gem) against a
# Gemfile in the current directory and raises without one.
def lockfile_gem_versions(paths)
  versions = {}
  paths.each do |path|
    File.foreach(path) do |line|
      m = line.match(/\A {4}([\w\-.]+) \(([^)]+)\)\s*\z/)
      next unless m

      # Platform gems lock as "1.19.0-x86_64-linux-gnu"; a version itself
      # never has a "-" followed by a letter.
      version = m[2].sub(/-[a-z].*\z/i, '')
      list = (versions[m[1]] ||= [])
      list << version unless list.include?(version)
    end
  end
  versions
end

# Warn about gems in `lockfile` that core also locks, but at another version.
# This catches what the outdated walk can't: a gem already at its newest here
# that core declined, or one this lockfile is still behind on because the
# Gemfile constraint here differs from core's.
def report_gem_mismatches(label, lockfile, reference_versions)
  lockfile_gem_versions([lockfile]).each do |name, versions|
    core = reference_versions[name]
    next if core.nil? || versions.all? { |v| core.include?(v) }

    puts "  WARN: [#{label}] gem #{name} is #{versions.join(', ')} but core has #{core.join(', ')}"
  end
end

# Walk `uv pip list --outdated` in a uv-managed project and prompt per package.
# Direct-dep constraint violations are skipped at prompt time (analogous to
# `bundle outdated --strict`). Transitive constraint blocks are detected
# post-hoc by checking that the uv.lock actually changed.
def update_outdated_wheels(dir)
  label = dir.sub(ROOT_DIR + '/', '')
  puts "\nChecking outdated wheels in #{label}:"
  updated = 0
  Dir.chdir(dir) do
    direct_constraints = read_pyproject_dep_constraints('pyproject.toml')
    output, _stderr, _status = Open3.capture3('uv pip list --outdated --format=json')
    data =
      begin
        JSON.parse(output)
      rescue JSON::ParserError
        []
      end
    data.each do |pkg|
      name = pkg['name']
      current = pkg['version']
      latest = pkg['latest_version']
      next if current == latest

      constraint = direct_constraints[name.downcase]
      if constraint && !pep440_satisfies?(latest, constraint)
        puts "  Skipping #{name} #{current} -> #{latest} (pyproject.toml constraint #{constraint} blocks it)"
        next
      end

      next unless prompt_update?("[#{label}] Update wheel #{name} from #{current} to #{latest}?", current, latest)

      # Even when the direct constraint allows it, a transitive constraint may
      # still prevent the resolver from moving. Snapshot uv.lock and check.
      lock_before = File.exist?('uv.lock') ? File.read('uv.lock') : nil
      system("uv lock --upgrade-package #{name}")
      lock_after = File.exist?('uv.lock') ? File.read('uv.lock') : nil
      if lock_before && lock_after && lock_before == lock_after
        puts "  No change for #{name} (transitive constraint blocks #{latest})"
      else
        updated += 1
      end
    end
    system('uv sync') if updated > 0
  end
  puts "  No updatable wheels." if updated == 0
  updated
end

# Returns { 'package-name-lowercased' => 'specifier-string' } from a
# pyproject.toml `dependencies = [ ... ]` block. Recognises both
# `"name (>=1.0,<2.0)"` and `"name>=1.0,<2.0"` shapes.
def read_pyproject_dep_constraints(path)
  return {} unless File.exist?(path)
  body = File.read(path)
  block = body[/^dependencies\s*=\s*\[(.*?)^\]/m, 1]
  return {} unless block
  result = {}
  block.scan(/"([^"]+)"/).flatten.each do |entry|
    # Strip extras like `psycopg[binary,pool]` for the name
    m = entry.match(/^\s*([A-Za-z0-9_.\-]+)(?:\[[^\]]*\])?\s*(?:\(([^)]+)\)|([^,]\S.*))?$/)
    next unless m
    name = m[1].downcase
    spec = (m[2] || m[3] || '').strip
    result[name] = spec unless spec.empty?
  end
  result
end

# True if `version` satisfies the PEP 440 specifier string `spec` (comma-joined
# list of `<op><target>` clauses). Supports >=, <=, >, <, ==, !=, ~=.
def pep440_satisfies?(version, spec)
  v = Gem::Version.new(version.sub(/^v/, ''))
  spec.split(',').all? do |clause|
    m = clause.strip.match(/^(>=|<=|==|!=|~=|>|<)\s*(.+)$/)
    next true unless m
    op, target = m.captures
    t = Gem::Version.new(target.strip.sub(/^v/, ''))
    case op
    when '>=' then v >= t
    when '>'  then v > t
    when '<=' then v <= t
    when '<'  then v < t
    when '==' then v == t
    when '!=' then v != t
    when '~='
      # ~=X.Y allows >=X.Y, <(X+1); ~=X.Y.Z allows >=X.Y.Z, <X.(Y+1)
      segs = t.segments
      next false unless v >= t
      upper_segs = segs[0..-2].dup
      upper_segs[-1] = upper_segs[-1].to_i + 1
      v < Gem::Version.new(upper_segs.join('.'))
    else
      true # unknown operator -> don't filter
    end
  end
rescue ArgumentError
  true # unparsable -> don't filter
end

# requirements.txt-based projects with exact pins (==version). Prompts per pin
# and rewrites the file when accepted; the actual `pip install` of the new
# version happens at container build time so no venv is created here.
def update_outdated_requirements_txt(dir, client)
  label = dir.sub(ROOT_DIR + '/', '')
  requirements = File.join(dir, 'requirements.txt')
  return 0 unless File.exist?(requirements)
  puts "\nChecking outdated wheels in #{label}:"
  updated = 0
  content = File.read(requirements)
  new_content = content.dup
  content.each_line do |line|
    m = line.match(/^([\w\-.]+)==([\w.]+)/)
    next unless m
    name, current = m.captures
    resp = client.get("https://pypi.org/pypi/#{name}/json")
    next unless resp.status == 200
    latest = JSON.parse(resp.body)['info']['version'] rescue nil
    next unless latest && latest != current
    if prompt_update?("[#{label}] Update #{name} from #{current} to #{latest}?", current, latest)
      new_content = new_content.sub(/^#{Regexp.escape(name)}==[\w.]+/, "#{name}==#{latest}")
      updated += 1
    end
  end
  if updated > 0
    File.write(requirements, new_content)
    puts "  Updated #{requirements.sub(ROOT_DIR + '/', '')}"
  else
    puts "  No outdated wheels."
  end
  updated
end

# pnpm-managed workspace; prompts per outdated package and surgically rewrites
# only the accepted package's version pin in each workspace package.json that
# declares it. A single `pnpm install` at the end syncs the lockfile.
#
# This is intentionally NOT `pnpm update X@latest --recursive`. That command
# re-resolves the whole workspace and pnpm freely bumps unrelated direct deps
# (e.g. vite 7.3.3 → 8.0.14) as part of its resolution — the user reported vite
# being upgraded without ever being prompted for it.
def update_outdated_pnpm(dir, client = nil)
  label = dir.sub(ROOT_DIR + '/', '')
  puts "\nChecking outdated pnpm packages in #{label}:"
  updated = 0
  Dir.chdir(dir) do
    system('pnpm install --silent', out: File::NULL) unless File.directory?('node_modules')

    # pnpm 10 enforces `minimumReleaseAge` (minutes since publish). Pulling a
    # newer version of a too-fresh package makes the subsequent `pnpm install`
    # fail, which the user has hit. Skip those at prompt time and tell them why.
    min_age = pnpm_min_release_age_minutes
    if min_age > 0
      puts "  pnpm minimumReleaseAge = #{min_age} min; newer-than-that releases will be skipped."
    end

    output, _stderr, _status = Open3.capture3('pnpm outdated --format json --recursive')
    data =
      begin
        JSON.parse(output)
      rescue JSON::ParserError
        {}
      end
    data = {} unless data.is_a?(Hash)

    package_jsons = Dir.glob(File.join(dir, '**', 'package.json')).reject { |p| p.include?('/node_modules/') }

    data.each do |name, info|
      current = info['current']
      latest = info['latest']
      next if current.nil? || latest.nil? || current == latest

      # Offer each upgrade tier in turn (newest major, then newest minor within
      # the current major, then newest patch) instead of only jumping to latest.
      candidates = client ? npm_upgrade_candidates(client, name, current) : []
      candidates = [latest] if candidates.empty?

      chosen = nil
      candidates.each do |candidate|
        next if candidate == current
        if min_age > 0 && client
          age = npm_published_age_minutes(client, name, candidate)
          if age && age < min_age
            puts "  Skipping #{name} #{current} -> #{candidate} (published #{format_age(age)} ago, below minimumReleaseAge of #{min_age} min)."
            next
          end
        end
        if prompt_update?("[#{label}] Update pnpm #{name} from #{current} to #{candidate}?", current, candidate)
          chosen = candidate
          break
        end
      end
      next unless chosen
      latest = chosen

      # Try to rewrite the version pin in any workspace package.json that has
      # this package as a direct dep. If none changed, it's either transitive
      # or package.json is already at the target (and only the lockfile is
      # stale) — either way we still want `pnpm install` to reconcile.
      touched = false
      package_jsons.each do |pkg_path|
        # An older runtime keeps its vuetify major (check_old_runtimes)
        next if name == 'vuetify' && pkg_path.match?(%r{/openc3-vue-common-vuetify\d+/})

        body = File.read(pkg_path)
        new_body = bump_pnpm_dep(body, name, latest)
        next if new_body == body
        File.write(pkg_path, new_body)
        puts "  Updated #{name}=#{latest} in #{pkg_path.sub(ROOT_DIR + '/', '')}"
        touched = true
      end
      unless touched
        puts "  No package.json edit needed for #{name} (transitive dep or pin already at #{latest}); pnpm install will refresh the lockfile."
      end
      updated += 1
    end

    if updated > 0
      puts "  Running pnpm install to sync lockfile..."
      system('pnpm install')
    end
  end
  puts "  No outdated pnpm packages." if updated == 0
  updated
end

# Replace just the version string of `name` inside any of dependencies /
# devDependencies / peerDependencies / optionalDependencies. Preserves a
# leading "^" or "~" range marker if present. Leaves all other formatting and
# unrelated deps untouched.
def bump_pnpm_dep(json_text, name, new_version)
  json_text.gsub(/("#{Regexp.escape(name)}"\s*:\s*")([\^~]?)([^"]+)(")/) do
    %{#{$1}#{$2}#{new_version}#{$4}}
  end
end

# The package.json templates `openc3cli generate tool/widget/panel` copies into
# a user's plugin. They must stay on the versions COSMOS itself builds with: a
# template that drifts behind breaks in ways nobody sees until a user generates
# a plugin (eslint 10 with eslint-plugin-vue 9, two copies of astro, ...).
TEMPLATE_PACKAGE_JSONS = %w[
  openc3/templates/tool_vue/package.json
  openc3/templates/widget/package.json
  openc3/templates/panel/package.json
].freeze

# The pnpm workspace the templates follow.
CORE_PNPM_WORKSPACE = 'openc3-cosmos-init/plugins'.freeze

# Package name => the exact versions pinned across the core pnpm workspace
# (root package.json and every packages/*/package.json). workspace: links and
# anything that isn't a plain x.y.z (or ^x.y.z / ~x.y.z) are left out.
def core_pnpm_versions(root_dir: ROOT_DIR)
  versions = {}
  Dir.glob(File.join(root_dir, CORE_PNPM_WORKSPACE, '{package.json,packages/*/package.json}')).each do |path|
    data = JSON.parse(File.read(path))
    %w[dependencies devDependencies].each do |section|
      (data[section] || {}).each do |name, spec|
        version = spec.sub(/\A[\^~]/, '')
        next unless version.match?(/\A\d+\.\d+\.\d+\z/)

        list = (versions[name] ||= [])
        list << version unless list.include?(version)
      end
    end
  end
  versions
end

# Set every dependency in the template package.jsons to the version the core
# pnpm workspace uses, keeping each template's ^ or ~ range marker. Run it
# after update_outdated_pnpm: core's versions are then the ones just accepted,
# so this needs no prompts of its own. The templates have no lockfile and
# their package.json is ERB, so they can't be audited with pnpm in place.
#
# @openc3/* packages are skipped (core links them with workspace:*);
# openc3_set_versions.rb sets them in the templates at release time. A
# dependency core doesn't use at all is reported for a manual update.
def sync_template_pnpm_versions(root_dir: ROOT_DIR, paths: TEMPLATE_PACKAGE_JSONS)
  puts "\nSyncing openc3/templates package.json versions with #{CORE_PNPM_WORKSPACE}:"
  core = core_pnpm_versions(root_dir: root_dir)
  updated = 0
  paths.each do |rel_path|
    path = File.join(root_dir, rel_path)
    body = File.read(path)
    data = JSON.parse(body) # The ERB tags are only inside string values
    %w[dependencies devDependencies].each do |section|
      (data[section] || {}).each do |name, spec|
        next if name.start_with?('@openc3/')

        versions = core[name]
        if versions.nil?
          puts "  WARN: #{rel_path}: #{name} #{spec} isn't used by #{CORE_PNPM_WORKSPACE}; update it by hand"
          next
        end
        target = versions.max_by { |v| Gem::Version.new(v) }
        if versions.length > 1
          puts "  WARN: #{CORE_PNPM_WORKSPACE} pins #{name} at #{versions.join(', ')}; using #{target}"
        end
        current = spec.sub(/\A[\^~]/, '')
        next if current == target

        body = bump_pnpm_dep(body, name, target)
        puts "  Updated #{name} #{current} -> #{target} in #{rel_path}"
        updated += 1
      end
    end
    File.write(path, body)
  end
  puts "  Templates already match core." if updated == 0
  updated
end

# Effective pnpm `minimumReleaseAge` for the current working directory, in
# minutes. Returns 0 if unset or non-numeric.
def pnpm_min_release_age_minutes
  out, _err, status = Open3.capture3('pnpm config get minimumReleaseAge')
  return 0 unless status.success?
  value = out.strip
  return 0 if value.empty? || value == 'undefined'
  Integer(value, 10)
rescue ArgumentError
  0
end

# Upgrade targets above `current` for npm package `name`, highest tier first:
# the newest major (major > current major), the newest minor within the current
# major (minor > current minor), and the newest patch within the current minor.
# Stable releases only (anything with a "-" prerelease tag is ignored). Returns
# [] on any fetch/parse error so callers fall back to `latest`.
def npm_upgrade_candidates(client, name, current)
  resp = client.get("https://registry.npmjs.org/#{name}")
  return [] unless resp.status == 200
  versions = JSON.parse(resp.body)['versions']&.keys || []
  cur = Gem::Version.new(current)
  cmaj, cmin, = current.split('.').map(&:to_i)
  parsed = versions.filter_map do |v|
    next unless v =~ /^\d+\.\d+\.\d+$/
    gv = Gem::Version.new(v)
    next unless gv > cur
    [v, gv, v.split('.').map(&:to_i)]
  end
  major = parsed.select { |_, _, (maj, _, _)| maj > cmaj }.max_by { |_, gv, _| gv }
  minor = parsed.select { |_, _, (maj, mn, _)| maj == cmaj && mn > cmin }.max_by { |_, gv, _| gv }
  patch = parsed.select { |_, _, (maj, mn, _)| maj == cmaj && mn == cmin }.max_by { |_, gv, _| gv }
  [major, minor, patch].compact.map(&:first).uniq
rescue StandardError
  []
end

# Minutes since `version` of `name` was published to npm, or nil if unknown.
def npm_published_age_minutes(client, name, version)
  resp = client.get("https://registry.npmjs.org/#{name}")
  return nil unless resp.status == 200
  data = JSON.parse(resp.body)
  pub = data.dig('time', version)
  return nil unless pub
  ((Time.now - Time.parse(pub)) / 60.0).to_i
rescue StandardError
  nil
end

def format_age(minutes)
  return "#{minutes}m" if minutes < 60
  hours = minutes / 60
  return "#{hours}h #{minutes % 60}m" if hours < 24
  days = hours / 24
  "#{days}d #{hours % 24}h"
end
