## Combine ordinary carried stock, loaded supplies and active recipe holds.

import
  std/[options, tables]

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

proc carriedStock*(entries: openArray[CarriedStockEntry]): CarriedStock =
  ## Count the ordinary items without interpreting missing metadata as a named copy.
  for entry in entries:
    discard result.counts.mgetOrPut(entry.item, 0)
    if entry.ordinary.isNone: result.unverified[entry.item] = true
    elif entry.ordinary.get(): result.counts[entry.item] += entry.count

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
