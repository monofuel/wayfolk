## Choose the next trunk columns and nearby viewpoints for a timber trip.

import
  std/[math, options, sets, tables],
  ../tree_skills

type
  WoodSearchColumn* = object
    key*: string
    cell*: TreeCell

  WoodViewpoint* = object
    x*, z*: float

  WoodPass* = object
    id*: string
    at*: int

proc woodPass*(retained: WoodPass; pending, name: string; tick: int): WoodPass =
  ## The pending cut keeps its original pass even when the game tick restarts.
  if pending != "":
    if retained.id == pending and retained.at <= tick: return retained
    return WoodPass(id: pending, at: tick)
  if retained.id != "" and retained.at <= tick and tick - retained.at <= 12000:
    return retained
  WoodPass(id: name & ":" & $tick, at: tick)

proc woodSearchColumns*(logs: openArray[TreeCell]; skipped: Table[string, int];
    regrowth: Table[string, string]; unsupplied: HashSet[string]; pass: string;
    tick: int): seq[WoodSearchColumn] =
  ## Keep the order of actual observations and inspect each eligible column once.
  var columns: OrderedTable[string, TreeCell]
  for cell in logs:
    let key = $cell.x & "," & $cell.z
    if key notin columns or cell.y < columns[key].y:
      columns[key] = cell
  for key, cell in columns.pairs:
    if skipped.getOrDefault(key) >= tick or key in unsupplied or
        (pass != "" and regrowth.getOrDefault(key) == pass):
      continue
    result.add WoodSearchColumn(key: key, cell: cell)
    if result.len == 6: break

proc woodSearchViewpoint*(logs: openArray[TreeCell]; actor: WoodViewpoint;
    anchor: Option[WoodViewpoint]; attempt: int): Option[WoodViewpoint] =
  ## Try one short view away from the observed obstructions, then yield to navigation.
  if attempt notin 1..2: return
  var view = anchor.get(actor)
  if attempt == 1: view.x -= 16
  else: view.z -= 16
  if logs.len > 0:
    var center: WoodViewpoint
    for log in logs:
      center.x += log.x.float / logs.len.float
      center.z += log.z.float / logs.len.float
    let
      dx = actor.x - center.x
      dz = actor.z - center.z
      distance = hypot(dx, dz)
    if distance > 0.001:
      view = WoodViewpoint(x: actor.x + dx / distance * 12, z: actor.z + dz / distance * 12)
  if anchor.isSome:
    let
      home = anchor.get()
      dx = view.x - home.x
      dz = view.z - home.z
      distance = hypot(dx, dz)
    if distance > 20:
      view = WoodViewpoint(x: home.x + dx / distance * 20, z: home.z + dz / distance * 20)
  some(view)

proc woodTripDeficit*(target, loaded, stored: int): int =
  ## Limit one trip to a stack and credit only already confirmed receipts.
  min(64, max(0, target - loaded - stored))
