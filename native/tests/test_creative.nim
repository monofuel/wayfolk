## Unit checks for creative showcase blueprints, ASCII blueprint parser safety, plaques, rails, and dwarven halls.

import
  std/[json, options, strutils, tables],
  jsony,
  minecraftfacts,
  bot/[blueprints, runner, types, upkeep]

block creativeBlueprints:
  for kind in ["pyramid", "monument", "hanging_garden", "watchtower", "fishing_pier"]:
    let bp = resolveBlueprint(kind, "spruce")
    doAssert bp.name == kind, "unexpected blueprint name: " & bp.name
    doAssert bp.width <= 13 and bp.depth <= 13 and bp.height <= 8, "blueprint out of bounds: " & kind
    doAssert bp.cells.len >= 30 and bp.cells.len <= 450, "unexpected cell count: " & kind
  doAssert materialCounts(resolveBlueprint("pyramid")).getOrDefault("copper_block") >= 10
  doAssert materialCounts(resolveBlueprint("monument")).getOrDefault("copper_block") >= 8
  doAssert materialCounts(resolveBlueprint("hanging_garden", "spruce")).getOrDefault("dirt") == 9

block asciiBlueprintSafety:
  let pal = {'S': "minecraft:stone_bricks", 'C': "copper_block", 'T': "torch"}.toTable
  let layers = @[
    "SSS\nSCS\nSSS",
    ".S.\nSCS\n.S.",
    "...\n.T.\n..."
  ]
  let parsed = parseAsciiBlueprint("Mini Obelisk", pal, layers)
  doAssert parsed.ok, "expected valid ASCII blueprint: " & parsed.err
  doAssert parsed.bp.name == "ascii:mini_obelisk"
  doAssert parsed.bp.width == 3 and parsed.bp.depth == 3 and parsed.bp.height == 3
  doAssert parsed.bp.cells.len == 15

  # Disallowed blocks (tnt, lava, bedrock) must be rejected.
  let badPal = {'X': "tnt"}.toTable
  doAssert not parseAsciiBlueprint("boom", badPal, @["X"]).ok
  let badLava = {'L': "minecraft:lava_bucket"}.toTable
  doAssert not parseAsciiBlueprint("lava", badLava, @["L"]).ok

  # Unknown symbols and oversized footprints must be rejected.
  doAssert not parseAsciiBlueprint("unknown", pal, @["Z"]).ok
  doAssert not parseAsciiBlueprint("too_wide", pal, @["SSSSSSSSSSSSSS"]).ok

block creativeActionDispatch:
  var task: BotTask
  let view = ActorView(tick: 100, name: "Wayfarer", x: 0.5, y: 71.0, z: 0.5)

  let rSign = dispatchActionJson(task, view,
    """{"action":"place_sign","x":5,"y":71,"z":6,"lines":["Monument to","Human Stupidity","","- Wayfarer"]}""")
  doAssert rSign.ok and task.kind == tkPlaceSign and task.signLines[0] == "Monument to"

  let rRail = dispatchActionJson(task, view,
    """{"action":"lay_rails","x1":0,"y1":71,"z1":0,"x2":12,"y2":71,"z2":0}""")
  doAssert rRail.ok and task.kind == tkLayRails and task.railCells.len == 13

  let rHall = dispatchActionJson(task, view,
    """{"action":"dwarven_hall","length":10,"dir":"north","x":0,"y":60,"z":0}""")
  doAssert rHall.ok and task.kind == tkDwarvenHall and task.dwarvenLen == 10 and task.dwarvenDirZ == -1

  let rAscii = dispatchActionJson(task, view,
    """{"action":"build_ascii","name":"copper_arch","palette":{"S":"stone_bricks","C":"copper_block"},"layers":["S.S","S.S","SCS"]}""")
  doAssert rAscii.ok and task.kind == tkBuild and task.buildingKind == "ascii:copper_arch" and task.blueprint.cells.len == 7

block controlsKnowledgeAndVaultRouting:
  for q in ["VR controls", "Vivecraft inventory hotbar radial", "flatscreen PC controls", "Wayfolk voice mute HUD"]:
    let res = parseJson(toJson(lookupMinecraftFact(q)))
    doAssert res["ok"].getBool and res["known"].getBool, "controls query failed: " & q & " -> " & $res
    let src = res["facts"][0]["source"].getStr
    doAssert src.startsWith("knowledge/controls-and-vr.md#"), "unexpected source for " & q & ": " & src

  doAssert isValuableItem("diamond")
  doAssert isValuableItem("iron_ingot")
  doAssert isValuableItem("diamond_chestplate")
  doAssert not isValuableItem("wheat")

  let chests = @[
    ChestInfo(pos: (10, 71, 0), labels: @["Ore & Stone"]),
    ChestInfo(pos: (-12, 71, 3), labels: @["Dropoff"]),
    ChestInfo(pos: (-13, 71, 8), labels: @["Vault Valuables"]),
  ]
  let destDiamond = findSortDestination(chests, (-12, 71, 3), "diamond")
  doAssert destDiamond.isSome and destDiamond.get() == (-13, 71, 8), "diamonds must route to Vault Valuables"
  let destIron = findSortDestination(chests, (-12, 71, 3), "iron_ingot")
  doAssert destIron.isSome and destIron.get() == (-13, 71, 8), "iron ingots must route to Vault Valuables"
  let destCobble = findSortDestination(chests, (-12, 71, 3), "cobblestone")
  doAssert destCobble.isSome and destCobble.get() == (10, 71, 0), "cobblestone still routes to Ore & Stone"
