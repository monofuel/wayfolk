## Preserve a single stock count for either observed lid of a joined chest.

import
  std/[options, tables],
  ../[lua53, lua_fields, storage_skills]

proc luaFirstStockRead(L: PState): cint {.cdecl.} =
  ## Keep the caller's per-pass connection map and identify newly seen inventories.
  let key = L.toString(2)
  var peer = key
  if L.kind(3) > TNIL:
    if L.kind(3) != TTABLE:
      L.pushnil()
      L.pushstring("Minecraft did not confirm the chest connection")
      return 2
    let (x, y, z) = (L.intField(3, "x"), L.intField(3, "y"), L.intField(3, "z"))
    if x.isNone or y.isNone or z.isNone:
      L.pushnil()
      L.pushstring("Minecraft did not confirm the chest connection")
      return 2
    peer = $x.get() & "," & $y.get() & "," & $z.get()
  let read = inventoryRead(key, peer, L.optionalTextField(1, key.cstring),
    L.optionalTextField(1, peer.cstring))
  if read == connectionChanged:
    L.pushnil()
    L.pushstring("the chest connection changed during the inventory check")
    return 2
  L.pushstring(peer)
  L.setfield(1, key.cstring)
  L.pushstring(key)
  L.setfield(1, peer.cstring)
  L.pushbool(read == first)
  1

proc counts(L: PState, index: cint): Table[string, int64] =
  ## Read exact item names and quantities from a transient stock or reserve table.
  L.pushnil()
  while L.next(index) != 0:
    result[L.toString(-2)] = L.toNumber(-1).int64
    L.pop()

proc luaAvailableStock(L: PState): cint {.cdecl.} =
  ## Deduct each accepted material reserve from the independently observed stock.
  L.pushinteger(availableStock(L.counts(1), L.counts(2)))
  1

proc registerPhysicalChests*(L: PState) =
  ## Share physical stock accounting with crafting, mining and workshop policy.
  L.register("nativeFirstStockRead", luaFirstStockRead)
  L.register("nativeAvailableStock", luaAvailableStock)
