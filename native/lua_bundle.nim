## Single-file Lua policy bundle for hot reload and snapshot persistence.

import
  std/[options, tables],
  jsony

type
  LuaFile* = enum
    lfPolicy = "policy.lua"

  LuaBundle* = array[LuaFile, string]

  DefaultLuaHashes* = object
    files*: array[LuaFile, Option[string]]
    extensions: OrderedTable[string, RawJson]

  LuaBundleInput = object
    policyLua: Option[string]

proc renameHook(bundle: var LuaBundleInput, key: var string) =
  ## Accept policy.lua as the single bundle entry.
  case key
  of "policy.lua": key = "policyLua"
  else: raise newException(ValueError, "reload expects policy.lua in the bundle")

proc parseHook*(input: string, offset: var int, bundle: var LuaBundle) =
  ## Require policy.lua in reload submissions and snapshots.
  var files: LuaBundleInput
  input.parseHook(offset, files)
  if files.policyLua.isNone:
    raise newException(ValueError, "reload requires policy.lua")
  bundle = [lfPolicy: files.policyLua.get()]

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
