## Supply observed blocks to the typed chest-label geometry.

import
  std/options,
  ../[lua53, lua_fields, lua_values, terrain_skills],
  ../terrain_skills/lua_box,
  labels

proc readChestLabel(L: PState, row: cint): Option[ChestLabel] =
  ## Read the existing flat receipt without treating missing coordinates as zero.
  if L.kind(row) != TTABLE: return
  let (x, y, z) = (L.intField(row, "x"), L.intField(row, "y"), L.intField(row, "z"))
  if x.isNone or y.isNone or z.isNone: return
  let tick = L.intField(row, "tick")
  some(ChestLabel(x: x.get(), y: y.get(), z: z.get(), category: L.textField(row, "category"),
    storageId: L.optionalTextField(row, "storageId"), reason: L.optionalTextField(row, "reason"),
    tick: (if tick.isSome: some(tick.get().int64) else: none(int64))))

proc luaChestLabelKey(L: PState): cint {.cdecl.} =
  ## Return the shared saved-coordinate key for this label.
  let label = L.readChestLabel(1)
  if label.isSome: L.pushstring(label.get().labelKey)
  else: L.pushnil()
  1

proc labelAt(L: PState, queue: cint, key: cstring): Option[ChestLabel] =
  ## Read one receipt under its original key.
  discard L.getfield(queue, key)
  result = L.readChestLabel(-1)
  L.pop()

proc luaQueueChestLabel(L: PState): cint {.cdecl.} =
  ## Store a placed label or retry the same receipt without replacing newer work.
  let candidate = L.readChestLabel(2)
  var changed = false
  if L.kind(1) == TTABLE and candidate.isSome:
    var target = candidate.get()
    target.category = L.toString(3)
    let key = target.labelKey
    if not L.toBool(7) or updateLabelRetry(L.labelAt(1, key.cstring), L.readChestLabel(6), target):
      target.reason = if L.kind(4) == TSTRING: some(L.toString(4)) else: none(string)
      target.tick = some(L.toInt(5))
      L.pushRecord(target)
      L.setfield(1, key.cstring)
      changed = true
  L.pushbool(changed)
  1

proc luaFinishChestLabel(L: PState): cint {.cdecl.} =
  ## Retire only the receipt confirmed by this attempt.
  let confirmed = L.readChestLabel(2)
  var changed = false
  if L.kind(1) == TTABLE and confirmed.isSome:
    let target = confirmed.get()
    let key = target.labelKey
    let current = L.labelAt(1, key.cstring)
    if current.isSome and updateLabelRetry(current, L.readChestLabel(3), target):
      L.pushnil()
      L.setfield(1, key.cstring)
      changed = true
  L.pushbool(changed)
  1

proc luaStorageLabelsDue(L: PState): cint {.cdecl.} =
  ## Check whether the actor still has label work to do.
  var queued = false
  if L.kind(1) == TTABLE:
    L.pushnil()
    queued = L.next(1) != 0
    if queued: L.pop(2)
  L.pushbool(storageLabelsDue(queued, L.toBool(2), L.toString(3)))
  1

proc readPlannedLabels(L: PState): seq[ChestLabel] =
  ## Consider only settlement furniture with an actual chest label category.
  if L.kind(1) != TTABLE: return
  L.pushnil()
  while L.next(1) != 0:
    if L.kind(-1) == TTABLE:
      if L.getfield(-1, "furniture") == TTABLE:
        let furniture = L.absIndex(-1)
        var row = 1
        while L.geti(furniture, row) == TTABLE:
          if L.textField(-1, "item") == "chest":
            let target = L.readChestLabel(-1)
            if target.isSome and target.get().category != "": result.add target.get()
          L.pop()
          inc row
        L.pop()
      L.pop()
    L.pop()

proc luaStorageLabelTargets(L: PState): cint {.cdecl.} =
  ## Return typed label work in the existing order for this labeling pass.
  let only = L.readChestLabel(3)
  var planned, queued: seq[ChestLabel]
  if L.kind(3) == TNIL:
    planned = L.readPlannedLabels()
    if L.kind(2) == TTABLE:
      L.pushnil()
      while L.next(2) != 0:
        let label = L.readChestLabel(-1)
        if label.isSome: queued.add label.get()
        L.pop()
  var categories: seq[string]
  var row = 1
  while L.geti(4, row) == TSTRING:
    categories.add L.toString(-1)
    L.pop()
    inc row
  L.pop()
  L.pushRecord(orderedLabelTargets(planned, queued, only, categories))
  1

proc luaChestLabelTargetState(L: PState): cint {.cdecl.} =
  ## Compare the current observation with the retained target's identity.
  let target = L.readChestLabel(1)
  let state = if target.isSome and L.kind(2) == TTABLE:
      chestLabelTargetState(target.get(), L.textField(2, "block"), L.optionalTextField(2, "storageId"))
    else: labelTargetMissing
  L.pushstring($state)
  1

proc luaLabelStances(L: PState): cint {.cdecl.} =
  ## Return candidate faces and standing cells for the exact target.
  let chest = (L.intField(3, "x").get(), L.intField(3, "y").get(), L.intField(3, "z").get())
  let feet = Feet(x: L.numberField(4, "x"), y: L.numberField(4, "y"), z: L.numberField(4, "z"))
  let preferred = if L.kind(5) == TTABLE: L.intField(5, "face") else: none(int)
  L.pushRecord(L.readBox(1, 2).labelStances(chest, feet, preferred))
  1

proc luaLabelLines(L: PState): cint {.cdecl.} =
  let lines = labelLines(L.toString(1), L.toString(2))
  L.createtable(lines.len.cint, 0)
  for index, line in lines:
    L.pushstring(line)
    L.seti(-2, index + 1)
  1

proc signSide(L: PState; field: cstring): Option[SignLines] =
  if L.getfield(1, field) != TTABLE:
    L.pop()
    return
  let side = L.gettop()
  var lines: SignLines
  for index, line in lines.mpairs:
    if L.geti(side, index + 1) != TSTRING:
      L.pop(2)
      return
    line = L.toString(-1)
    L.pop()
  L.pop()
  some(lines)

proc luaLabelState(L: PState): cint {.cdecl.} =
  var state = labelUnknown
  if L.kind(1) == TTABLE: state = labelState(L.signSide("front"), L.signSide("back"), L.toString(2), L.toString(3))
  L.pushstring($state)
  1

proc registerChestLabels*(L: PState) =
  ## Share the observed stance decision with the label executor.
  L.register("nativeLabelStances", luaLabelStances)
  L.register("nativeLabelLines", luaLabelLines)
  L.register("nativeLabelState", luaLabelState)
  L.register("nativeChestLabelKey", luaChestLabelKey)
  L.register("nativeQueueChestLabel", luaQueueChestLabel)
  L.register("nativeFinishChestLabel", luaFinishChestLabel)
  L.register("nativeStorageLabelsDue", luaStorageLabelsDue)
  L.register("nativeStorageLabelTargets", luaStorageLabelTargets)
  L.register("nativeChestLabelTargetState", luaChestLabelTargetState)
