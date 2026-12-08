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

  OreCandidate* = object
    mineral*: MineralObservation
    hazards*: BreakObservation
    tagged*, dropsKnown*: bool
    harvestTools*: seq[string]

  OreRead* = enum
    oreReadUnavailable, oreReadUntagged, oreReadMissingDrops, oreReadOther, oreReadClear,
    oreReadUnsafe, oreReadUnknownTool, oreReadReady

  OreSurveyTally* = object
    attempted*, untagged*, missingDrops*, matching*, other*, unavailable*, approachUnavailable*, unsafe*, unknownTools*: int
    actionError*: Option[string]

  OreSurveyAction* = enum
    oreSurveyPrepareTool, oreSurveyNeedsTool, oreSurveyRecheck, oreSurveyUnavailable, oreSurveyMissingDrops,
    oreSurveyActionError, oreSurveyUntagged, oreSurveyPartial, oreSurveyUnknownTool, oreSurveyExplore

  OreSurveyContinuation* = object
    action*: OreSurveyAction
    toolTrips*, rechecks*: int

const OreDropsIncomplete* = "ore drop observations are incomplete"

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

proc classifyOreCandidate*(read: Option[OreCandidate], item, family: string, measure: MiningMeasure): OreRead =
  ## Distinguish unavailable facts, other ore and exposed ore before any approach or swing.
  if read.isNone: return oreReadUnavailable
  let seen = read.get()
  if not seen.tagged: return oreReadUntagged
  if seen.mineral.mineralResource and not seen.dropsKnown: return oreReadMissingDrops
  if not seen.mineral.matchesMiningRequest(item, family, measure):
    return (if seen.mineral.ore: oreReadOther else: oreReadClear)
  if seen.hazards.breakHazard() != "": return oreReadUnsafe
  if seen.harvestTools.len == 0: return oreReadUnknownTool
  oreReadReady

proc countOreObservation*(survey: var OreSurveyTally, read: OreRead) =
  ## Account for each actual observation in the current bounded survey.
  inc survey.attempted
  case read
  of oreReadUnavailable: inc survey.unavailable
  of oreReadUntagged: inc survey.untagged
  of oreReadMissingDrops: inc survey.missingDrops
  of oreReadOther: inc survey.other
  of oreReadClear: discard
  of oreReadUnsafe:
    inc survey.matching
    inc survey.unsafe
  of oreReadUnknownTool:
    inc survey.matching
    inc survey.unknownTools
  of oreReadReady: inc survey.matching

proc countOreApproach*(survey: var OreSurveyTally, unavailable: bool, issue: Option[string]) =
  ## Keep a later lost approach read separate from an unavailable initial observation.
  if unavailable: inc survey.approachUnavailable
  elif survey.actionError.isNone: survey.actionError = issue
  if issue == some(OreDropsIncomplete): inc survey.missingDrops

proc continueOreSurvey*(survey: OreSurveyTally, needsTool, pendingCut: bool, toolTrips, rechecks: int):
    OreSurveyContinuation =
  ## Keep the original retry order and allow a recheck only before an uncommitted action.
  result.toolTrips = toolTrips
  result.rechecks = rechecks
  result.action =
    if needsTool:
      if toolTrips < 1:
        inc result.toolTrips
        oreSurveyPrepareTool
      else: oreSurveyNeedsTool
    elif survey.unavailable + survey.approachUnavailable > 0:
      if rechecks < 1 and not pendingCut:
        inc result.rechecks
        oreSurveyRecheck
      else: oreSurveyUnavailable
    elif survey.missingDrops > 0: oreSurveyMissingDrops
    elif survey.actionError.isSome: oreSurveyActionError
    elif survey.untagged > 0:
      if survey.untagged == survey.attempted: oreSurveyUntagged
      else: oreSurveyPartial
    elif survey.unknownTools > 0: oreSurveyUnknownTool
    else: oreSurveyExplore

proc ordinarySoilCut*(seen: BreakObservation, expected: string): bool =
  ## Verify the actual unprotected dirt variant and its ordinary drop.
  seen.blockName in ["dirt", "grass_block"] and (expected == "" or seen.blockName == expected) and
    seen.requiresTool == some(false) and seen.breakHazard() == ""
