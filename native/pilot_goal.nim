## Admit the selected Autopilot action without changing the player's outputs.

import
  std/[options, strutils, tables],
  crafting_skills, game_actions, structure_skills,
  mining_skills/ore_kinds

type
  PilotGoalStep* = object
    item*: string
    count*: int
    extractOnly*: Option[bool]

  PilotGoalPlan* = object
    steps*: seq[PilotGoalStep]
    structure*: Option[StructureSpec]
    material*: Option[string]
    blocked*: string

proc extractionIssue*(item: string): string =
  ## Explain goals outside the existing ordinary extraction skills.
  if item.endsWith("_ore"):
    return "Collecting " & item.itemLabel & " blocks needs Silk Touch. This task uses ordinary tools. Your original goal is retained."
  if item == "netherite_scrap":
    return "Netherite scrap comes from smelting ancient debris. Autopilot cannot mine the scrap itself. Your original goal is retained."
  if item notin ["dirt", "cobblestone", "logs"] and not item.endsWith("_log") and item.miningFamily == "":
    return "Autopilot cannot mine " & item.itemLabel & " with its terrain extraction skills. Your original goal is retained."

proc pilotGoalPlan*(choice: string, outputs: openArray[RequestedItem], malformed, hasStructure: bool,
    structure: Option[StructureSpec], registry: Table[string, int32]): PilotGoalPlan =
  ## Resolve actual registered names, keep first-requested order and retain the exact agreed counts.
  if malformed:
    return PilotGoalPlan(blocked: "The model did not return a valid action plan. Your inventory is unchanged.")
  if choice == "unsupported":
    return PilotGoalPlan(blocked: "The goal needs an action this executor cannot perform. Your original request is retained; no substitute task was started.")
  if choice notin ["craft_items", "gather_wood", "gather_and_craft", "walk", "mine_resource", "build_structure"]:
    return PilotGoalPlan(blocked: "The model did not select a supported action.")
  if choice != "walk" and outputs.len == 0:
    return PilotGoalPlan(blocked: "The model omitted the requested items and quantities.")
  if choice == "walk" and outputs.len > 0:
    return PilotGoalPlan(blocked: "Walking alone cannot fulfill the requested item outputs. Your goal is retained.")
  var positions: Table[string, int]
  for entry in outputs:
    let item = if entry.item == "logs": entry.item else: canonicalCraftItem(entry.item, registry)
    if item == "":
      return PilotGoalPlan(blocked: "I could not match " & entry.item &
        " to an unambiguous item in this world. Your goal is retained.")
    if entry.count < 1:
      return PilotGoalPlan(blocked: "The model did not return a valid action plan. Your inventory is unchanged.")
    if item notin positions:
      positions[item] = result.steps.len
      result.steps.add PilotGoalStep(item: item)
    let step = positions[item]
    result.steps[step].count += entry.count
    if result.steps[step].count > MaxRequestedCount:
      return PilotGoalPlan(blocked: "The combined requested quantity exceeds 64 per output; the original goal is retained.")
  if hasStructure and choice != "build_structure":
    return PilotGoalPlan(blocked: "The interpretation mixed construction with a different action. Your original goal is retained.")
  for step in result.steps.mitems:
    let isWood = step.item == "logs" or step.item.endsWith("_log")
    if (choice == "craft_items" and isWood) or (choice == "gather_wood" and not isWood):
      return PilotGoalPlan(blocked: "The model mixed up requested outputs and ingredients. Your goal is retained; no work was started.")
    if choice == "mine_resource":
      let problem = extractionIssue(step.item)
      if problem != "": return PilotGoalPlan(blocked: problem)
      step.extractOnly = some(true)
  if choice == "build_structure":
    if structure.isNone: return PilotGoalPlan(blocked: "missing structure dimensions")
    let problem = structureProblem(structure.get())
    if problem != "": return PilotGoalPlan(blocked: problem)
    if result.steps.len != 1: return PilotGoalPlan(blocked: "The structure needs one exact material.")
    result.structure = structure
    result.material = some(result.steps[0].item)
