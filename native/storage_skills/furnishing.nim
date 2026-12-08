## Keep the exact carried ordinary supply distinct from other accepted furniture.

import
  std/options,
  ../tool_skills

type
  FixtureStock* = object
    ordinary*, total*: int

  FixtureMark* = object
    baseline*, owed*: int
    ordinaryBaseline*: Option[int]

  FurnishStock* = object
    key*, item*, sig*: string
    all*, plain*, left*: int
    ordinaryHeld*, reserve*: Option[int]

  FurnishPlan* = object
    receipt*: FurnishStock
    changed*: bool
    enough*, held*, missingReserve*, floor*, ordinaryFloor*: int

  FurnishSettlement* = object
    target*, held*: int
    problem*: string

proc fixtureStock*(inventory: openArray[ObservedTool], item: string): Option[FixtureStock] =
  ## Count both the ordinary copies and all copies needed by older receipts.
  let named = "minecraft:" & item
  var stock: FixtureStock
  for row in inventory:
    if row.item notin [item, named]: continue
    if row.durability.custom.isNone or row.count.isNone: return
    let count = row.count.get()
    stock.total += count
    if not row.durability.custom.get(): stock.ordinary += count
  some(stock)

proc furnishPlan*(before: Option[FurnishStock], key, item: string, want: int,
    stock: FixtureStock, marks: openArray[FixtureMark], reserved: int): FurnishPlan =
  ## Retain the initial observation while the same accepted inventory holds apply.
  var sig = ""
  for mark in marks:
    let ordinary = if mark.ordinaryBaseline.isSome: $mark.ordinaryBaseline.get() else: "nil"
    sig.add $mark.baseline & ":" & $mark.owed & ":" & ordinary & ";"
  result.changed = before.isNone
  if before.isSome:
    let receipt = before.get()
    result.changed = receipt.key != key or receipt.item != item or receipt.sig != sig
    if not result.changed: result.receipt = receipt
  if result.changed:
    result.receipt = FurnishStock(key: key, item: item, sig: sig, all: stock.total,
      plain: stock.ordinary, left: want)
  let receipt = result.receipt
  var owned = 0
  for mark in marks:
    result.floor = max(result.floor, min(receipt.all, mark.baseline + mark.owed))
    if mark.ordinaryBaseline.isSome:
      result.ordinaryFloor = max(result.ordinaryFloor, min(receipt.plain, mark.ordinaryBaseline.get() + mark.owed))
    owned += max(0, min(mark.owed, receipt.all - mark.baseline))
  result.held = min(stock.ordinary, owned)
  result.missingReserve = max(0, reserved - result.held)
  result.enough = max(0, min(stock.total - result.floor, stock.ordinary - max(result.ordinaryFloor, result.held)))

proc furnishTarget*(want: int, stock: FixtureStock, usable, moved, uncovered: int): tuple[target, held: int] =
  ## Cover the true deficit after ordinary withdrawals and unresolved holds.
  let spendable = max(0, usable + moved - uncovered)
  (want + stock.total - spendable, max(0, stock.ordinary - spendable))

proc settleFurnishStock*(current, expected: Option[FurnishStock], stock: FixtureStock;
    before, want, usable, moved, uncovered: int): FurnishSettlement =
  ## Only a fresh ordinary count and the same outstanding batch settle a withdrawal.
  if current.isNone or current != expected:
    return FurnishSettlement(problem: "the furnishing material checkpoint changed")
  if stock.ordinary < before + moved:
    return FurnishSettlement(problem: "stored " & current.get().item & " changed during withdrawal; preserving custom items")
  (result.target, result.held) = furnishTarget(want, stock, usable, moved, uncovered)

proc finishFurnishStock*(current: Option[FurnishStock], key, item: string): bool =
  ## A zero-demand observation can release only the same fixture batch.
  current.isSome and current.get().key == key and current.get().item == item

proc capacityFurnishAvailable*(current: Option[FurnishStock], key: string): bool =
  ## An unfinished building's materials keep their original purpose.
  current.isNone or current.get().left <= 0 or finishFurnishStock(current, key, "chest")

proc capacityFurnishReady*(current, expected: Option[FurnishStock], key: string, stock: FixtureStock,
    target: Option[int]): bool =
  ## Require the same owned ordinary chest allocation before choosing a slot.
  current == expected and finishFurnishStock(current, key, "chest") and current.get().left > 0 and
    target.isSome and stock.total >= target.get() and stock.ordinary > 0

proc furnishPlacementFloor*(current, expected: Option[FurnishStock]; key, item: string;
    reserved: int): Option[int] =
  ## Keep the original reservation through approach, aim and slot retries.
  if current != expected: return
  if current.isNone: return some(reserved)
  let batch = current.get()
  if batch.key != key or batch.item != item: return
  if batch.ordinaryHeld.isNone: return some(reserved)
  some(batch.ordinaryHeld.get() + max(0, reserved - batch.reserve.get(0)))

proc furnishPlacementLeft*(current, expected: Option[FurnishStock]; key, item: string): Option[int] =
  ## Retire a single fixture only after its actual placement was acknowledged.
  if current == expected and finishFurnishStock(current, key, item) and current.get().left > 0:
    result = some(current.get().left - 1)
