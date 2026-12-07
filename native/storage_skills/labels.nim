## Plan signs for observed chests and preserve the text already on them.

import
  std/[algorithm, options, strutils, tables],
  ../[storage_skills, terrain_skills]

type
  LabelStance* = object
    x*, y*, z*, dx*, dz*, face*, standY*: int
    facing*: string

  SignLines* = array[4, string]

  LabelState* = enum labelUnknown, labelEmpty, labelExact, labelCustom, labelOther

const ChestSides = [(0, 1, 3, "south"), (-1, 0, 4, "west"),
  (0, -1, 2, "north"), (1, 0, 5, "east")]

proc labelStances*(site: ObservedBox, chest: TerrainCell, feet: Feet,
    preferredFace = none(int)): seq[LabelStance] =
  ## Rank supported approaches to free or already signed chest faces.
  if site.blocks.getOrDefault(chest) != "chest": return
  let (x, y, z) = chest
  for (dx, dz, face, name) in ChestSides:
    let (sx, sz) = (x + dx, z + dz)
    let blockName = site.blocks.getOrDefault((sx, y, sz))
    if blockName notin ["", "air", "snow"] and not blockName.endsWith("_wall_sign"): continue
    for standY in [y, y - 1]:
      if not site.standable((sx, standY, sz)): continue
      result.add LabelStance(x: sx, y: y, z: sz, dx: dx, dz: dz, face: face,
        standY: standY, facing: name)
      break
  proc distance(pos: LabelStance): float =
    let dx = pos.x.float + 0.5 - feet.x
    let dz = pos.z.float + 0.5 - feet.z
    dx * dx + dz * dz
  result.sort(proc(a, b: LabelStance): int =
    let face = preferredFace.get(-1)
    result = cmp(a.face != face, b.face != face)
    if result == 0: result = cmp(distance(a), distance(b)))

proc labelLines*(category, title: string): SignLines =
  ## Minecraft signs have four lines. Keep the original display text for each category.
  case category
  of "stone": ["Stone &", "Building", "", ""]
  of "food": ["Food &", "Seeds", "", ""]
  of "metals": ["Ores &", "Metals", "", ""]
  else: [title, "", "", ""]

proc labelState*(front, back: Option[SignLines]; category, title: string): LabelState =
  ## Only a complete observation can establish that a sign is empty.
  let expected = labelLines(category, title)
  if expected[0] != "" and (front == some(expected) or back == some(expected)): return labelExact
  if front.isNone or back.isNone: return labelUnknown
  var text: seq[string]
  for side in [front.get(), back.get()]:
    for line in side:
      if line != "": text.add line
  if text.len == 0: return labelEmpty
  if category != "" and storageLabelCategory(text.join(" ")) == category: labelCustom
  else: labelOther
