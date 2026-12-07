## Collect nearest loaded block observations across the adapter's rotating pages.

import
  std/[options, sets],
  ../[lua53, lua_fields],
  spatial_wire

type
  BlockBatch = object
    limit, requested: int
    done, complete: bool
    after: Option[string]
    rows: seq[BlockObservation]

const
  PageSize = 16
  SurveyLimit = 64

proc readRows(L: PState, index: cint, maximum: int): seq[BlockObservation] =
  ## Accept observed block coordinates in their original nearest-first order.
  if L.kind(index) != TTABLE: return
  for entry in 1..maximum:
    if L.geti(index, entry) != TTABLE:
      L.pop()
      break
    let x = L.intField(-1, "x")
    let y = L.intField(-1, "y")
    let z = L.intField(-1, "z")
    if x.isNone or y.isNone or z.isNone: raise newException(ValueError, "missing observed block coordinates")
    result.add BlockObservation(x: x.get(), y: y.get(), z: z.get(), `block`: L.optionalTextField(-1, "block"))
    L.pop()

proc collect(batch: var BlockBatch, page: seq[BlockObservation], covered, truncated: bool) =
  ## Stop at the first wrapped coordinate. A budget or coverage gap stays partial.
  inc batch.requested
  batch.complete = batch.complete and covered
  var seen: HashSet[(int, int, int)]
  for cell in batch.rows: seen.incl (cell.x, cell.y, cell.z)
  for i, cell in page:
    if seen.containsOrIncl((cell.x, cell.y, cell.z)):
      batch.done = true
      return
    batch.rows.add cell
    batch.after = some($cell.x & "," & $cell.y & "," & $cell.z)
    if batch.rows.len == batch.limit:
      batch.done = true
      batch.complete = batch.complete and not truncated and i == page.high
      return
  if page.len < PageSize:
    batch.done = true
  elif batch.requested >= (batch.limit + PageSize - 1) div PageSize:
    batch.done = true
    batch.complete = batch.complete and not truncated

proc luaBlockBatch*(L: PState): cint {.cdecl.} =
  ## Keep yielding for Minecraft in Lua and merge its observation pages here.
  var batch: BlockBatch
  if L.kind(1) == TNIL:
    batch.limit = clamp(L.toNumber(2, PageSize.float), 0.0, SurveyLimit.float).int
    batch.done = batch.limit == 0
    batch.complete = not batch.done
  else:
    batch = BlockBatch(limit: L.intField(1, "limit").get(0), requested: L.intField(1, "requested").get(0),
      done: L.boolField(1, "done"), complete: L.boolField(1, "complete"), after: L.optionalTextField(1, "after"))
    if batch.limit notin 1..SurveyLimit or batch.done or L.kind(2) != TTABLE:
      raise newException(ValueError, "expected an unfinished block survey and its observed page")
    discard L.getfield(1, "rows")
    batch.rows = L.readRows(-1, batch.limit)
    L.pop()
    batch.collect(L.readRows(2, PageSize), not L.provenFalse(2, "complete"), L.boolField(2, "truncated"))
  L.pushRecord(batch)
  1
