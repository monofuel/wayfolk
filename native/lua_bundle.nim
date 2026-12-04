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
