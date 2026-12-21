## Shared loader for multi-file native/lua/ policy bundles in host Lua tests.

import
  std/os,
  ../[lua53, lua_bundle]

proc loadPolicyBundle*(L: PState, luaDir: string, extraPolicyTail = ""): string =
  ## Load every Lua bundle file in canonical load order, appending optional test assertions to policy.lua.
  for file in LuaFile:
    let
      name = $file
      raw = readFile(luaDir / name)
      code = if file == lfPolicy and extraPolicyTail.len > 0: raw & "\n" & extraPolicyTail else: raw
      err = L.load(code, name)
    if err != "":
      return name & ": " & err
  ""
