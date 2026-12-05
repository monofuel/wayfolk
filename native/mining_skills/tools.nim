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
    stonePick*: bool

  PilotMiningTool* = object
    item*, preferredAlternative*: string
    retained*: bool

proc miningToolOptions*(harvest: openArray[string], upkeep: Table[string, bool]): MiningToolOptions =
  ## Use the observed accepted tools; cheaper ordinary tiers get tried first when adequate.
  var grouped: Table[string, Table[string, bool]]
  for item in harvest:
    result.allowed[item] = true
    let (tier, kind) = toolTier(item)
    if kind != "": grouped.mgetOrPut(kind, default(Table[string, bool]))[tier] = true
  result.stonePick = grouped.getOrDefault("pickaxe").getOrDefault("stone")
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
