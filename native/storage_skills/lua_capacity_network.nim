## Bind existing settlements and physical capacity observations.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values],
  ../structure_skills/building,
  ./capacity_network

proc footprint(L: PState, row: cint): Option[Footprint] =
  ## Ignore a missing footprint rather than treating it as the world origin.
  if L.kind(row) != TTABLE: return
  let
    x0 = L.intField(row, "x0")
    x1 = L.intField(row, "x1")
    z0 = L.intField(row, "z0")
    z1 = L.intField(row, "z1")
  if x0.isSome and x1.isSome and z0.isSome and z1.isSome:
    result = some(Footprint(x0: x0.get(), x1: x1.get(), z0: z0.get(), z1: z1.get()))

proc worksite(L: PState, row: cint, id: string): StorageWorksite =
  ## Record the physical footprint separately from the approved worksite use.
  if L.kind(row) != TTABLE: return
  let index = L.absIndex(row)
  result = StorageWorksite(id: id, state: L.textField(index, "state"), purpose: L.textField(index, "purpose"),
    requestedKind: L.textField(index, "requestedKind"))
  result.planned = L.getfield(index, "plan") == TTABLE
  result.geometry = L.footprint(-1)
  L.pop()
  if not result.planned:
    discard L.getfield(index, "footprint")
    result.geometry = L.footprint(-1)
    L.pop()

proc readNetwork(L: PState, rows: cint, links: cint = 0): StorageNetwork =
  ## Preserve the first observed physical worksite and the category-specific links.
  if L.kind(rows) == TTABLE:
    L.pushnil()
    while L.next(rows) != 0:
      if L.kind(-2) == TSTRING and L.kind(-1) == TTABLE:
        let site = L.worksite(-1, L.toString(-2))
        result.sites.add site
        result.byId[site.id] = site
      L.pop()
  if links != 0 and L.kind(links) == TTABLE:
    L.pushnil()
    while L.next(links) != 0:
      if L.kind(-2) == TSTRING and L.kind(-1) == TSTRING:
        result.links[L.toString(-2)] = L.toString(-1)
      L.pop()

proc luaStorageWorksite(L: PState): cint {.cdecl.} =
  let where = L.readNetwork(1).worksite(L.intField(2, "x").get(), L.intField(2, "z").get())
  L.pushstring(where)
  1

proc luaStorageDepositPreference(L: PState): cint {.cdecl.} =
  ## Read the settlement once for the entire observed destination list.
  let network = L.readNetwork(1)
  let group = L.toString(3)
  var preferred: seq[bool]
  var row = 1
  while L.geti(2, row) == TTABLE:
    preferred.add network.worksite(L.intField(-1, "x").get(), L.intField(-1, "z").get()) == group
    L.pop()
    inc row
  L.pop()
  L.pushRecord(preferred)
  1

proc luaOrdinaryDepositWorksite(L: PState): cint {.cdecl.} =
  ## Resolve the ordinary building-material destination group from the current settlement.
  L.pushstring(L.readNetwork(1).ordinaryDepositWorksite(L.toString(2), L.toString(3)))
  1

proc luaStorageOverflowSite(L: PState): cint {.cdecl.} =
  L.pushbool(L.worksite(2, L.toString(1)).overflowSite())
  1

proc luaStoragePool(L: PState): cint {.cdecl.} =
  L.pushstring(L.readNetwork(1, 2).storagePool(L.toString(3)))
  1

proc luaLinkStorageOverflow(L: PState): cint {.cdecl.} =
  L.pushbool(L.readNetwork(1).mayLink(L.toString(2), L.toString(3)))
  1

proc luaStorageExpansionOrder(L: PState): cint {.cdecl.} =
  var source: Option[tuple[x, z: int]]
  if L.kind(3) == TTABLE:
    source = some((L.intField(3, "x").get(), L.intField(3, "z").get()))
  let order = L.readNetwork(1, 2).expansionOrder(source,
    L.intField(4, "x").get(), L.intField(4, "z").get())
  L.pushRecord(order)
  1

proc luaStorageCapacityObservation(L: PState): cint {.cdecl.} =
  var full: Option[bool]
  if L.kind(1) == TBOOLEAN: full = some(L.toBool(1))
  L.pushstring($capacityObservation(full, L.kind(2) == TTABLE, L.toBool(3)))
  1

proc luaReachedStorageCapacity(L: PState): cint {.cdecl.} =
  var full: Option[bool]
  if L.kind(2) == TBOOLEAN: full = some(L.toBool(2))
  L.pushRecord(reachedCapacity(L.toBool(1), full, L.toBool(3)))
  1

proc registerStorageNetwork*(L: PState) =
  L.register("nativeStorageWorksite", luaStorageWorksite)
  L.register("nativeStorageDepositPreference", luaStorageDepositPreference)
  L.register("nativeOrdinaryDepositWorksite", luaOrdinaryDepositWorksite)
  L.register("nativeStorageOverflowSite", luaStorageOverflowSite)
  L.register("nativeStoragePool", luaStoragePool)
  L.register("nativeLinkStorageOverflow", luaLinkStorageOverflow)
  L.register("nativeStorageExpansionOrder", luaStorageExpansionOrder)
  L.register("nativeStorageCapacityObservation", luaStorageCapacityObservation)
  L.register("nativeReachedStorageCapacity", luaReachedStorageCapacity)
