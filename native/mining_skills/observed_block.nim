## Classify break hazards from observed Minecraft block facts.

import
  std/options,
  ./ore_kinds

type
  BreakObservation* = object
    blockName*: string
    fluidAdjacent*, fallingAbove*, neighborsStable*, requiresTool*: Option[bool]

  MineralObservation* = object
    blockName*: string
    ore*: bool
    families*, drops*: seq[string]

  ExplicitMiningFaceState* = enum
    mineFaceUnavailable, mineFaceDropsUnavailable, mineFaceRefused, mineFaceReady

proc mineralResource*(seen: MineralObservation): bool =
  ## Use the host-reported ore tag or an actual obsidian block.
  seen.ore or seen.blockName == "obsidian"

proc matchesMiningRequest*(seen: MineralObservation, item, family: string, measure: MiningMeasure): bool =
  ## Compare the original requested unit with the reported block family or available drops.
  if not seen.mineralResource: return false
  case measure
  of minedBlocks: seen.blockName == item or family in seen.families
  of minedItems: item in seen.drops

proc miningLootItems*(drops: openArray[string], reported: Option[string]): seq[string] =
  ## Observe each Minecraft-reported item once, including the legacy reported ore item.
  for item in drops:
    if item notin result: result.add item
  if reported.isSome and reported.get() notin result: result.add reported.get()

proc matchesResourceInput*(seen: MineralObservation, item: string, requireDrop: bool): bool =
  ## The standalone client can confirm received ore tags. The server also checks actual loot.
  if requireDrop and item notin seen.drops: return false
  case item
  of "cobblestone": seen.blockName == "stone"
  of "obsidian", "ancient_debris": seen.blockName == item
  else: miningFamily(item) in seen.families

proc breakHazard*(seen: BreakObservation): string =
  ## Fluid, falling blocks and attached or fragile neighbours can prevent a safe cut.
  if seen.fluidAdjacent != some(false): return "fluid beside it"
  if seen.fallingAbove != some(false): return "a falling block above it"
  if seen.neighborsStable != some(true): return "attached or non-solid blocks beside it"

proc ordinarySoilCut*(seen: BreakObservation, expected: string): bool =
  ## Verify the actual unprotected dirt variant and its ordinary drop.
  seen.blockName in ["dirt", "grass_block"] and (expected == "" or seen.blockName == expected) and
    seen.requiresTool == some(false) and seen.breakHazard() == ""
