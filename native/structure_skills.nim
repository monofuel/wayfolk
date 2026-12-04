## Plan the exact block offsets for supported player-requested structures.

type
  StructureSpec* = object
    shape*: string
    width*, height*, depth*: int

proc structureProblem*(spec: StructureSpec): string =
  ## Validate the shape dimensions before any terrain or material is changed.
  let (w, h, d) = (spec.width, spec.height, spec.depth)
  if w < 1 or h < 1 or d < 1: return "invalid structure dimensions"
  if w > 9 or d > 9 or h > 5: return "structure exceeds the bounded building size"
  case spec.shape
  of "pyramid":
    if w != d or w mod 2 != 1 or h > (w + 1) div 2:
      return "a stepped pyramid needs an odd square base and a fitting height"
  of "platform":
    if h != 1: return "a platform is one block high"
  of "wall":
    if w != 1 and d != 1: return "a wall needs a one-block thickness"
  else:
    return "unsupported structure shape"

proc structureCells*(spec: StructureSpec): seq[tuple[x, y, z: int]] =
  ## Return the original bottom-up placement order with one entry per block.
  let problem = structureProblem(spec)
  if problem != "": raise newException(ValueError, problem)
  for y in 0..<spec.height:
    let inset = if spec.shape == "pyramid": y else: 0
    for x in inset..<spec.width - inset:
      for z in inset..<spec.depth - inset:
        result.add (x, y, z)

proc confirmedStructureSupply*(carried, baseline, fetched, mined, used: int): int =
  ## Credit only confirmed acquisitions that still exist above the held baseline.
  min(carried - baseline, fetched + mined - used)
