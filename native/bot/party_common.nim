## Shared RPG Party Mode constants, gear/role normalization, formation ranking, and escape helpers.

import
  std/[math, options, strutils],
  ./types

const
  PartyWeapons* = [
    "netherite_sword", "diamond_sword", "trident", "iron_sword", "stone_sword", "wooden_sword",
    "netherite_axe", "diamond_axe", "iron_axe", "stone_axe", "wooden_axe"
  ]
  PartyArrowItems* = ["arrow", "spectral_arrow", "tipped_arrow"]
  PartySafeFoods* = [
    "enchanted_golden_apple", "golden_apple", "golden_carrot", "cooked_beef", "cooked_porkchop",
    "cooked_mutton", "cooked_salmon", "cooked_cod", "cooked_chicken", "baked_potato", "bread"
  ]
  PartyArmorSuffixes* = ["_helmet", "_chestplate", "_leggings", "_boots"]
  PartyLeashDist* = 11.0
  PartyFormationMin* = 3.2
  PartyFormationMax* = 5.2
  PartyRetreatHealth* = 6.0

proc normalizePartyRole*(raw: string): string =
  ## Map friendly role names to canonical party roles (vanguard, scout, quartermaster, buddy).
  let s = raw.strip().toLowerAscii().replace(' ', '_')
  if s in ["vanguard", "bodyguard", "guard", "tank", "protector", "escort", "fighter", "combat"]:
    "vanguard"
  elif s in ["scout", "torchbearer", "torch", "torches", "lookout", "explorer", "light"]:
    "scout"
  elif s in ["quartermaster", "mule", "pack_mule", "pack", "support", "hauler", "loot", "supplies"]:
    "quartermaster"
  else:
    "buddy"

proc normalizePartyGoal*(raw: string): string =
  ## Map friendly goal names to canonical party objectives (escort, mine_assist, explore, point_assist).
  let s = raw.strip().toLowerAscii().replace(' ', '_')
  if s in ["mine_assist", "mine", "mining", "diamonds", "diamond", "iron", "ore", "ores", "cave"]:
    "mine_assist"
  elif s in ["explore", "exploring", "adventure", "travel", "village", "fortress"]:
    "explore"
  elif s in ["point_assist", "point", "build", "help"]:
    "point_assist"
  else:
    "escort"

proc normalizeOrePattern*(raw: string): string =
  ## Map an ore name like "diamond" or "iron" to a findBlocks pattern.
  var clean = raw.strip().toLowerAscii().replace(' ', '_')
  clean.removePrefix("minecraft:")
  case clean
  of "", "diamond", "diamonds", "diamond_ore": "diamond_ore"
  of "iron", "iron_ore", "raw_iron": "iron_ore"
  of "gold", "gold_ore", "raw_gold": "gold_ore"
  of "coal", "coal_ore": "coal_ore"
  of "copper", "copper_ore": "copper_ore"
  of "lapis", "lapis_ore": "lapis_ore"
  of "redstone", "redstone_ore": "redstone_ore"
  of "ancient_debris", "debris", "netherite": "ancient_debris"
  else: clean

proc findPartyWeapon*(view: ActorView): int =
  ## Select the best carried melee weapon slot, or -1.
  for w in PartyWeapons:
    let s = view.findSlot(w)
    if s >= 0: return s
  -1

proc partyWeaponCooldownTicks*(view: ActorView): int64 =
  ## Full vanilla 1.20.1 attack recharge duration (in ticks) for the held/best carried weapon.
  var held = ""
  for e in view.inventory:
    if e.slot == view.selectedSlot:
      held = e.item
      break
  if held == "":
    let s = findPartyWeapon(view)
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

proc hasPartyBowAndArrows*(view: ActorView, hasLoyaltyTrident = false): bool =
  ## True when carrying a Bow or Crossbow with arrows, or a Loyalty-enchanted Trident.
  if view.findSlot("bow") >= 0 or view.findSlot("crossbow") >= 0:
    for a in PartyArrowItems:
      if view.findSlot(a) >= 0: return true
  if hasLoyaltyTrident and view.findSlot("trident") >= 0:
    return true
  false

proc isPartyArmed*(view: ActorView, hasLoyaltyTrident = false): bool =
  ## True when carrying a melee weapon or ranged weapon (bow/crossbow+arrows or Loyalty trident).
  findPartyWeapon(view) >= 0 or hasPartyBowAndArrows(view, hasLoyaltyTrident)

proc hasPartyArmor*(view: ActorView): bool =
  ## True when carrying unequipped armor in main inventory.
  for e in view.inventory:
    for suf in PartyArmorSuffixes:
      if e.item.endsWith(suf): return true
  false

proc hasPartyFood*(view: ActorView): bool =
  ## True when carrying any safe edible food item.
  for f in PartySafeFoods:
    if view.findSlot(f) >= 0: return true
  false

proc partyAimY*(t: HostileEntry): float64 =
  ## Aim cleanly at torso/center-mass: never stare at Enderman eyes, and aim low for Silverfish/Endermites/Slimes/Cave Spiders/Babies.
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

proc isPartyShieldUseful*(t: HostileEntry): bool =
  ## True when offhand shield blocks this hostile's attacks (never against axe wielders, Witches, Evokers, or armored bosses).
  (t.ranged or t.kind in ["ravager", "zoglin"]) and not t.axeWielder and t.kind != "witch" and t.kind != "evoker" and
    not (t.kind in ["wither", "ender_dragon"] and t.projectileImmune)

iterator partyMembers*(view: ActorView): PlayerInfo =
  ## Yield human players and other live Wayfolk companions so multi-bot parties can form up
  ## without polluting human-only `view.players` safety checks.
  for p in view.players: yield p
  for c in view.companions: yield c

proc partyCompanionRank*(view: ActorView, leaderName: string, leaderX, leaderZ: float64): tuple[rank, count: int] =
  ## Deterministic formation rank among nearby fellow companions escorting the same leader (0 = left, 1 = right, ...).
  ## Sort by current bearing around the leader first so flanking bots fan out to their nearest shoulder
  ## instead of crossing head-on through each other based on name order.
  ## Unrelated bystander players or non-party bots never perturb escort formation rank.
  let myAngle = arctan2(view.z - leaderZ, view.x - leaderX)
  var rank = 0
  var count = 1
  for p in view.companions:
    if p.id == view.entityId or not p.inSameParty: continue
    if leaderName != "" and p.name.cmpIgnoreCase(leaderName) == 0: continue
    if dist2(p.x, p.z, leaderX, leaderZ) <= 14.0:
      inc count
      let pa = arctan2(p.z - leaderZ, p.x - leaderX)
      if pa < myAngle - 0.05 or
          (abs(pa - myAngle) <= 0.05 and (p.name.cmpIgnoreCase(view.name) < 0 or
            (p.name.cmpIgnoreCase(view.name) == 0 and p.id < view.entityId))):
        inc rank
  (rank, count)

proc findLeader*(view: ActorView, leaderName: string): Option[PlayerInfo] =
  ## Locate the party leader among nearby players or fellow Wayfolk bots.
  for p in partyMembers(view):
    if leaderName == "" or p.name.cmpIgnoreCase(leaderName) == 0:
      return some(p)
  none(PlayerInfo)

proc choosePartyRetreatYaw*(view: ActorView, wantX, wantZ: float64): float32 =
  ## Pick the safest retreat yaw aligned with (wantX, wantZ), strictly staying inside safeDirMask on bridges/ledges.
  chooseSafeDirectionYaw(view, wantX, wantZ)

proc partyCreeperEscapeVec*(view: ActorView, cx, cz: float64, leaderOpt: Option[PlayerInfo]): tuple[x, z: float64] =
  ## Compute an escape direction away from a creeper AND away from both the party leader and structures.
  var awayX = view.x - cx
  var awayZ = view.z - cz
  if abs(awayX) + abs(awayZ) < 0.05:
    awayX = 1.0
    awayZ = 0.0
  else:
    let n = hypot(awayX, awayZ)
    awayX /= n
    awayZ /= n

  # Never drag a creeper into the party leader!
  if leaderOpt.isSome:
    let lp = leaderOpt.get()
    let lx = view.x - lp.x
    let lz = view.z - lp.z
    let ln = hypot(lx, lz)
    if ln > 0.05 and ln <= 14.0:
      let ux = lx / ln
      let uz = lz / ln
      let align = awayX * ux + awayZ * uz
      if align < -0.25:
        # Bot is between creeper and leader: peel perpendicularly so the creeper is lured away from both!
        let px = -awayZ
        let pz = awayX
        let side = if (px * ux + pz * uz) >= 0.0: 1.0 else: -1.0
        awayX = awayX * 0.4 + px * side * 1.1
        awayZ = awayZ * 0.4 + pz * side * 1.1
      else:
        awayX = awayX * 1.3 + ux * 0.85
        awayZ = awayZ * 1.3 + uz * 0.85

  # Also steer clear of base structures/chests and nearby party teammates.
  if view.nearStructure:
    let sn = hypot(view.structDx, view.structDz)
    if sn > 0.05:
      let sx = -view.structDx / sn
      let sz = -view.structDz / sn
      let align = awayX * sx + awayZ * sz
      if align < -0.35:
        let p1x = -awayZ
        let p1z = awayX
        let p2x = awayZ
        let p2z = -awayX
        let s1 = p1x * sx + p1z * sz
        let s2 = p2x * sx + p2z * sz
        let px = if s2 > s1: p2x else: p1x
        let pz = if s2 > s1: p2z else: p1z
        awayX = sx * 0.25 + px * 1.0
        awayZ = sz * 0.25 + pz * 1.0
      else:
        awayX = awayX * 1.3 + sx * 0.8
        awayZ = awayZ * 1.3 + sz * 0.8

  for p in partyMembers(view):
    if p.id == view.entityId: continue
    if leaderOpt.isSome and p.id == leaderOpt.get().id: continue
    let tx = view.x - p.x
    let tz = view.z - p.z
    let tn = hypot(tx, tz)
    if tn > 0.05 and tn <= 5.5:
      awayX += (tx / tn) * 0.45
      awayZ += (tz / tn) * 0.45

  (awayX, awayZ)
