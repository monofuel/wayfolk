## Index possible carried reservations while keeping the original saved rows.

import
  std/sets,
  ../[lua53, lua_fields, lua_values],
  ./request_reservations

proc addItemField(L: PState, row: cint, field: cstring, items: var HashSet[string]) =
  ## Record a saved item string without coercing other values into item names.
  if L.getfield(row, field) == TSTRING: items.incl L.toString(-1)
  L.pop()

proc addStockMap(L: PState, row: cint, field: cstring, items: var HashSet[string]) =
  ## Treat each string key as a possible reservation. The amount is interpreted later.
  if L.getfield(row, field) == TTABLE:
    let stock = L.gettop()
    L.pushnil()
    while L.next(stock) != 0:
      if L.kind(-2) == TSTRING: items.incl L.toString(-2)
      L.pop()
  L.pop()

proc requestItems(L: PState, row: cint): HashSet[string] =
  ## Collect the possible item keys from the saved request's existing receipts.
  L.addItemField(row, "item", result)
  if requestStockKind(L.textField(row, "kind")) == placeChests: result.incl "chest"
  if L.getfield(row, "consolidation") == TTABLE:
    if L.getfield(-1, "batch") == TTABLE: L.addItemField(L.gettop(), "item", result)
    L.pop()
  L.pop()
  for (field, map) in [("toolPreparation".cstring, "reserve".cstring),
      ("materialCraft".cstring, "ingredientReserve".cstring), ("active".cstring, "baseline".cstring)]:
    if L.getfield(row, field) == TTABLE: L.addStockMap(L.gettop(), map, result)
    L.pop()
  for field in ["materials".cstring, "original", "preexisting", "yield", "stored"]:
    L.addStockMap(row, field, result)
  if L.getfield(row, "wood") == TTABLE:
    let wood = L.gettop()
    for field in ["original".cstring, "yield", "stored"]:
      L.addStockMap(wood, field, result)
  L.pop()
  if L.getfield(row, "outputs") == TTABLE:
    let outputs = L.gettop()
    var index = 1
    while L.geti(outputs, index) == TTABLE:
      let output = L.gettop()
      L.addItemField(output, "item", result)
      L.addStockMap(output, "ingredientReserve", result)
      L.pop()
      inc index
    L.pop()
  L.pop()

proc appendRow(L: PState, buckets, row: cint, item: string) =
  ## Append the original table reference, preserving ledger order and identity.
  if L.getfield(buckets, item.cstring) != TTABLE:
    L.pop()
    L.createtable(1, 0)
    L.pushvalue(-1)
    L.setfield(buckets, item.cstring)
  let bucket = L.gettop()
  L.pushvalue(row)
  L.seti(bucket, L.rawLen(bucket).int + 1)
  L.pop()

proc recoveringPost(L: PState, post: cint): bool =
  ## A road-post row contributes only while a relocation recovery is retained.
  if L.getfield(post, "relocation") == TTABLE:
    discard L.getfield(-1, "recovery")
    result = L.toBool(-1)
    L.pop()
  L.pop()

proc luaReservationIndex(L: PState): cint {.cdecl.} =
  ## Build item lookups for one synchronous planning pass without copying or changing receipts.
  L.createtable(0, 0)
  let byItem = L.gettop()
  if L.kind(1) == TTABLE:
    var index = 1
    while L.geti(1, index) == TTABLE:
      let row = L.gettop()
      for item in L.requestItems(row):
        L.appendRow(byItem, row, item)
      L.pop()
      inc index
    L.pop()
  L.createtable(0, 0)
  let posts = L.gettop()
  if L.kind(2) == TTABLE:
    if L.getfield(2, "streetlights") == TTABLE:
      let streetlights = L.gettop()
      var index = 1
      while L.geti(streetlights, index) == TTABLE:
        let post = L.gettop()
        if L.recoveringPost(post):
          L.appendRow(posts, post, "torch")
          if L.getfield(post, "fence") == TSTRING:
            let fence = L.toString(-1)
            if fence != "torch": L.appendRow(posts, post, fence)
          L.pop()
        L.pop()
        inc index
      L.pop()
    L.pop()
  2

proc registerReservationIndex*(L: PState) =
  ## Expose the shared one-pass index to the existing actor storage adapter.
  L.register("nativeReservationIndex", luaReservationIndex)
