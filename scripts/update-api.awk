# Prints the package directories of the pub-dev target in .craft.yml, one per
# line. Exits with 1 when it finds none, so a layout change fails loudly.

function indent_of(line) {
  match(line, /^ */)
  return RLENGTH
}

/^[[:space:]]*(#.*)?$/ { next }

/^ *- name: *pub-dev *$/ {
  in_target = 1
  target_indent = indent_of($0)
  next
}

in_target && indent_of($0) <= target_indent { in_target = 0 }

in_target && /^ *packages: *$/ {
  in_packages = 1
  packages_indent = indent_of($0)
  next
}

in_packages {
  indent = indent_of($0)
  if (!in_target || indent <= packages_indent) {
    in_packages = 0
    next
  }
  if (package_indent == 0) package_indent = indent
  if (indent == package_indent) {
    line = $0
    sub(/^ */, "", line)
    sub(/: *$/, "", line)
    print line
    found++
  }
}

END { exit found ? 0 : 1 }
