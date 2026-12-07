# Normalizes a dart_apitool report so it only changes when the API does.

# The temporary copy's path, the version that every release bumps, and the
# dependency ranges that dependency updates change. None of them are API.
del(
  .packageApi.packagePath,
  .packageApi.packageVersion,
  .packageApi.packageDependencies[].packageVersion
)

# Usages start with the source file, which changes when code moves between
# files. dart_apitool also prefixes it with src/ only when the checkout and
# the temp dir share a parent directory.
| .missingEntryPoints[].usages[] |= sub("^[^:]*\\.dart::"; "")

# Source files are not API: entryPoints already says where each declaration is
# exported from. Declaration order follows the file system's directory listing
# order, which differs between machines. Parameters and supertypes keep their
# order.
| walk(
    if type == "object" then
      with_entries(
        select(.key != "relativePath")
        | if (.key | IN("interfaceDeclarations", "executableDeclarations",
            "fieldDeclarations", "typeAliasDeclarations", "missingEntryPoints"))
          then .value |= sort_by(.name, .type, tojson)
          elif (.key | IN("entryPoints", "usages")) then .value |= sort
          else . end
      )
    else . end
  )
