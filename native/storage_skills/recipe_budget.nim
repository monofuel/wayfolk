## Combine ordinary carried stock, loaded supplies and active recipe holds.

import
  std/[options, sets, strutils, tables]

type
  CarriedStockEntry* = object
    item*: string
    count*: int
    ordinary*: Option[bool]

  CarriedStock* = object
    counts*: Table[string, int]
    unverified*: Table[string, bool]

  RecipeStock* = object
    carried*, stored*, retained*: int

  RecipeReserveMode* = enum reserveCarried, reserveCombined, reserveTool

  RequestRecipeBudget* = object
    available*: Table[string, int]
    names*: Table[string, bool]

  WorkshopStockBalance* = object
    available*, keepStored*: int

  CharcoalLogChoice* = object
    item*, issue*: string
    count*: int

proc carriedStock*(entries: openArray[CarriedStockEntry]): CarriedStock =
  ## Count the ordinary items without interpreting missing metadata as a named copy.
  for entry in entries:
    discard result.counts.mgetOrPut(entry.item, 0)
    if entry.ordinary.isNone: result.unverified[entry.item] = true
    elif entry.ordinary.get(): result.counts[entry.item] += entry.count

proc workshopStockBalance*(ordinary, retained: int): WorkshopStockBalance =
  ## Keep any part of the reserve that is not already carried in the loaded stock.
  WorkshopStockBalance(available: max(0, ordinary - retained), keepStored: max(0, retained - ordinary))

proc charcoalCarriedLogs*(entries: openArray[CarriedStockEntry]; wanted: int;
    reserve: proc(item: string): Option[int]): CharcoalLogChoice =
  ## Choose the largest observed unreserved log family, keeping the first carried family on ties.
  let stock = carriedStock(entries)
  var seen: HashSet[string]
  for entry in entries:
    let item = entry.item
    if not item.endsWith("_log") or item in seen: continue
    seen.incl item
    if stock.unverified.getOrDefault(item):
      return CharcoalLogChoice(issue: "the ordinary carried logs are unverified")
    let retained = reserve(item)
    if retained.isNone:
      return CharcoalLogChoice(issue: "the ordinary carried logs are unverified")
    let usable = workshopStockBalance(stock.counts.getOrDefault(item), retained.get()).available
    if usable > result.count: result = CharcoalLogChoice(item: item, count: usable)
  result.count = min(wanted, result.count)

proc recipeReserveMode*(kind: string; tool: bool): RecipeReserveMode =
  ## Retain the existing recipe scope when applying material holds.
  if tool: reserveTool
  elif kind in ["pasture", "craft", "portal"]: reserveCombined
  else: reserveCarried

proc workingStockFloor*(item: string): int =
  ## Keep these loose supplies during routine storage and background production.
  case item
  of "dirt", "wheat_seeds": 8
  of "torch": 4
  else: 0

proc recipeStockBudget*(stocks: Table[string, RecipeStock]; mode: RecipeReserveMode): Table[string, int] =
  ## For each ingredient, keep the required amount outside the spendable budget.
  for item, stock in stocks:
    result[item] = case mode
      of reserveCarried: max(0, stock.carried - stock.retained) + stock.stored
      of reserveCombined, reserveTool: max(0, stock.carried + stock.stored - stock.retained)

proc stationMaterialBudget*(available, prior: Table[string, int]): Table[string, int] =
  ## Leave the original recipe's held ingredients outside the station's spending plan.
  for item, count in available:
    result[item] = max(0, count - prior.getOrDefault(item))

proc restoreStationMaterials*(projected, available, prior: Table[string, int]): Table[string, int] =
  ## Restore only the portion of prior holds actually available to the following recipe.
  result = projected
  for item, count in prior:
    result.mgetOrPut(item, 0) += min(count, available.getOrDefault(item))

proc fieldFurnaceMaterialBudget*(carried: openArray[CarriedStockEntry]; loaded: Table[string, int];
    retained: proc(item: string): int): Table[string, int] =
  ## Pool loaded stock and the confirmed ordinary carried slots before applying current commitments.
  var stocks: Table[string, RecipeStock]
  for item, count in loaded:
    stocks[item] = RecipeStock(stored: count)
  for slot in carried:
    if slot.ordinary == some(true):
      stocks.mgetOrPut(slot.item, RecipeStock()).carried += slot.count
  for item, stock in stocks.mpairs:
    stock.retained = retained(item)
  recipeStockBudget(stocks, reserveCombined)

proc requestRecipeBudget*(carried: CarriedStock; loaded: Table[string, int]; output: string;
    mode: RecipeReserveMode; retained: proc(item: string): int): Option[RequestRecipeBudget] =
  ## Budget all observed ingredient names except this output, preserving unknown carried metadata.
  var budget: RequestRecipeBudget
  for item in carried.counts.keys:
    budget.names[item] = true
  for item in loaded.keys:
    budget.names[item] = true
  budget.names.del(output)
  var stocks: Table[string, RecipeStock]
  for item in budget.names.keys:
    if carried.unverified.getOrDefault(item): return
    stocks[item] = RecipeStock(carried: carried.counts.getOrDefault(item),
      stored: loaded.getOrDefault(item), retained: retained(item))
  budget.available = recipeStockBudget(stocks, mode)
  some(budget)
