## Shared constants, gear checks, targeting, and retreat helpers for combat modules.

import
  std/[math, strutils],
  ./types

const
  Weapons* = [
    "netherite_sword", "diamond_sword", "trident", "iron_sword", "stone_sword", "wooden_sword",
    "netherite_axe", "diamond_axe", "iron_axe", "stone_axe", "wooden_axe"
  ]
  ArmorSuffixes* = ["_helmet", "_chestplate", "_leggings", "_boots"]
  GoldArmor* = ["golden_boots", "golden_helmet", "golden_leggings", "golden_chestplate"]
  ArrowItems* = ["arrow", "spectral_arrow", "tipped_arrow"]
  SafeFoods* = [
    "enchanted_golden_apple", "golden_apple", "golden_carrot", "cooked_beef", "cooked_porkchop",
    "cooked_mutton", "cooked_salmon", "cooked_cod", "cooked_chicken", "cooked_rabbit",
    "baked_potato", "bread", "pumpkin_pie", "apple", "carrot", "melon_slice", "sweet_berries",
    "glow_berries", "dried_kelp", "cookie", "beetroot", "beetroot_soup", "mushroom_stew", "rabbit_stew"
  ]
  RetreatHealth* = 8.0
  CreeperDangerDist* = 9.5
  CreeperSafeDist* = 14.0
  EngageRadius* = 15.0

proc findBestWeaponSlot*(view: ActorView): int =
  ## Return inventory slot of the best carried melee weapon, or -1 if unarmed.
  for w in Weapons:
    let s = view.findSlot(w)
    if s >= 0: return s
  -1

proc weaponCooldownTicks*(view: ActorView): int64 =
  ## Return full vanilla 1.20.1 attack recharge duration (in game ticks) for the best carried/held weapon.
  var held = ""
  for e in view.inventory:
    if e.slot == view.selectedSlot:
      held = e.item
      break
  if held == "":
    let s = findBestWeaponSlot(view)
    if s >= 0:
      for e in view.inventory:
        if e.slot == s:
          held = e.item
          break
  if held.endsWith("_sword"): 13
  elif held in ["wooden_axe", "stone_axe"]: 25
  elif held == "iron_axe": 23
  elif held.endsWith("_axe"): 20
  elif held == "trident": 19
  else: 6

proc hasCarriedArmor*(view: ActorView): bool =
  ## Return true when carrying any armor piece in main inventory.
  for entry in view.inventory:
    for suf in ArmorSuffixes:
      if entry.item.endsWith(suf):
        return true
  false

proc hasCarriedGoldArmor*(view: ActorView): bool =
  ## Return true when carrying any gold armor piece for Nether Piglin neutrality.
  for g in GoldArmor:
    if view.findSlot(g) >= 0: return true
  false

proc hasBowAndArrows*(view: ActorView, hasLoyaltyTrident = false): bool =
  ## Return true when carrying a Bow or Crossbow with arrows, or a Loyalty-enchanted Trident.
  if view.findSlot("bow") >= 0 or view.findSlot("crossbow") >= 0:
    for a in ArrowItems:
      if view.findSlot(a) >= 0: return true
  if hasLoyaltyTrident and view.findSlot("trident") >= 0:
    return true
  false

proc isArmedForCombat*(view: ActorView, hasLoyaltyTrident = false): bool =
  ## Return true when carrying a melee weapon or a ranged weapon (bow/crossbow+arrows or Loyalty trident).
  findBestWeaponSlot(view) >= 0 or hasBowAndArrows(view, hasLoyaltyTrident)

proc hasGoldenApple*(view: ActorView): bool =
  ## Return true when carrying a golden apple or enchanted golden apple for emergencies.
  view.findSlot("golden_apple") >= 0 or view.findSlot("enchanted_golden_apple") >= 0

proc hasCarriedFood*(view: ActorView): bool =
  ## Return true when carrying any safe edible food item.
  for f in SafeFoods:
    if view.findSlot(f) >= 0: return true
  false

proc targetAimY*(t: HostileEntry): float64 =
  ## Aim cleanly at torso/center-mass: never stare at Enderman eyes (y+2.55), and aim low for Silverfish/Endermites/Slimes/Cave Spiders/Babies.
  if t.kind == "enderman":
    return t.y + 1.0
  if t.kind == "wither":
    return t.y + 1.4
  if t.kind == "ender_dragon":
    return t.y + 2.0
  if t.kind in ["silverfish", "endermite"] or (t.height > 0.05 and t.height <= 0.45):
    let h = if t.height > 0.1: t.height else: 0.3
    return t.y + max(0.12, h * 0.5)
  if t.kind in ["slime", "magma_cube"]:
    let h = if t.height > 0.1: t.height else: 1.0
    return t.y + max(0.22, h * 0.45)
  let h = if t.height > 0.1: t.height else: (if t.baby: 0.98 else: 1.8)
  t.y + max(0.28, h * 0.55)

proc meleeReachFor*(t: HostileEntry): float64 =
  ## Vanilla-accurate center-to-center melee reach accounting for wide/tiny hitboxes (Large Slimes, Hoglins, Zoglins, Shulkers, Silverfish).
  if t.kind == "shulker":
    return 3.2
  if t.kind == "wither":
    return 3.95
  if t.kind == "ender_dragon":
    return 2.7 + min(8.5, max(1.5, t.width * 0.5))
  if t.kind in ["silverfish", "endermite"]:
    return 3.15
  if t.kind in ["phantom", "vex", "drowned"]:
    return 3.1
  let halfW = if t.width > 0.6: t.width * 0.5 else: 0.3
  min(3.95, 2.7 + halfW)

proc hasNonCreeperHostile*(hostiles: seq[HostileEntry]): bool =
  for h in hostiles:
    if h.kind != "creeper": return true
  false

proc chooseSafeRetreatYaw*(view: ActorView, wantX, wantZ: float64): float32 =
  ## Pick the safest retreat yaw aligned with (wantX, wantZ), strictly staying inside safeDirMask on bridges/ledges.
  chooseSafeDirectionYaw(view, wantX, wantZ)

proc hasOpenEscapeDir*(view: ActorView, wantX, wantZ: float64): bool =
  ## True when at least one grid-safe direction moves away from or perpendicular to a threat (not dead-ended).
  if view.safeDirMask == 0'u8: return false
  let norm = hypot(wantX, wantZ)
  if norm < 0.05: return true
  let dx = wantX / norm
  let dz = wantZ / norm
  const compassDirs = [
    (0.0, 1.0), (-0.7071, 0.7071), (-1.0, 0.0), (-0.7071, -0.7071),
    (0.0, -1.0), (0.7071, -0.7071), (1.0, 0.0), (0.7071, 0.7071)
  ]
  for i, d in compassDirs:
    if (view.safeDirMask and (1'u8 shl i)) == 0'u8: continue
    if d[0] * dx + d[1] * dz >= -0.25:
      return true
  false


proc finishCombat*(task: var BotTask, ok: bool, msg: string) =
  ## Finish hostile defense with an honest summary.
  task.finished = true
  task.ok = ok
  task.message = msg

proc pickBestTarget*(hostiles: seq[HostileEntry], view: ActorView): HostileEntry =
  ## Prioritize swelling/close/charged creepers, creepers near structures, hostiles attacking Villagers,
  ## Evokers (before Vexes), Witches (burst priority), then nearest non-creeper non-vex hostile.
  for h in hostiles:
    if h.kind == "creeper" and (h.swelling or h.distance <= CreeperDangerDist or (h.charged and h.distance <= 20.0)):
      return h
  if view.nearStructure or hasBowAndArrows(view):
    for h in hostiles:
      if h.kind == "creeper" and (h.visible or h.distance <= 8.5 or (view.nearStructure and hasBowAndArrows(view))) and h.distance <= 18.0:
        return h
  for h in hostiles:
    if h.targetingVillager and h.kind != "creeper" and h.distance <= 16.0:
      return h
  for h in hostiles:
    if h.kind == "evoker" and h.distance <= 15.0:
      return h
  for h in hostiles:
    if h.kind == "witch" and h.distance <= 14.0:
      return h
  # Prefer engaging non-creeper, non-vex hostiles first when available.
  for h in hostiles:
    if h.kind != "creeper" and h.kind != "vex":
      return h
  for h in hostiles:
    if h.kind != "creeper":
      return h
  hostiles[0]

