## Update only the known outcome fields of the original Lua request.

import
  std/options,
  ../[craft_outcomes, lua53, lua_fields, lua_values],
  ./recovery

proc requestDescription(L: PState, index: cint): RequestDescription =
  ## Read the saved output list if present, including an explicit empty list.
  result = RequestDescription(kind: L.textField(index, "kind"),
    item: L.optionalTextField(index, "item").get("ore"),
    place: L.optionalTextField(index, "placeName").get("the requested place"),
    trip: L.boolField(index, "tripRequested"))
  if L.getfield(index, "outputs") == TTABLE:
    let tableIndex = L.absIndex(-1)
    var
      outputs: seq[RequestOutputLabel]
      next = 1
    while L.geti(tableIndex, next) == TTABLE:
      outputs.add RequestOutputLabel(item: L.textField(-1, "item"), count: L.intField(-1, "count").get(0))
      L.pop()
      inc next
    L.pop()
    result.outputs = some(outputs)
  L.pop()

proc luaCommitRequestFailure(L: PState): cint {.cdecl.} =
  ## Apply the retry and notice once, preserving every other receipt field.
  if L.kind(1) != TTABLE: return 0
  var retry: Option[float64]
  if L.kind(4) == TTABLE:
    if L.getfield(4, "retryAt") == TNUMBER: retry = some(L.toNumber(-1))
    L.pop()
  let deadline = if L.getfield(1, "retryAt") == TNUMBER: some(L.toNumber(-1)) else: none(float64)
  L.pop()
  let update = requestFailure(L.textField(1, "status"), L.intField(1, "failures").get(0),
    L.toBool(2), L.toInt(3), deadline, retry, L.requestDescription(1))
  if update.isNone: return 0
  let
    outcome = update.get()
    changed = L.textField(1, "notice") != outcome.notice
  for key, field in outcome.fieldPairs:
    L.pushRecord(field)
    L.setfield(1, key.cstring)
  L.pushbool(true)
  if changed: L.pushstring(outcome.notice)
  else: L.pushnil()
  2

proc hasEntries(L: PState, record: cint, name: cstring): bool =
  ## Inspect the presence of any retained custody entries in this checkpoint.
  if L.getfield(record, name) == TTABLE:
    L.pushnil()
    result = L.next(-2) != 0
    if result: L.pop(2)
  L.pop()

proc luaOwnsRequestWork(L: PState): cint {.cdecl.} =
  ## Keep actual temporary blocks, excavations and unconfirmed actions for cleanup.
  let hasPending = L.getfield(1, "pending") != TNIL
  L.pop()
  var hasPillar = false
  if L.getfield(1, "plan") == TTABLE:
    hasPillar = L.getfield(-1, "treeScaffold") != TNIL
    L.pop()
  L.pop()
  L.pushbool(hasPending or hasPillar or L.hasEntries(1, "temporary") or L.hasEntries(1, "excavations"))
  1

proc luaJoinedItems(L: PState): cint {.cdecl.} =
  ## Format item lists consistently between Lua callers and native outcomes.
  var
    descriptions: seq[string]
    index = 1
  while L.geti(1, index) in {TSTRING, TNUMBER}:
    descriptions.add L.toString(-1)
    L.pop()
    inc index
  L.pop()
  L.pushstring(joinedItems(descriptions))
  1

proc registerRequestRecovery*(L: PState) =
  ## Supply typed recovery decisions and receipt wording to the policy.
  L.register("nativeCommitRequestFailure", luaCommitRequestFailure)
  L.register("nativeOwnsRequestWork", luaOwnsRequestWork)
  L.register("nativeJoinedItems", luaJoinedItems)
