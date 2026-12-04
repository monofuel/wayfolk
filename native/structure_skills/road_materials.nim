## Determine the materials still needed by a recorded road from actual surfaces.

import
  std/strutils,
  ./[building, survey]

type
  RoadSurface* = object
    material*, actual*, slabType*: string
    double*, sharedStep*, waterlogged*: bool

  RoadNeed* = object
    slabs*: int
    shovel*: bool
    reason*: string

  RoadStock* = object
    carried*, stored*, reserved*: int

proc available(stock: RoadStock): int =
  max(0, stock.carried + stock.stored - stock.reserved)

proc roadSurface*(existing: string, soil: int, hasShovel: bool, fromX, fromZ, toX, toZ: int,
    slabs, planks, logs: RoadStock): string =
  ## Compare usable ordinary materials with the estimated two-lane route length.
  if existing in ["boardwalk", "dirt_path"]: return existing
  if soil == 0 or not hasShovel: return "boardwalk"
  let
    estimatedCells = 2 * max(1, max(abs(fromX - toX), abs(fromZ - toZ)))
    plankCount = planks.available + 4 * logs.available
    slabCount = slabs.available + plankCount div 3 * 6
  if slabCount < estimatedCells: "dirt_path" else: "boardwalk"

proc pathSoil*(blockName: string): bool =
  ## Match the soils an ordinary shovel can flatten along the existing plan.
  blockName in ["grass_block", "dirt", "podzol"]

proc roadNeed*(planned: RoadSurface, material: string): RoadNeed =
  ## Keep actual placed slabs and report conflicts before digging any terrain.
  if planned.actual == planned.material:
    if not planned.double: return
    if planned.slabType == "bottom":
      if planned.sharedStep:
        return RoadNeed(reason: "a shared road step changed; preserving its surface")
      if not planned.waterlogged: return RoadNeed(slabs: 1)
    elif planned.slabType == "double" and not planned.waterlogged:
      return
    return RoadNeed(reason: "a planned half-step has changed")
  if planned.material == "dirt_path":
    if planned.actual.pathSoil: return RoadNeed(shovel: true)
    return RoadNeed(reason: "planned path soil has changed")
  if planned.material == material and material.endsWith("_slab"):
    if planned.actual.replaceableSite or planned.actual.naturalFloor or planned.actual == "dirt_path":
      return RoadNeed(slabs: if planned.double: 2 else: 1)
    return RoadNeed(reason: "planned road cell is occupied")
  RoadNeed(reason: "existing road or natural support has changed")
