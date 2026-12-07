## Pick a farm extension from observed ground, water and occupied cells.

import
  std/[options, sets, tables],
  ../terrain_skills,
  ../structure_skills/survey,
  wheat

type
  WheatPosition* = tuple[x, z: int]

  WheatGrowthScope* = object
    x0*, x1*, z0*, z1*, minSeeds*: int

  WheatGrowthCell* = object
    x*, z*: int

  WheatGrowth* = object
    x0*, x1*, z0*, z1*: int
    cells*: seq[WheatGrowthCell]
    irrigated*, separate*, blocked*: bool
    wet*: int
    reason*: string

  WheatGrowthWorkState* = enum
    growthUnknown, growthPlanted, growthOccupied, growthReady

  WheatGrowthWork* = object
    state*: WheatGrowthWorkState
    cover*: string
    till*, clearCover*, clearSnow*: bool

  WheatGrowthReservation* = object
    schema*, floorY*: int
    state*: string
    cells*: seq[WheatGrowthCell]
    irrigated*: bool
    extra*: Option[string]

  NewWheatPlot* = object
    x0*, x1*, z0*, z1*, floorY*, wet*: int
    id*, state*: string

  WheatGrowthUpdate* = object
    plan*: WheatGrowthReservation
    plot*: Option[NewWheatPlot]
    message*: string

  WheatGrowthRetry* = object
    due*, resetTick*: bool

  GrowthSurface = enum
    unavailable, soil, torch

const
  MaxSide = 8
  Growth = 2
  Hydration = 4
  MinSeeds = 3
  SeparateSide = 3
  SeparatePlotId = "second_plot"

proc reserveWheatGrowth*(farm: WheatPlot, chosen: WheatGrowth): WheatGrowthUpdate =
  ## Keep the existing plan receipt, including the independent plot identity.
  result.plan = WheatGrowthReservation(schema: 1, state: "reserved", floorY: farm.floorY,
    cells: chosen.cells, irrigated: chosen.irrigated)
  if chosen.separate:
    result.plan.extra = some(SeparatePlotId)
    result.plot = some(NewWheatPlot(x0: chosen.x0, x1: chosen.x1, z0: chosen.z0, z1: chosen.z1,
      floorY: farm.floorY, wet: chosen.wet, id: SeparatePlotId, state: "reserved"))
    result.message = "reserved a second nine-cell plot at " & $chosen.x0 & "," & $farm.floorY &
      "," & $chosen.z0 & "; hydrated " & $chosen.wet & "/9"
  else:
    let width = chosen.x1 - chosen.x0 + 1
    let depth = chosen.z1 - chosen.z0 + 1
    result.message = "reserved " & $chosen.cells.len & " cells to enlarge the farm to " & $width & "x" & $depth

proc wheatGrowthCompletion*(confirmed: int): Option[string] =
  ## No expansion is complete until wheat has actually been observed.
  if confirmed > 0: some("complete") else: none(string)

proc growthScope*(plot: WheatPlot): Option[WheatGrowthScope] =
  ## Include the irrigation survey outside the largest candidate extension.
  if plot.x1 < plot.x0 or plot.z1 < plot.z0: return none(WheatGrowthScope)
  if plot.x1 - plot.x0 + 1 >= MaxSide and plot.z1 - plot.z0 + 1 >= MaxSide:
    return none(WheatGrowthScope)
  let margin = Growth + Hydration
  some(WheatGrowthScope(x0: plot.x0 - margin, x1: plot.x1 + margin,
    z0: plot.z0 - margin, z1: plot.z1 + margin, minSeeds: MinSeeds))

proc growthKey*(plot: WheatPlot): string =
  $plot.x0 & "," & $plot.x1 & "," & $plot.z0 & "," & $plot.z1 & "," & $plot.floorY

proc growthRetry*(plot: WheatPlot, plots: openArray[WheatPlot], target, tick: int,
    blockedPlot: string, blockedTick: int): WheatGrowthRetry =
  ## Wait only for the same obstructed footprint below the existing area target.
  if growthScope(plot).isNone: return
  var area = 0
  for planned in plots:
    area += (planned.x1 - planned.x0 + 1) * (planned.z1 - planned.z0 + 1)
  if area >= target: return
  if blockedPlot != growthKey(plot): return WheatGrowthRetry(due: true)
  if blockedTick > tick: return WheatGrowthRetry(resetTick: true)
  WheatGrowthRetry(due: tick - blockedTick >= 6000)

proc growthWork*(cover, soil, above: string, claimed: bool): WheatGrowthWork =
  ## Evaluate current cover, support and headroom before touching a reserved cell.
  if cover == "wheat": return WheatGrowthWork(state: growthPlanted)
  if cover == "" or soil == "" or above == "": return
  if claimed or not farmSoil(soil) or not cover.replaceableSite or not above.replaceableSite:
    return WheatGrowthWork(state: growthOccupied)
  WheatGrowthWork(state: growthReady, cover: cover, till: soil != "farmland",
    clearCover: cover notin ["air", "snow"], clearSnow: cover == "snow")

proc inside(plot: WheatPlot, x, z: int): bool =
  x in plot.x0..plot.x1 and z in plot.z0..plot.z1

proc wetCells(box: ObservedBox, floorY: int): tuple[all, floor: HashSet[WheatPosition]] =
  ## Derive hydration only from water actually present in the survey.
  for cell, name in box.blocks:
    if name != "water" or cell.y notin floorY..floorY + 1: continue
    for x in cell.x - Hydration..cell.x + Hydration:
      for z in cell.z - Hydration..cell.z + Hydration:
        result.all.incl (x, z)
        if cell.y == floorY: result.floor.incl (x, z)

proc secondPlot(box: ObservedBox, plot: WheatPlot, scope: WheatGrowthScope,
    claims, wet: HashSet[WheatPosition], feetX, feetZ: float64): WheatGrowth =
  ## Keep the original plot intact and prefer existing irrigation, then the nearest clear square.
  let y = plot.floorY
  var bestDistance = Inf
  for x in scope.x0..scope.x1 - SeparateSide + 1:
    for z in scope.z0..scope.z1 - SeparateSide + 1:
      var candidate = WheatGrowth(x0: x, x1: x + SeparateSide - 1, z0: z, z1: z + SeparateSide - 1,
        separate: true)
      for cx in candidate.x0..candidate.x1:
        for cz in candidate.z0..candidate.z1:
          if plot.inside(cx, cz) or (cx, cz) in claims or
              not farmSoil(box.blocks.getOrDefault((cx, y, cz))) or
              box.blocks.getOrDefault((cx, y + 1, cz)) notin ["", "air", "grass", "fern", "snow"] or
              box.blocks.getOrDefault((cx, y + 2, cz)) notin ["", "air"]:
            continue
          candidate.cells.add WheatGrowthCell(x: cx, z: cz)
          if (cx, cz) in wet: inc candidate.wet
      if candidate.cells.len != SeparateSide * SeparateSide: continue
      let
        dx = x.float + SeparateSide.float / 2 - feetX
        dz = z.float + SeparateSide.float / 2 - feetZ
        distance = dx * dx + dz * dz
      if result.cells.len == 0 or candidate.wet > result.wet or
          (candidate.wet == result.wet and distance < bestDistance):
        candidate.irrigated = candidate.wet == candidate.cells.len
        result = candidate
        bestDistance = distance

proc wheatGrowth*(box: ObservedBox, plot: WheatPlot, seeds: int, allowSeparate: bool,
    claims: HashSet[WheatPosition], feetX, feetZ: float64): WheatGrowth =
  ## Select the most productive clear rectangle inside the actual seed budget.
  let scope = growthScope(plot)
  if scope.isNone: return WheatGrowth(reason: "the farm already fills its observed area")
  let
    area = scope.get()
    y = plot.floorY
  if area.x0 < box.low.x or area.x1 > box.high.x or area.z0 < box.low.z or area.z1 > box.high.z or
      y < box.low.y or y + 2 > box.high.y:
    return WheatGrowth(reason: "cannot survey around the farm")
  let wet = wetCells(box, y)
  var irrigated = false
  for x in plot.x0..plot.x1:
    for z in plot.z0..plot.z1:
      if (x, z) in wet.all: irrigated = true
  var open: Table[WheatPosition, GrowthSurface]
  for x in plot.x0 - Growth..plot.x1 + Growth:
    for z in plot.z0 - Growth..plot.z1 + Growth:
      if (x, z) in claims: continue
      let crop = box.blocks.getOrDefault((x, y + 1, z))
      if crop == "torch":
        open[(x, z)] = torch
      elif farmSoil(box.blocks.getOrDefault((x, y, z))) and crop.replaceableSite and
          box.blocks.getOrDefault((x, y + 2, z)).replaceableSite and
          ((x, z) in wet.all or not irrigated):
        open[(x, z)] = soil
  var needsSeeds = false
  for west in 0..Growth:
    for east in 0..Growth:
      if plot.x1 - plot.x0 + 1 + west + east > MaxSide: continue
      for north in 0..Growth:
        for south in 0..Growth:
          if plot.z1 - plot.z0 + 1 + north + south > MaxSide: continue
          var
            candidate = WheatGrowth(x0: plot.x0 - west, x1: plot.x1 + east,
              z0: plot.z0 - north, z1: plot.z1 + south, irrigated: irrigated)
            clear = true
          for x in candidate.x0..candidate.x1:
            for z in candidate.z0..candidate.z1:
              if plot.inside(x, z): continue
              case open.getOrDefault((x, z))
              of soil:
                candidate.cells.add WheatGrowthCell(x: x, z: z)
                if (x, z) in wet.all: inc candidate.wet
              of torch: discard
              of unavailable: clear = false
          if not clear or candidate.cells.len < MinSeeds: continue
          if candidate.cells.len > seeds: needsSeeds = true
          elif candidate.cells.len > result.cells.len or
              (candidate.cells.len == result.cells.len and candidate.wet > result.wet):
            result = candidate
  if result.cells.len > 0: return
  if needsSeeds:
    result.reason = "need more wheat seeds to plant a farm extension"
  elif allowSeparate and seeds >= SeparateSide * SeparateSide:
    result = secondPlot(box, plot, area, claims, wet.floor, feetX, feetZ)
  if result.cells.len == 0 and result.reason == "":
    result.reason = "no safe open soil beside the farm"
    result.blocked = true

proc farmGrowthBudget*(carried, stored, otherRequest, upkeep: int): int =
  ## Keep existing ordinary seed commitments before sizing the new plot.
  max(0, carried + stored - max(otherRequest, upkeep))
