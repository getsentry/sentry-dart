require 'json'
require 'yaml'

# The workflow name differs from the package directory for WebView.
def package_job(directory)
  directory == 'sentry_webview_flutter' ? 'webview' : directory
end

def local_app_dependencies(directory)
  spec = YAML.safe_load_file("#{directory}/pubspec.yaml")
  declared = spec.fetch('dependencies', {}).merge(spec.fetch('dev_dependencies', {}))
  overrides = spec.fetch('dependency_overrides', {})
  declared.filter_map do |name, source|
    source = overrides.fetch(name, source)
    next name unless source.is_a?(Hash) && source.key?('path')

    manifest = File.join(directory, source.fetch('path'), 'pubspec.yaml')
    YAML.safe_load_file(manifest).fetch('name')
  end
end

def build_plan(files, ignored, affected_names, platforms, push: false, removed_manifest: false)
  packages = Dir['packages/*/pubspec.yaml'].filter_map do |path|
    spec = YAML.safe_load_file(path)
    [File.basename(File.dirname(path)), spec] unless spec['publish_to'] == 'none'
  end.to_h
  code = files - ignored
  all = push || removed_manifest || code.any? do |path|
    next false if path.start_with?('min_version_test/', 'e2e_test/') || path == 'metrics/flutter.properties'
    next true if path.start_with?('packages/dart/', 'packages/_sentry_testing/')

    directory = path.split('/')[1]
    owner = path.start_with?('packages/') && packages[directory]
    # Unknown paths and package moves missing from the current graph need full coverage.
    !owner || !affected_names.include?(owner.fetch('name'))
  end

  selected = packages.filter_map do |directory, spec|
    directory if all || (!code.empty? && affected_names.include?(spec.fetch('name')))
  end
  if code.include?('metrics/flutter.properties') || (!code.empty? && affected_names.include?('sentry_flutter_example'))
    selected |= ['flutter']
  end
  blocking = %w[changes validation analyze]
  shared = platforms.fetch('shared')
  android = platforms.fetch('android')
  cocoa = platforms.fetch('cocoa')

  selected.each do |directory|
    runnable = case directory
               when 'flutter' then platforms.values.any?
               when 'sentry_webview_flutter' then android
               else shared
               end
    blocking << package_job(directory) if runnable
  end

  app_selected = lambda do |directory|
    all || code.any? { |file| file.start_with?("#{directory}/") } ||
      (!code.empty? && !(local_app_dependencies(directory) & affected_names).empty?)
  end
  if app_selected.call('min_version_test') && (android || cocoa || platforms.fetch('web'))
    blocking << 'minimum'
  end
  blocking << 'kotlin' if android && (all || code.any? { |f| f.start_with?('packages/flutter/android/', 'packages/flutter/example/android/') })
  if all || code.any? { |f| f.start_with?('packages/flutter/sentry-native/') || f == 'packages/flutter/scripts/update-native.sh' }
    blocking << 'native_fetch'
  end

  # Supabase's existing pana job uses Flutter even though its package is Dart-only.
  pana = packages.filter_map do |directory, spec|
    docs = files.include?('CHANGELOG.md') || files.any? { |f| ["packages/#{directory}/README.md", "packages/#{directory}/CHANGELOG.md"].include?(f) }
    next unless docs || all || (shared && selected.include?(directory))
    { 'package' => "packages/#{directory}", 'sdk' => (directory == 'supabase' || spec.fetch('environment').key?('flutter')) ? 'flutter' : 'dart' }
  end
  {
    'blocking' => blocking, 'pana' => pana,
    'integration' => selected.include?('flutter') && (android || cocoa),
    'dart_e2e' => app_selected.call('e2e_test')
  }
end

if $PROGRAM_NAME == __FILE__
  push = ENV.fetch('EVENT') != 'pull_request'
  filters = push ? {} : JSON.parse(File.read(ARGV.fetch(2)))
  files = push ? [] : JSON.parse(filters.fetch('ci_changed_files'))
  ignored = push ? [] : JSON.parse(filters.fetch('ci_ignored_files'))
  affected = JSON.parse(File.read(ARGV.fetch(0))).map { |item| item.fetch('name') }
  flags = JSON.parse(ENV.fetch('PLATFORMS'))
  platforms = %w[shared android cocoa desktop web].to_h do |name|
    [name, { 'true' => true, 'false' => false }.fetch(flags.fetch(name))]
  end
  plan = build_plan(files, ignored, affected, platforms, push: push, removed_manifest: File.size?(ARGV.fetch(1)))
  File.open(ENV.fetch('GITHUB_OUTPUT'), 'a') { |io| io.puts "plan=#{JSON.generate(plan)}" }
  File.open(ENV.fetch('GITHUB_STEP_SUMMARY'), 'a') do |io|
    io.puts '### CI preview selection', '', '```json', JSON.pretty_generate(plan), '```'
  end
end
