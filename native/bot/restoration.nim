## Select an existing design without invoking site selection, harvesting or excavation.
import
  ./[blueprints, build_checks, types]

proc lookout(wood,masonry: string): Blueprint =
  ## Existing worlds contain the original five-wide watchtower with open arrow slits.
  ## Preserve its smaller deck, light positions and ground plan.
  result = Blueprint(name:"watchtower",width:5,height:6,depth:5)
  template put(x,y,z:int,material:string) =
    result.cells.add BlueprintCell(dx:x,dy:y,dz:z,item:material)
  for x in 0..4:
    for z in 0..4:
      put(x,0,z,"cobblestone")
      put(x,4,z,masonry)
      if x notin [0,4] and z notin [0,4]: continue
      let corner = x in [0,4] and z in [0,4]
      for y in 1..3:
        if z == 0 and x == 2 and y < 3: continue
        if y == 2 and ((x in [0,4] and z == 2) or (z == 4 and x == 2)): continue
        put(x,y,z,if corner: wood & "_log" else: masonry)
      if corner: put(x,5,z,"torch")
      elif (x+z) mod 2 == 0: put(x,5,z,masonry)
  put(2,1,3,"torch")
  result.cells.add BlueprintCell(dx:2,dy:1,dz:0,item:wood & "_door",facing:"south")
  result.sortBlueprint()

proc pierWorkshop(wood, masonry: string): Blueprint =
  ## Retain a converted seven-wide pier's roof, rails, rear infill and stations.
  ## Face the surviving opening. Do not use this plan for new fishing piers.
  result = Blueprint(name: "pier_workshop", width: 7, height: 4, depth: 7)
  template put(x, y, z: int, material: string) =
    result.cells.add BlueprintCell(dx: x, dy: y, dz: z, item: material)
  for x in 0..6:
    for z in 0..6:
      put(x, 3, z, wood & "_planks")
      if x notin [0, 6] and z notin [0, 6]: continue
      if z == 0 and x == 3: continue
      for y in 1..2:
        if x in [0, 6] and z in [0, 6]:
          put(x, y, z, wood & "_log")
        elif z == 0 and x in [2, 4]:
          put(x, y, z, wood & "_planks")
        elif z == 6 and x in 2..4:
          put(x, y, z, if y == 2 or x == 2: masonry else: wood & "_planks")
        else:
          put(x, y, z, wood & "_fence")
  result.cells.add BlueprintCell(dx: 3, dy: 1, dz: 0, item: wood & "_door", facing: "south")
  put(5, 1, 1, "crafting_table")
  put(5, 1, 3, "chest")
  put(5, 1, 4, "furnace")
  put(1, 1, 3, "chest")
  put(1, 1, 2, "chest")
  put(4, 1, 1, "torch")
  put(2, 1, 5, "torch")
  result.sortBlueprint()

proc restoreBuilding*(task: var BotTask, view: ActorView, origin: BlockPos,
    kind, wood, masonry, recipient: string, facing: int): bool =
  ## Only named building designs with a known orientation may enter the repair pass.
  if task.kind != tkNone and not task.finished: return false
  if facing notin 0..3 or masonry notin ["stone_bricks","cobblestone"] or
      wood notin ["oak","spruce","birch","jungle","acacia","dark_oak","mangrove","cherry"]:
    return false
  var bp: Blueprint
  case kind
  of "nether_portal": bp = netherPortalBlueprint()
  of "pier_workshop": bp = pierWorkshop(wood, masonry)
  of "watchtower_5x5": bp = lookout(wood,masonry)
  of "enchanting_building","crafting_building","storage_building","stone_storage_hall",
      "watchtower","house","large_house","chicken_coop","fishing_pier":
    bp = resolveBlueprint(kind,wood)
    if bp.name != kind: return false
    for cell in bp.cells.mitems:
      if cell.item == "stone_bricks": cell.item = masonry
  else: return false
  task = BotTask(kind:tkBuild,buildingKind:bp.name,blueprint:bp.rotateBlueprint(facing),
    buildFacing:facing,woodPrefix:wood,origin:origin,startedTick:view.tick,
    deadlineTick:view.tick+2400,replyRecipient:recipient,restoring:true)
  task.beginReview()
  true
