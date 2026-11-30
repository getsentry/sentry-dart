# Normalizes a dart_apitool report so it only changes when the API does.

# The temporary copy's path and the versions that every release bumps.
del(.packageApi.packagePath, .packageApi.packageVersion)
| (.packageApi.packageDependencies[] | select(.packageName == "sentry"))
  |= del(.packageVersion)

# dart_apitool prefixes usage paths with src/ only when the checkout and the
# temp dir share a parent directory.
| .missingEntryPoints[].usages[] |= sub("^src/"; "")

# Declaration order follows the file system's directory listing order, which
# differs between machines. Parameters and supertypes keep their order.
| walk(
    if type == "object" then
      with_entries(
        if (.key | IN("interfaceDeclarations", "executableDeclarations",
            "fieldDeclarations", "typeAliasDeclarations", "missingEntryPoints"))
        then .value |= sort_by(.name, .type, tojson)
        elif (.key | IN("entryPoints", "usages")) then .value |= sort
        else . end
      )
    else . end
  )
