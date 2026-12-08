## Resolve the material and site constraints of the requested building.

import
  std/[options, strutils]

type
  BuildingSpec* = object
    material*: Option[string]
    strict*: bool

  BuildingSpecResolution* = object
    spec*: Option[BuildingSpec]
    reason*: Option[string]

const
  BuildingMaterials = [
    "cobblestone", "stone", "stone_bricks", "bricks", "cobbled_deepslate", "deepslate", "deepslate_bricks",
    "oak_planks", "spruce_planks", "birch_planks", "jungle_planks", "acacia_planks", "dark_oak_planks",
    "mangrove_planks", "cherry_planks", "bamboo_planks", "crimson_planks", "warped_planks"
  ]
  MaterialParts = ["house", "home", "building", "shed", "warehouse", "storeroom", "walls", "roof", "shell"]
  OutOf = "out of"
  Here = "here"

proc wordStart(text: string; index: int): bool =
  ## Match the existing alphabetic word boundary before a building term.
  index == 0 or not text[index - 1].isAlphaAscii

proc asksToBuildHere(text: string): bool =
  ## Retain a strict site for the standalone word here.
  var index = text.find(Here)
  while index >= 0:
    let tail = index + Here.len
    if text.wordStart(index) and (tail == text.len or not text[tail].isAlphaAscii):
      return true
    index = text.find(Here, tail)

proc pastWhitespace(text: string; start: int): int =
  ## Read the whitespace separating two words or a material phrase.
  result = start
  while result < text.len and text[result] in Whitespace:
    inc result

proc materialAfter(text: string; start: int): Option[string] =
  ## Read the same letters, underscores and spaces as the original structural material phrase.
  let first = text.pastWhitespace(start)
  if first == start: return
  var last = first
  while last < text.len and (text[last].isAlphaAscii or text[last] in {'_', ' '}):
    inc last
  if last > first:
    return some(text[first ..< last])
  # A greedy whitespace match can leave one space for the original nonempty capture.
  for index in countdown(first - 1, start + 1):
    if text[index] == ' ': return some(" ")

proc materialClause(text, marker: string; buildingPart: bool): Option[string] =
  ## Find the first matching clause for this marker in the accepted request text.
  var index = text.find(marker)
  while index >= 0:
    let tail = index + marker.len
    if buildingPart:
      if text.wordStart(index):
        let connector = text.pastWhitespace(tail)
        if connector > tail and text[connector .. ^1].startsWith(OutOf):
          result = text.materialAfter(connector + OutOf.len)
    else:
      result = text.materialAfter(tail)
    if result.isSome: return
    index = text.find(marker, index + 1)

proc statedMaterial(text: string): Option[string] =
  ## Honor the existing precedence of made-of and named building-part phrases.
  result = materialClause(text, "made of", buildingPart = false)
  if result.isSome: return
  for part in MaterialParts:
    result = materialClause(text, part, buildingPart = true)
    if result.isSome: return

proc matchingMaterial(description: string): Option[string] =
  ## Prefer the longest compatible existing material name at the start of the phrase.
  var bestLength = 0
  for material in BuildingMaterials:
    let name = material.replace('_', ' ')
    if name.len <= bestLength or not description.startsWith(name): continue
    let following = if description.len > name.len: description[name.len] else: '\0'
    if following.isAlphaAscii or following == '_': continue
    bestLength = name.len
    result = some(material)

proc resolveBuildingSpec*(original: string; explicitSite: bool; toolItems: openArray[string]): BuildingSpecResolution =
  ## Keep a stated material or reject a conflicting tool selection before any construction.
  let text = original.toLowerAscii()
  let stated = text.statedMaterial()
  var material: Option[string]
  if stated.isSome:
    material = stated.get().matchingMaterial()
    if material.isNone:
      result.reason = some("I cannot build with that structural material yet; I have kept your requested material instead of substituting wood.")
      return
  for item in toolItems:
    var id = item
    id.removePrefix("minecraft:")
    if id notin BuildingMaterials: continue
    if material.isSome and material.get() != id:
      result.reason = some("The interpreted building material disagrees with your request; no blocks were placed.")
      return
    material = some(id)
  result.spec = some(BuildingSpec(material: material, strict: explicitSite or text.asksToBuildHere()))
