# Resolves one pub workspace member on its own and runs `dart pub get`.
#
# Resolving the workspace needs the Flutter SDK because some members are
# Flutter packages. Jobs that test Dart-only packages against a specific Dart
# SDK (minimum, stable, beta) install only that SDK, so they resolve the
# package outside of the workspace instead: take it and any members nested in
# it out of the workspace, and link the workspace packages it depends on with
# a pubspec_overrides.yaml. This only edits the CI checkout.
#
# Usage: ruby pub-get-standalone.rb <package directory> [<name>:<constraint>...]
# Extra arguments add hosted overrides, e.g. grpc:^4.0.4.
require 'yaml'

dir = File.expand_path(ARGV.fetch(0))
overrides = ARGV.drop(1)
root = `git -C "#{dir}" rev-parse --show-toplevel`.strip
abort 'Not in a git checkout' unless $?.success?
root_pubspec = File.join(root, 'pubspec.yaml')
prefix = `git -C "#{dir}" rev-parse --show-prefix`.strip.chomp('/')

members = YAML.load_file(root_pubspec).fetch('workspace')
inside, others = members.partition do |member|
  member == prefix || member.start_with?("#{prefix}/")
end
names = others.to_h do |member|
  [YAML.load_file(File.join(root, member, 'pubspec.yaml')).fetch('name'), member]
end

# Link the workspace packages that the package depends on, directly or
# through other workspace packages. Pub reads every override, so linking
# unrelated (Flutter) members would make a Dart-only resolution fail.
linked = []
pending = [dir]
until pending.empty?
  pubspec = YAML.load_file(File.join(pending.shift, 'pubspec.yaml'))
  dependencies = %w[dependencies dev_dependencies dependency_overrides]
                 .flat_map { |key| (pubspec[key] || {}).keys }
  (dependencies & names.keys).each do |name|
    next if linked.include?(name)

    linked << name
    pending << File.join(root, names[name])
  end
end

dependency_overrides = linked.to_h do |name|
  [name, { 'path' => File.join(root, names[name]) }]
end
overrides.each do |override|
  name, constraint = override.split(':', 2)
  dependency_overrides[name] = constraint
end
File.write(File.join(dir, 'pubspec_overrides.yaml'),
           YAML.dump('dependency_overrides' => dependency_overrides))

# Edit the lines instead of dumping the parsed YAML, to keep the rest of the
# files as they are.
inside.each do |member|
  pubspec = File.join(root, member, 'pubspec.yaml')
  File.write(pubspec, File.readlines(pubspec).reject { |line| line.start_with?('resolution: workspace') }.join)
end
File.write(root_pubspec, File.readlines(root_pubspec).reject { |line| inside.include?(line[/\A  - (\S+)\s*\z/, 1]) }.join)

puts File.read(File.join(dir, 'pubspec_overrides.yaml'))
Dir.chdir(dir) { exit(system('dart pub get') ? 0 : 1) }
