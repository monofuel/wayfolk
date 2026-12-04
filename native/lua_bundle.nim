## Persist and deploy the four Lua entry files using the established wire keys.

import
  std/[options, tables],
  jsony

type
  LuaFile* = enum
    lfLib = "lib.lua"
    lfSkills = "skills.lua"
    lfBuild = "build.lua"
    lfPolicy = "policy.lua"

  LuaBundle* = array[LuaFile, string]

  DefaultLuaHashes* = object
    files*: array[LuaFile, Option[string]]
    extensions: OrderedTable[string, RawJson]

  LuaBundleInput = object
    libLua, skillsLua, buildLua, policyLua: Option[string]

proc renameHook(bundle: var LuaBundleInput, key: var string) =
  ## Map the established bundle filenames to the four typed fields.
  case key
  of "lib.lua": key = "libLua"
  of "skills.lua": key = "skillsLua"
  of "build.lua": key = "buildLua"
  of "policy.lua": key = "policyLua"
  else: raise newException(ValueError, "reload requires the complete four-file Lua bundle")

proc parseHook*(input: string, offset: var int, bundle: var LuaBundle) =
  ## Require all four sources in reload submissions and persisted snapshots.
  var files: LuaBundleInput
  input.parseHook(offset, files)
  if files.libLua.isNone or files.skillsLua.isNone or files.buildLua.isNone or files.policyLua.isNone:
    raise newException(ValueError, "reload requires the complete four-file Lua bundle")
  bundle = [lfLib: files.libLua.get(), lfSkills: files.skillsLua.get(),
    lfBuild: files.buildLua.get(), lfPolicy: files.policyLua.get()]

proc dumpHook*(text: var string, bundle: LuaBundle) =
  ## Emit the original filename-keyed JSON object for Java and older runtimes.
  var files: OrderedTable[string, string]
  for file, source in bundle: files[$file] = source
  text.dumpHook(files)

proc parseHook*(input: string, offset: var int, hashes: var DefaultLuaHashes) =
  ## Read the known deployed-source hashes and preserve older extension values.
  input.parseHook(offset, hashes.extensions)
  for file in LuaFile:
    let name = $file
    if not hashes.extensions.hasKey(name): continue
    try:
      hashes.files[file] = some(fromJson(string(hashes.extensions[name]), string))
      hashes.extensions.del(name)
    except ValueError:
      # A malformed marker never authorizes replacing an edited Lua file.
      discard

proc dumpHook*(wire: var string, hashes: DefaultLuaHashes) =
  ## Update only the known hashes while keeping the established filename keys.
  var fields = hashes.extensions
  for file, value in hashes.files:
    if value.isSome: fields[$file] = RawJson(toJson(value.get()))
  wire.dumpHook(fields)
