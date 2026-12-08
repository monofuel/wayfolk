## Choose mining tools from actual harvest observations and retained preparation.

import
  std/[algorithm, options, strutils, tables],
  ../tool_skills

type
  MiningToolKind* = object
    kind*: string
    stocked*: Table[string, bool]
    recipeTiers*: seq[string]

  MiningToolOptions* = object
    allowed*: Table[string, bool]
    kinds*: seq[MiningToolKind]

  MiningRecipe* = object
    item*: string
    upgrade*: Option[bool]

  MiningBootstrap* = object
    recipe*: MiningRecipe
    stocked*: Table[string, bool]

  PilotMiningTool* = object
    item*, preferredAlternative*: string
    retained*: bool

  MiningToolUse* = object
    toolSlot*, damage*, maxDamage*: int
    tool*: string

proc miningToolUse*(slot: int, item: string, count: int, plain: bool,
    damage, maximum: Option[int]): Option[MiningToolUse] =
  ## Only a verified ordinary hotbar tool can own a break receipt.
  if slot notin 0..8 or item == "" or count != 1 or not plain or
      damage.isNone or maximum.isNone or damage.get() < 0 or maximum.get() <= damage.get():
    return
  some(MiningToolUse(toolSlot: slot, tool: item, damage: damage.get(), maxDamage: maximum.get()))

proc confirmsMiningUse*(before, observed: MiningToolUse): bool =
  ## Another worn stack or a differently damaged tool cannot confirm this action.
  before.toolSlot == observed.toolSlot and before.tool == observed.tool and
    before.maxDamage == observed.maxDamage and observed.damage == before.damage + 1

proc miningToolOptions*(harvest: openArray[string], upkeep: Table[string, bool]): MiningToolOptions =
  ## Use the observed accepted tools; cheaper ordinary tiers get tried first when adequate.
  var grouped: Table[string, Table[string, bool]]
  for item in harvest:
    result.allowed[item] = true
    let (tier, kind) = toolTier(item)
    if kind != "": grouped.mgetOrPut(kind, default(Table[string, bool]))[tier] = true
  var kinds: seq[string]
  for kind in grouped.keys: kinds.add kind
  kinds.sort()
  for kind in kinds:
    let tiers = grouped[kind]
    var choice = MiningToolKind(kind: kind, stocked: tiers)
    var cheaper = false
    for tier in tiers.keys:
      if upkeep.getOrDefault(tier):
        choice.stocked = upkeep
        cheaper = true
        break
    for tier in ["stone", "wooden", "iron"]:
      if tiers.getOrDefault(tier): choice.recipeTiers.add tier
    if not cheaper and tiers.getOrDefault("diamond"): choice.recipeTiers.add "diamond"
    result.kinds.add choice

proc resumableMiningRecipe*(recipe: MiningRecipe, harvest: openArray[string]): bool =
  ## An interrupted recipe may finish for the observed harvest tools or its wooden prerequisite.
  recipe.item != "" and (recipe.item in harvest or
    (recipe.upgrade.get(false) and recipe.item == "wooden_pickaxe"))

proc miningBootstrap*(kind, tier: string, upgrading: bool): Option[MiningBootstrap] =
  ## Offer one wooden prerequisite when an attempted stone pick needs a lower-tier tool.
  if kind != "pickaxe" or tier != "stone" or upgrading: return
  some(MiningBootstrap(recipe: MiningRecipe(item: "wooden_pickaxe", upgrade: some(true)),
    stocked: {"wooden": true}.toTable))

proc miningRecipeFinished*(target, plainTarget: Option[int], total, plain: int,
    materialReturnPending: bool): bool =
  ## Release ingredients only after the ordinary tool and total are observed and material return is settled.
  not materialReturnPending and target.isSome and plainTarget.isSome and
    plain >= 0 and total >= target.get() and plain >= plainTarget.get()

proc bestMiningTool*(inventory: openArray[ObservedTool], allowed: Table[string, bool],
    minimum, fraction: float): Option[int] =
  ## Save stronger tools when a healthy lower tier can harvest the observed block.
  const order = ["wooden", "stone", "iron", "diamond", "netherite", "golden"]
  var best = int.high
  for stack in inventory:
    if not allowed.getOrDefault(stack.item) or stack.durability.condition(minimum, fraction) != healthy: continue
    let index = order.find(toolTier(stack.item).tier)
    let rank = if index < 0: order.len else: index
    if rank < best:
      best = rank
      result = some(stack.slot)

proc miningToolHotbar*(inventory: openArray[ObservedTool]; source: int): Option[int] =
  ## Keep the chosen tool in the hotbar or swap it into the first empty slot, then the last slot.
  const LastHotbarSlot = 8
  if source notin 0..35: return
  if source <= LastHotbarSlot: return some(source)
  some(inventory.emptyHotbarSlot().get(LastHotbarSlot))

proc carriedMiningSlot*(inventory: openArray[ObservedTool]; harvest: openArray[string];
    outstanding: Table[string, int]; minimum, fraction: float): Option[int] =
  ## Rank adequate tools for which the request ledger reports no outstanding commitment.
  var allowed: Table[string, bool]
  for item in harvest: allowed[item] = outstanding.getOrDefault(item, -1) == 0
  bestMiningTool(inventory, allowed, minimum, fraction)

proc heldMiningTool*(stack: ObservedTool; slot, selected: int; harvest: openArray[string];
    outstanding: int; minimum, fraction: float): bool =
  ## Confirm the ordinary tool in the exact selected hotbar slot without reselecting it.
  slot in 0..8 and stack.slot == slot and selected == slot and stack.item in harvest and outstanding == 0 and
    stack.count.get(0) == 1 and stack.durability.condition(minimum, fraction) == healthy

proc pilotMiningTool*(harvest: openArray[string], carried, pending: Table[string, int],
    resource: string): PilotMiningTool =
  ## Keep the accepted client-side prerequisite until its exact quantity is confirmed.
  var stone = false
  for item in harvest:
    if not item.endsWith("_pickaxe") or item.startsWith("golden_"): continue
    if result.item == "": result.item = item
    stone = stone or item == "stone_pickaxe"
    if item in pending and carried.getOrDefault(item) < pending[item]:
      return PilotMiningTool(item: item, retained: true)
  if result.item == "wooden_pickaxe" and stone and resource != "cobblestone":
    result.preferredAlternative = "stone_pickaxe"
