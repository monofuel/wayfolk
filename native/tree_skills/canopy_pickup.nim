## Locate possible leaf supports below a log observed in the selected crown.

import
  std/[math, options],
  ../tree_skills

type
  TreeDrop* = object
    x*, y*, z*: float
    item*: string

  DropColumn* = object
    x*, z*: int

  TreePickupState* = enum
    treePickupClear, treePickupWaiting, treePickupUnknown

proc treePickupCount*(before, carried: int): int =
  ## Credit only increases from the retained pickup baseline.
  max(0, carried - before)

proc treePickupState*(item: string, before, carried, expected: Option[int], drops: openArray[TreeDrop],
    complete: bool): TreePickupState =
  ## Keep a short harvest attached to nearby matching drops without crediting them before pickup.
  if before.isSome and carried.isSome and expected.isSome and
      treePickupCount(before.get(), carried.get()) >= expected.get():
    return treePickupClear
  for drop in drops:
    if drop.item == item: return treePickupWaiting
  if complete: treePickupClear else: treePickupUnknown

proc dropFootprint*(x, z: float): seq[DropColumn] =
  ## Vanilla item entities can rest on a neighboring block at the edge of their hitbox.
  for bx in floor(x - 0.125).int .. floor(x + 0.125).int:
    for bz in floor(z - 0.125).int .. floor(z + 0.125).int:
      result.add DropColumn(x: bx, z: bz)

proc canopySupports*(tree: TreeCrown, log: string, feetY: float,
    drops: openArray[TreeDrop], complete: bool): seq[TreeCell] =
  ## Restrict inspection to actual elevated drops and columns of this selected tree.
  if not complete: return
  for drop in drops:
    let y = floor(drop.y - 0.05).int
    if drop.item != log or drop.y <= feetY + 2.5 or y notin tree.base.y + 2 .. tree.top + 2: continue
    for column in dropFootprint(drop.x, drop.z):
      if tree.nearRoots(column.x, column.z, 3):
        result.add TreeCell(x: column.x, y: y, z: column.z)
