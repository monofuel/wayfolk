## Read and update the open-ended memory owned by each Lua policy.

import
  std/json,
  jsony,
  ../[lua53, lua_values],
  ./[actors, memory_store, world_queries]

proc luaMemoryGet(L: PState): cint {.cdecl.} =
  ## Return the current value of a policy-owned key, if present.
  let key = L.toString(1)
  if cur.memory.hasKey(key):
    L.pushJson(cur.memory[key])
  else:
    L.pushnil()
  1

proc luaMemorySet(L: PState): cint {.cdecl.} =
  ## Store a bounded Lua value while preserving an outstanding exact transfer.
  if L.kind(1) != TSTRING:
    raise newException(ValueError, "memory keys must be strings")
  let key = L.toString(1)
  if key.len notin 1 .. 128:
    raise newException(ValueError, "memory keys must contain between 1 and 128 bytes")
  if key == "__transfer" and cur.waitingExact():
    raise newException(ValueError, "the exact food transfer still needs a server receipt and fresh snapshot")
  var candidate = cur.memory.copy()
  if L.kind(2) <= TNIL:
    if candidate.hasKey(key):
      candidate.delete(key)
  else:
    candidate[key] = L.toJson(2)
  if candidate != cur.memory:
    let encoded = toJson(candidate)
    if encoded.len > MaxMemoryBytes:
      raise newException(ValueError, "memory exceeds 64 KiB limit")
    cur.memory = memoryDocument(encoded)
    cur.memoryDirty = true
  if key == "__transfer" and not cur.memory.hasKey(key):
    cur.exactQuery = 0
    cur.exactReply = nil

proc luaMemoryKeys(L: PState): cint {.cdecl.} =
  ## List the keys present in this actor's policy memory.
  L.createtable(cint(cur.memory.len), 0)
  var i = 1
  for k in cur.memory.keys:
    L.pushstring(k)
    L.seti(-2, i)
    inc i
  1

proc memoryReadCallback*(fn: CFunction): bool =
  ## Permit read-only memory inspection while a policy is staged.
  fn in [luaMemoryGet, luaMemoryKeys]

proc registerMemory*(L: PState) =
  ## Publish actor-local memory operations to the trusted policy.
  L.createtable(0, 3)
  L.setFn("get", luaMemoryGet)
  L.setFn("set", luaMemorySet)
  L.setFn("keys", luaMemoryKeys)
  L.setglobal("memory")
