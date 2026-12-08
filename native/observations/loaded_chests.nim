## Count ordinary loaded-chest observations from the actual server inventory.

import
  std/[options, strutils, tables],
  jsony,
  ../wire_fields,
  ./host_version

type
  ItemCounts = OrderedTable[string, int64]

  LoadedChestSnapshot* = object
    ok*: bool
    complete*: Option[bool]
    observed_containers*: Option[int]
    items*: Option[ItemCounts]

  ItemRegistrySnapshot* = object
    ok*: bool
    registered_item*: Option[bool]

  LoadedChestRead* = object
    item*: string
    inventories*: LoadedChestSnapshot
    registry*: ItemRegistrySnapshot

  ChestStock* = object
    ok*, complete*: bool
    observed_at_tick*: int64
    observed_containers*: int
    item*, minecraft_version*, known_counts_scope*: string
    known_counts*: ItemCounts
    item_breakdown*: Option[ItemCounts]
    counts*: Option[ItemCounts]

  ChestStockFailure* = object
    ok*, complete*: bool
    error*: string
    invalid_query*: Option[bool]

  ChestRegistryFailure = object
    ok, complete: bool
    item, error: string
    counts: Option[ItemCounts]

  LoadedStockKind = enum
    successfulStock, stockFailure, registryFailure

  LoadedStockAnswer* = object
    case kind: LoadedStockKind
    of successfulStock: stock: ChestStock
    of stockFailure: failure: ChestStockFailure
    of registryFailure: registry: ChestRegistryFailure

proc dumpHook(text: var string, stock: ChestStock) =
  ## Keep absent breakdowns out of count replies and emit null for a partial total.
  text.dumpPresent(stock, ["counts"])

proc dumpHook(text: var string, failure: ChestStockFailure) =
  ## Omit the invalid-query marker for world-read failures.
  text.dumpPresent(failure)

proc loadedStock(snapshot: LoadedChestSnapshot, wanted: string, tick: int64, registered: bool):
    tuple[stock: ChestStock, failure: ChestStockFailure] =
  ## Preserve incomplete views and distinguish an invalid item from zero stock.
  if not snapshot.ok or snapshot.items.isNone or snapshot.observed_containers.get(-1)<0 or snapshot.complete.isNone:
    result.failure.error = "the server did not return the loaded chest inventories"
    return
  let items = snapshot.items.get()
  for _, quantity in items:
    if quantity < 0:
      result.failure.error = "the server returned an invalid chest quantity"
      return
  if not registered:
    result.failure = ChestStockFailure(invalid_query: some(true), error: "ask for a specific item or pickaxes")
    return
  let checked = snapshot.observed_containers.get()
  let complete = snapshot.complete.get()
  var
    totals: ItemCounts
    breakdown: Option[ItemCounts]
  if checked > 0 or complete:
    case wanted
    of "pickaxes", "logs", "planks", "wood", "fuel", "axes", "shovels", "swords":
      var
        count: int64
        kinds: ItemCounts
      for id, quantity in items:
        if quantity > 0:
          if quantity > int64.high - count:
            result.failure.error = "the server returned an invalid chest quantity"
            return
          count += quantity
          kinds[id] = quantity
      totals[wanted] = count
      breakdown = some(kinds)
    of "seeds":
      for id, quantity in items:
        if id.endsWith("_seeds") and quantity > 0: totals[id] = quantity
    of "": totals = items
    else: totals[wanted] = items.getOrDefault(wanted)
  result.stock = ChestStock(ok: true, complete: complete, observed_at_tick: tick, observed_containers: checked,
    item: wanted, minecraft_version: minecraftVersion(), known_counts_scope: "all loaded server chests",
    known_counts: totals, item_breakdown: breakdown, counts: (if complete: some(totals) else: none(ItemCounts)))

proc loadedStockAnswer*(read: LoadedChestRead, validateItem: bool, tick: int64): LoadedStockAnswer =
  ## Preserve actual totals or the precise source of an unavailable stock read.
  if validateItem and (not read.registry.ok or read.registry.registered_item.isNone):
    return LoadedStockAnswer(kind: registryFailure,
      registry: ChestRegistryFailure(item: read.item, error: "item registry validation is unavailable"))
  let response = loadedStock(read.inventories, read.item, tick, read.registry.registered_item.get(not validateItem))
  if response.stock.ok: LoadedStockAnswer(kind: successfulStock, stock: response.stock)
  else: LoadedStockAnswer(kind: stockFailure, failure: response.failure)

proc usable*(answer: LoadedStockAnswer): bool =
  ## A count or a definitive invalid item is usable as evidence.
  answer.kind == successfulStock or (answer.kind == stockFailure and answer.failure.invalid_query.get(false))

proc dumpHook*(wire: var string, answer: LoadedStockAnswer) =
  ## Emit the established response shape for each answer kind.
  case answer.kind
  of successfulStock: wire.dumpHook(answer.stock)
  of stockFailure: wire.dumpHook(answer.failure)
  of registryFailure: wire.dumpHook(answer.registry)
