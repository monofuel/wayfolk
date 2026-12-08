## Plan signs for observed chests and preserve the text already on them.

import
  std/[algorithm, options, strutils, tables],
  ../[storage_skills, terrain_skills],
  ../terrain_skills/survey_windows

type
  LabelStance* = object
    x*, y*, z*, dx*, dz*, face*, standY*: int
    facing*: string

  SignLines* = array[4, string]

  LabelState* = enum labelUnknown, labelEmpty, labelExact, labelCustom, labelOther

  ChestLabel* = object
    x*, y*, z*: int
    category*: string
    storageId*, reason*: Option[string]
    tick*: Option[int64]

  ChestLabelTargetState* = enum labelTargetReady, labelTargetMissing, labelTargetReplaced

const ChestSides = [(0, 1, 3, "south"), (-1, 0, 4, "west"),
  (0, -1, 2, "north"), (1, 0, 5, "east")]

proc labelKey*(label: ChestLabel): string =
  ## Keep the existing coordinate key for a pending or planned label.
  surveyCellKey((label.x, label.y, label.z))

proc storageLabelsDue*(queued, labeled: bool, style: string): bool =
  ## Retry retained labels and finish storage that has not adopted wall labels.
  queued or not labeled or style != "wall"

proc chestLabelTargetState*(target: ChestLabel, blockName: string,
    observedId: Option[string]): ChestLabelTargetState =
  ## Check that label work still addresses the same physical chest.
  if blockName != "chest": return labelTargetMissing
  if target.storageId.isSome and target.storageId != observedId: return labelTargetReplaced
  labelTargetReady

proc sameLabelTarget(saved, target: ChestLabel): bool =
  ## Older receipts without an identity still match their exact cell and category.
  saved.labelKey == target.labelKey and saved.category == target.category and
    (saved.storageId.isNone or saved.storageId == target.storageId)

proc updateLabelRetry*(current, expected: Option[ChestLabel], target: ChestLabel): bool =
  ## A completed attempt or retry cannot supersede a newer or different receipt.
  current == expected and (current.isNone or sameLabelTarget(current.get(), target))

proc orderedLabelTargets*(planned, queued: openArray[ChestLabel], only: Option[ChestLabel],
    categories: openArray[string]): seq[ChestLabel] =
  ## Retain queue precedence at a cell and the original category and coordinate order.
  var targets: Table[string, ChestLabel]
  if only.isSome:
    targets[only.get().labelKey] = only.get()
  else:
    for label in planned: targets[label.labelKey] = label
    for label in queued: targets[label.labelKey] = label
  var keys: seq[string]
  for key in targets.keys: keys.add key
  keys.sort()
  for category in categories:
    for key in keys:
      if targets[key].category == category: result.add targets[key]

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
