## Classify break hazards from observed Minecraft block facts.

import std/options

type BreakObservation* = object
  blockName*: string
  fluidAdjacent*, fallingAbove*, neighborsStable*, requiresTool*: Option[bool]

proc breakHazard*(seen: BreakObservation): string =
  ## Fluid, falling blocks and attached or fragile neighbours can prevent a safe cut.
  if seen.fluidAdjacent != some(false): return "fluid beside it"
  if seen.fallingAbove != some(false): return "a falling block above it"
  if seen.neighborsStable != some(true): return "attached or non-solid blocks beside it"

proc ordinarySoilCut*(seen: BreakObservation, expected: string): bool =
  ## Verify the actual unprotected dirt variant and its ordinary drop.
  seen.blockName in ["dirt", "grass_block"] and (expected == "" or seen.blockName == expected) and
    seen.requiresTool == some(false) and seen.breakHazard() == ""
