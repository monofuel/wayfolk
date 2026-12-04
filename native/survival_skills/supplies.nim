## Survival equipment and meal decisions over the actor's observed carried stock.

import
  std/[options, tables],
  ../storage_skills

type
  Provision* = object
    slot*, count*, nutrition*: int
    item*: string
    custom*, reserved*, healthy*: bool

  Meals* = object
    slot*: Option[int]
    total*: int
    counts*: Table[string, int]

  ArmorPiece* = object
    slot*, part*: string

const WeaponTiers = ["netherite", "diamond", "iron", "stone", "golden", "wooden"]
const Armor = [ArmorPiece(slot: "head", part: "helmet"), ArmorPiece(slot: "chest", part: "chestplate"),
  ArmorPiece(slot: "legs", part: "leggings"), ArmorPiece(slot: "feet", part: "boots")]

proc armorOrder*(carried: openArray[Provision]): seq[ArmorPiece] =
  ## Equip already carried pieces first so they free their inventory slots.
  var waiting: seq[ArmorPiece]
  for piece in Armor:
    var ready = false
    for stack in carried:
      if stack.healthy and stack.item == "iron_" & piece.part:
        ready = true
        break
    if ready: result.add piece
    else: waiting.add piece
  result.add waiting

proc chooseWeapon*(carried: openArray[Provision]): Option[int] =
  ## Prefer healthy ordinary swords, then healthy axes, ordered by material tier.
  for kind in ["sword", "axe"]:
    for tier in WeaponTiers:
      let item = tier & "_" & kind
      for stack in carried:
        if stack.healthy and not stack.reserved and not stack.custom and stack.item == item:
          return some(stack.slot)

proc carriedMeals*(carried: openArray[Provision], deficit: Option[int], healing: bool): Meals =
  ## Count actual ordinary unreserved meals and choose one matching current hunger.
  var best = int.high
  for item in PreparedMeals:
    for stack in carried:
      if stack.item != item or stack.reserved or stack.custom or stack.nutrition <= 0: continue
      result.counts.mgetOrPut(item, 0) += stack.count
      result.total += stack.count
      if deficit.isSome and stack.nutrition > deficit.get() and not healing: continue
      let score = if deficit.isSome: abs(deficit.get() - stack.nutrition) else: -stack.count
      if score < best:
        result.slot = some(stack.slot)
        best = score

proc retainMeals*(carried: Meals, requested: int): Table[string, int] =
  ## Preserve the existing meal order when keeping food for survival.
  var left = requested
  for item in PreparedMeals:
    let count = min(left, carried.counts.getOrDefault(item))
    if count > 0:
      result[item] = count
      left -= count
