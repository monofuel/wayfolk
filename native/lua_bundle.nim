## Multi-file Lua policy bundle for hot reload and snapshot persistence.

import
  std/[options, tables],
  jsony

type
  LuaFile* = enum
    lfCatalog = "catalog.lua"
    lfVrSocial = "vr_social.lua"
    lfStranding = "stranding_recovery.lua"
    lfGoalVerify = "goal_verify.lua"
    lfPolicy = "policy.lua"

  LuaBundle* = array[LuaFile, string]

  DefaultLuaHashes* = object
    files*: array[LuaFile, Option[string]]
    extensions: OrderedTable[string, RawJson]

  LuaBundleInput = object
    catalogLua: Option[string]
    vrSocialLua: Option[string]
    strandingRecoveryLua: Option[string]
    goalVerifyLua: Option[string]
    policyLua: Option[string]

proc renameHook(bundle: var LuaBundleInput, key: var string) =
  ## Accept only the declared multi-file Lua bundle entries.
  case key
  of "catalog.lua": key = "catalogLua"
  of "vr_social.lua": key = "vrSocialLua"
  of "stranding_recovery.lua": key = "strandingRecoveryLua"
  of "goal_verify.lua": key = "goalVerifyLua"
  of "policy.lua": key = "policyLua"
  else: raise newException(ValueError, "unknown Lua file in bundle: " & key)

proc parseHook*(input: string, offset: var int, bundle: var LuaBundle) =
  ## Require the complete multi-file Lua bundle in reload submissions and snapshots.
  var files: LuaBundleInput
  input.parseHook(offset, files)
  if files.catalogLua.isNone:
    raise newException(ValueError, "reload requires catalog.lua")
  if files.vrSocialLua.isNone:
    raise newException(ValueError, "reload requires vr_social.lua")
  if files.strandingRecoveryLua.isNone:
    raise newException(ValueError, "reload requires stranding_recovery.lua")
  if files.goalVerifyLua.isNone:
    raise newException(ValueError, "reload requires goal_verify.lua")
  if files.policyLua.isNone:
    raise newException(ValueError, "reload requires policy.lua")
  bundle = [
    lfCatalog: files.catalogLua.get(),
    lfVrSocial: files.vrSocialLua.get(),
    lfStranding: files.strandingRecoveryLua.get(),
    lfGoalVerify: files.goalVerifyLua.get(),
    lfPolicy: files.policyLua.get()
  ]

proc dumpHook*(text: var string, bundle: LuaBundle) =
  ## Emit filename-keyed JSON object for Java and reload checkpoints.
  var files: OrderedTable[string, string]
  for file, source in bundle: files[$file] = source
  text.dumpHook(files)

proc parseHook*(input: string, offset: var int, hashes: var DefaultLuaHashes) =
  ## Read deployed-source hashes while preserving any extra keys.
  input.parseHook(offset, hashes.extensions)
  for file in LuaFile:
    let name = $file
    if not hashes.extensions.hasKey(name): continue
    try:
      hashes.files[file] = some(fromJson(string(hashes.extensions[name]), string))
      hashes.extensions.del(name)
    except ValueError:
      discard

proc dumpHook*(wire: var string, hashes: DefaultLuaHashes) =
  ## Persist known file hashes alongside any preserved keys.
  var fields = hashes.extensions
  for file, value in hashes.files:
    if value.isSome: fields[$file] = RawJson(toJson(value.get()))
  wire.dumpHook(fields)
