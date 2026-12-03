require 'json'
require 'yaml'

def classify_git_paths(paths)
  filters = YAML.safe_load_file('.github/file-filters.yml')
  filters.select { |name, _| name.start_with?('ci_') }.to_h do |name, patterns|
    # Ruby's recursive glob needs a final component to match files at any depth.
    globs = patterns.map { |pattern| pattern.end_with?('**') ? "#{pattern}/*" : pattern }
    matches = paths.select do |path|
      globs.any? { |glob| File.fnmatch?(glob, path, File::FNM_PATHNAME | File::FNM_DOTMATCH) }
    end
    ["#{name}_files", JSON.generate(matches)]
  end
end

if $PROGRAM_NAME == __FILE__
  paths = STDIN.read.split("\0")
  STDOUT.write(JSON.generate(classify_git_paths(paths)))
end
