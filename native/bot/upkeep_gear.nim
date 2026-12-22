## Equipment and food classification shared by upkeep planning and execution.

import
  std/strutils,
  ./types

const
  UpkeepCookedFoods* = [
    "cooked_beef", "cooked_porkchop", "cooked_mutton", "cooked_salmon", "cooked_cod",
    "cooked_chicken", "cooked_rabbit", "baked_potato", "bread", "golden_carrot", "pumpkin_pie"
  ]

proc upkeepArmorTier*(item: string): int =
  ## Material tier for worn/carried armor (0=none, 1=leather, 2=gold/chain, 3=iron/turtle, 4=diamond, 5=netherite).
  if item.startsWith("netherite_"): 5
  elif item.startsWith("diamond_"): 4
  elif item.startsWith("iron_") or item == "turtle_helmet": 3
  elif item.startsWith("chainmail_") or item.startsWith("golden_"): 2
  elif item.startsWith("leather_"): 1
  else: 0

proc upkeepWeaponTier*(item: string): int =
  ## Combat weapon tier so baseline kit prep never downgrades existing diamond/netherite/iron weapons.
  case item
  of "netherite_sword": 5
  of "diamond_sword", "netherite_axe": 4
  of "iron_sword", "diamond_axe", "trident": 3
  of "stone_sword", "iron_axe": 2
  of "wooden_sword", "golden_sword", "stone_axe": 1
  else: 0

proc bestCarriedWeaponTier*(view: ActorView): int =
  ## Find the highest combat weapon tier in the carried inventory.
  for e in view.inventory:
    let t = upkeepWeaponTier(e.item)
    if t > result: result = t

proc isNearlyBroken*(damage, maxDamage: int, enchanted: bool): bool =
  ## True when an unenchanted damageable combat item has <= 15% remaining durability (or <= 2 uses left).
  if enchanted or maxDamage <= 0: return false
  let rem = max(0, maxDamage - damage)
  (rem * 100 <= maxDamage * 15) or rem <= 2

proc isLowDurability*(damage, maxDamage: int, pct = 25): bool =
  ## True when a damageable item has less than `pct`% of its max durability remaining.
  maxDamage > 0 and max(0, maxDamage - damage) * 100 < maxDamage * pct

proc findFreshWeaponSlot*(view: ActorView, excludeSlot: int): int =
  ## Return the best carried sword slot other than `excludeSlot` (used to swap a freshly crafted/pulled sword to slot 0).
  const swords = ["netherite_sword", "diamond_sword", "iron_sword", "stone_sword"]
  for sName in swords:
    for e in view.inventory:
      if e.item == sName and e.count > 0 and e.slot != excludeSlot:
        return e.slot
  -1

proc countCarriedCookedFood*(view: ActorView): int =
  ## Count the carried foods eligible for the upkeep stock target.
  for e in view.inventory:
    if e.item in UpkeepCookedFoods or e.item in ["golden_apple", "enchanted_golden_apple"]:
      result += e.count

proc hasCarriedArmorForSlot*(view: ActorView, slotIdx: int): bool =
  ## Report whether the inventory contains armor for this equipment slot.
  let suf = case slotIdx
    of 0: "_helmet"
    of 1: "_chestplate"
    of 2: "_leggings"
    else: "_boots"
  for e in view.inventory:
    if e.item.endsWith(suf) and e.count > 0:
      return true
  false
