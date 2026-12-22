## Bind Lua replies and decisions to the original authenticated conversation.

import
  std/[json, locks, monotimes, options, strutils, tables],
  jsony,
  ../[agent_reply, game_actions, lua53, lua_values, memories, memory_tool_wire, ownership, policy_state],
  ../bot/types,
  ../observations/[adventure_stories, block_map, chat_location, discoveries, settlement_brief],
  ../folks as conversation,
  ./[actors, game_view, logging, mine_memory, world_queries]

var publicRecipients*: Table[string, seq[string]]

proc deliveryContext(folk: Folk): tuple[recipient,actor,sender:string] =
  ## Keep event replies and resumable request updates in their original channel.
  if folk.inChat: return (folk.activeChat.recipient,folk.activeChat.actor,folk.activeChat.sender)
  let job=folk.memory{"__job"}
  if job!=nil and job{"kind"}.getStr=="approach_player":
    return (job{"payload","recipient"}.getStr,job{"payload","actor"}.getStr,job{"payload","sender"}.getStr)
  if job!=nil and job{"kind"}.getStr=="request":
    let id=job{"payload","id"}.getInt
    let requests=folk.memory{"requests"}
    if requests!=nil and requests.kind==JArray:
      for request in requests:
        if request{"id"}.getInt==id:
          return (request{"recipient"}.getStr,request{"actor"}.getStr,request{"sender"}.getStr)

proc luaSay(L: PState): cint {.cdecl.} =
  ## Publish a companion reply on the original public or private conversation.
  if cur.memory{"__remote"}.getBool(): return 0
  if L.toString(1).len > 4096: raise newException(ValueError, "chat message exceeds size limit")
  var recipient=cur.deliveryContext().recipient
  if L.kind(2)==TSTRING:
    let key=L.toString(2)
    var matched=false
    let chats=cur.memory{"pending_chats"}
    if chats!=nil and chats.kind==JArray:
      for chat in chats:
        if chat{"key"}.getStr==key:
          recipient=chat{"recipient"}.getStr
          matched=true
          break
    if not matched: raise newException(ValueError,"the pending chat reply context is unavailable")
  let text=L.toString(1)
  if cur.handlingAction and recipient==cur.activeChat.recipient:
    cur.actionMessages.add text
    return 0
  if cur.agentEvidence.entries.len != 0 and cur.inChat and recipient==cur.activeChat.recipient:
    try: conversation.rememberAgentTools(cur.name,recipient,cur.agentEvidence,text,cur.agentQueuedAt)
    except CatchableError: discard
    cur.agentEvidence.entries.setLen(0)
  try:
    conversation.say(cur.name, text, recipient)
  except CatchableError:
    discard

proc luaRemoteSay(L: PState): cint {.cdecl.} =
  ## Send authenticated remote speech with the original recipient and rate limit.
  if cur.remoteLease == "" or ownership.owned(cur.name): return 0
  let bound = L.toBool(3)
  let recipient = L.toString(2)
  if recipient != "" and (not bound or not ownership.validUuid(recipient)): return 0
  let last = cur.memory{"__remote_spoke"}.getBiggestInt()
  let interval = if bound: 20 else: 300
  if last > 0 and tickNow >= last and tickNow - last < interval: return 0
  conversation.say(cur.name, L.toString(1), recipient)
  cur.memory["__remote_spoke"] = %tickNow
  cur.memoryDirty = true
  L.pushbool(true)
  1

proc luaNotifyRequester(L: PState): cint {.cdecl.} =
  ## notifyRequester(id, text): send `text` on the original public or private
  ## route recorded with remembered request `id`.
  if L.toString(2).len > 4096: raise newException(ValueError, "chat message exceeds size limit")
  let id = L.toInt(1)
  let requests = cur.memory{"requests"}
  if requests != nil and requests.kind == JArray:
    for request in requests:
      if request{"id"}.getInt == id:
        try: conversation.say(cur.name, L.toString(2), request{"recipient"}.getStr)
        except CatchableError: discard
        return 0
  raise newException(ValueError, "the request reply route is unavailable")

proc observedChatHint(folk: Folk, hint: string): string =
  ## Correct asserted surface context with the loaded block immediately above head height.
  let
    p = folk.botGridPos()
    height = folk.memory{"idle", "home", "y"}
    homeY = if height != nil and height.kind in {JInt, JFloat}: some(height.getFloat()) else: none(float)
  terrainChatHint(hint, folk.lastView.y, homeY, folk.localBlockAt((p.x, p.y + 2, p.z)))

proc luaReply(L: PState): cint {.cdecl.} =
  ## Request a conversational reply with optional message, activity context, and explicit recipient channel.
  if L.toString(1).len > 16_384: raise newException(ValueError, "reply hint exceeds size limit")
  if L.toString(2).len > 4096: raise newException(ValueError, "reply message exceeds size limit")
  try:
    let context=cur.deliveryContext()
    let access=L.toString(5)
    if access notin ["","remember","forget"]: raise newException(ValueError,"invalid memory access")
    let speakerAt=if L.kind(6)==TTABLE: $L.toJson(6) else: ""
    if speakerAt.len>4096: raise newException(ValueError,"speaker observation exceeds size limit")
    let recipientOverride=if L.gettop()>=7 and L.kind(7)==TSTRING: L.toString(7) else: ""
    let recipient=if context.recipient.len>0: context.recipient else: recipientOverride
    let sender=if context.sender.len>0: context.sender else: recipientOverride
    conversation.reply(cur.name, cur.observedChatHint(L.toString(1)), L.toString(2), L.kind(3) <= TNIL or L.toBool(3),
      L.toBool(4),recipient,context.actor,access,sender,cur.memory{"display_name"}.getStr,speakerAt)
  except CatchableError:
    discard

proc readOfferedActions(L: PState, index: cint): conversation.OfferedActions =
  ## Read the game's action descriptions directly from its Lua table.
  let index = L.absIndex(index)
  let top = L.gettop()
  defer: L.settop(top)
  result.available = true
  L.pushnil()
  while L.next(index) != 0:
    if L.kind(-2) != TSTRING or L.kind(-1) != TSTRING:
      raise newException(ValueError, "action names and descriptions must be strings")
    result.descriptions[L.toString(-2)] = L.toString(-1)
    L.pop()
  result.descriptions.sort(proc(a, b: (string, string)): int = cmp(a[0], b[0]))

proc luaAgentTurn(L: PState): cint {.cdecl.} =
  ## Enqueue one agent turn bound to the authenticated pending chat.
  if not conversation.storagePlannerRunning() or cur.staging or cur.memory{"__remote"}.getBool(): return 0
  let key = L.toString(1)
  let intent = L.toString(2)
  let hint = L.toString(3)
  L.pushbool(false)
  if not intent.startsWith("intent:") or key != intent.replace("intent:", "agent:") or
      key.len > 128 or hint.len > 4096 or key in cur.pending or cur.pending.len >= 16 or
      L.kind(4)!=TTABLE:
    return 1
  let offered = L.readOfferedActions(4)
  if toJson(offered.descriptions).len > 16_384: return 1
  let chats = cur.memory{"pending_chats"}
  if chats == nil or chats.kind != JArray: return 1
  for chat in chats:
    if chat{"key"}.getStr != intent: continue
    let message=chat{"text"}.getStr
    let actor=chat{"actor"}.getStr
    if message.len>4096: return 1
    let observed=chat{"observed"}
    try:
      conversation.reply(cur.name, cur.observedChatHint(hint), message, includeStatus = false,
        recipient = chat{"recipient"}.getStr, actor = actor,
        canEditMemory = ownership.validUuid(actor),
        speakerAt = (if observed.isNil or observed.kind!=JObject: "" else: $observed),
        speaker = chat{"sender"}.getStr, displayName = cur.memory{"display_name"}.getStr,
        storageKey = key, agentActions = offered)
    except CatchableError:
      return 1
    cur.pending.add key
    cur.agentChats[key] = Event(kind: ekChat, senderId: chat{"senderId"}.getInt.int32,
      sender: chat{"sender"}.getStr, text: message, key: chat{"messageKey"}.getStr,
      recipient: chat{"recipient"}.getStr, actor: chat{"actor"}.getStr)
    L.pop()
    L.pushbool(true)
    break
  1

proc luaPilotGoal(L: PState): cint {.cdecl.} =
  ## Submit one Autopilot or Idle goal to the common chat agent with offered actions (silent captureAction).
  let
    key = L.toString(1)
    goal = L.toString(2)
    context = L.toString(3)
    actor = if L.gettop() >= 5 and L.kind(5) == TSTRING: L.toString(5) else: ""
  L.pushbool(false)
  let validKey = key.startsWith("agent:pilot:") or key.startsWith("agent:idle:") or
    key.startsWith("agent:recovery:")
  # The Lua deadline releases the bot, but the model can still be working.
  # Use the existing deterministic choice until that turn actually returns.
  if key.startsWith("agent:idle:") and cur.pending.len > 0: return 1
  if key.startsWith("agent:recovery:"):
    for p in cur.pending:
      if p.startsWith("agent:recovery:"): return 1
  if not conversation.storagePlannerRunning() or cur.staging or cur.memory{"__remote"}.getBool() or
      not validKey or key.len > 128 or key in cur.pending or cur.pending.len >= 16 or
      goal.len notin 1..1000 or context.len > 16384 or L.kind(4) != TTABLE:
    return 1
  var actions = L.readOfferedActions(4)
  var observed = context
  if key.startsWith("agent:idle:"):
    let localMap = cur.snapshotBlockMap(BlockMapArguments())
    if localMap.walk_targets.len == 0: actions.descriptions.del("walk_to")
    observed.add "\nCurrent local block map and exact walk targets:\n" & toJson(localMap)
  if toJson(actions.descriptions).len > 16_384: return 1
  try:
    conversation.reply(cur.name, observed, goal, includeStatus = false, actor = actor,
      displayName = cur.memory{"display_name"}.getStr, storageKey = key,
      agentActions = actions, captureAction = true, actionSlots = 8)
  except CatchableError:
    return 1
  cur.pending.add key
  L.pop()
  L.pushbool(true)
  1

proc luaRecallMemories(L: PState): cint {.cdecl.} =
  ## recallMemories([maxCount]) -> array of cached remembered fact strings ("key: value") without disk I/O.
  let maxCount = if L.gettop() >= 1 and L.kind(1) == TNUMBER: clamp(L.toInt(1).int, 1, 32) else: 12
  var items: seq[string]
  try:
    items = memories.listFacts(memories.factsDirectory, cur.name, maxCount)
  except CatchableError:
    discard
  L.createtable(items.len.cint, 0)
  for i, fact in items:
    L.pushstring(fact)
    L.seti(-2, i + 1)
  1

proc luaAgentPending(L: PState): cint {.cdecl.} =
  ## Report whether the original tool-calling turn is queued or running.
  L.pushbool(L.toString(1) in cur.pending)
  1

proc luaRecallLocation(L: PState): cint {.cdecl.} =
  ## recallLocation(name, actor, private) -> {x,y,z,key,scope} or nil, reason.
  ## Resolves a named place only from player-taught facts visible to that
  ## speaker and channel, using the cached store without file IO; reasons are
  ## "unknown", "no coordinates", "ambiguous", "pending" or "unavailable".
  if L.toString(1).len > 128 or L.toString(2).len > 64:
    raise newException(ValueError, "location lookup exceeds size limit")
  var found: PlaceLookup
  try:
    found = memories.locate(memories.factsDirectory, cur.name, L.toString(2), L.toBool(3), L.toString(1))
  except CatchableError as error:
    log(cur.name & ": remembered location lookup failed: " & error.msg)
    found = PlaceLookup(ok: false, reason: plUnavailable)
  if found.ok:
    L.createtable(0, 6)
    L.pushbool(true)
    L.setfield(-2, "ok")
    for (axis, value) in [("x", found.position.x), ("y", found.position.y), ("z", found.position.z)]:
      L.pushnumber(value)
      L.setfield(-2, axis.cstring)
    L.pushstring(found.key)
    L.setfield(-2, "key")
    L.pushstring(found.scope)
    L.setfield(-2, "scope")
    return 1
  L.pushnil()
  L.pushstring($found.reason)
  2

proc deliverAgentTurn*(turn: conversation.StorageTurn) =
  ## Attach the completed turn to the original pending actor event.
  if turn.folk notin folkByName or not turn.key.startsWith("agent:"): return
  let folk=folkByName[turn.folk]
  let index=folk.pending.find(turn.key)
  if index<0: return
  folk.pending.delete(index)
  withLock eventLock:
    if turn.key.startsWith("agent:pilot:") or turn.key.startsWith("agent:idle:") or
        turn.key.startsWith("agent:recovery:"):
      if turn.selectedAction.isSome:
        let action = turn.selectedAction.get()
        folk.events.add Event(kind: ekGoal, key: turn.key, choice: action.choice,
          arguments: some(action.arguments))
      else:
        folk.events.add Event(kind: ekGoal, key: turn.key, text: turn.details.replyText())
    else:
      folk.events.add Event(kind:ekAgentReply,key:turn.key,reply:turn.details,
        agentEvidence:turn.evidence,agentQueuedAt:turn.queuedAt)

proc pushActionArguments*(L: PState, arguments: ActionArguments) =
  ## Pass validated goals and actions to their Lua callbacks without JSON conversion.
  L.createtable(0, 4)
  L.createtable(arguments.items.len.cint, 0)
  for index, item in arguments.items:
    L.createtable(0, 2)
    L.pushstring(item.item)
    L.setfield(-2, "item")
    L.pushinteger(item.count)
    L.setfield(-2, "count")
    L.seti(-2, index + 1)
  L.setfield(-2, "items")
  L.pushinteger(arguments.malformed)
  L.setfield(-2, "malformed")
  L.pushstring(arguments.name)
  L.setfield(-2, "name")
  if arguments.project.isSome:
    L.pushstring(arguments.project.get())
    L.setfield(-2, "project")
  if arguments.destination.isSome:
    L.pushstring(arguments.destination.get())
    L.setfield(-2, "destination")
  if arguments.building.isSome:
    L.pushstring(arguments.building.get())
    L.setfield(-2, "building")
  if arguments.code.isSome:
    L.pushstring(arguments.code.get())
    L.setfield(-2, "code")
  if arguments.count.isSome:
    L.pushinteger(arguments.count.get())
    L.setfield(-2, "count")
  if arguments.x.isSome:
    L.pushinteger(arguments.x.get())
    L.setfield(-2, "x")
  if arguments.y.isSome:
    L.pushinteger(arguments.y.get())
    L.setfield(-2, "y")
  if arguments.z.isSome:
    L.pushinteger(arguments.z.get())
    L.setfield(-2, "z")
  if arguments.design.isSome:
    let design = arguments.design.get()
    L.createtable(0, 2)
    L.createtable(0, design.palette.len.cint)
    for entry in design.palette:
      L.pushstring(entry.item)
      L.setfield(-2, entry.symbol.cstring)
    L.setfield(-2, "palette")
    L.createtable(design.layers.len.cint, 0)
    for index, layer in design.layers:
      L.pushstring(layer.replace('/', '\n'))
      L.seti(-2, index + 1)
    L.setfield(-2, "layers")
    L.setfield(-2, "design")
  if arguments.structure.isSome:
    let spec = arguments.structure.get()
    L.createtable(0, 4)
    L.pushstring(spec.shape)
    L.setfield(-2, "shape")
    L.pushinteger(spec.width)
    L.setfield(-2, "width")
    L.pushinteger(spec.height)
    L.setfield(-2, "height")
    L.pushinteger(spec.depth)
    L.setfield(-2, "depth")
    L.setfield(-2, "structure")

proc luaSettlementBrief(L: PState): cint {.cdecl.} =
  ## settlementBrief([stockTable]) -> concise Nim-formatted architectural palette, builds, and scenic discoveries.
  var stock = initTable[string, int]()
  if L.gettop() >= 1 and L.kind(1) == TTABLE:
    let doc = L.toJson(1)
    if doc.kind == JObject:
      for k, v in doc.pairs:
        if v.kind == JInt:
          stock[k] = v.getInt()
  let
    landmarks = cur.memory{"built_landmarks"}
    discoveries = cur.memory{"world_discoveries"}
    clearPlots = if not cur.lastView.nonOverworld:
      findLocalClearPlots(cur.botGridPos(), proc(pos: BlockPos): string = cur.localBlockAt(pos),
        maxPlots = 3, completedPlots = cur.settlementPlots())
    else: @[]
  var brief = formatSettlementBrief(cur.lastView.inventory, stock, landmarks, discoveries, clearPlots)
  let discRecap = formatJournalRecap(nil, discoveries, forIdle = true)
  if discRecap.len > 0:
    if brief.len > 0: brief.add " "
    brief.add discRecap
  L.pushstring(brief)
  1

proc luaRecordBuiltLandmark(L: PState): cint {.cdecl.} =
  ## recordBuiltLandmark(kind, x, y, z, [blocksPlaced]) -> persist a memorable privacy-safe built landmark.
  if cur.staging or L.gettop() < 4:
    L.pushnil()
    return 1
  let
    rawKind = L.toString(1)
    lx = L.toInt(2).int
    ly = L.toInt(3).int
    lz = L.toInt(4).int
    placed = if L.gettop() >= 5 and L.kind(5) == TNUMBER: L.toInt(5).int else: 0
    entry = makeBuiltLandmark(rawKind, lx, ly, lz, placed, tickNow)
  if entry == nil:
    L.pushnil()
    return 1
  var existing = cur.memory{"built_landmarks"}
  if upsertBuiltLandmark(existing, entry):
    cur.memory["built_landmarks"] = existing
    cur.memoryDirty = true
    L.pushJson(entry)
    return 1
  L.pushnil()
  1

proc luaRecordDiscovery(L: PState): cint {.cdecl.} =
  ## recordDiscovery([homeTable]) -> scan local 9x5x9 snapshot for a new scenic discovery and persist it.
  if cur.staging:
    L.pushnil()
    return 1
  var home = none(BlockPos)
  if L.gettop() >= 1 and L.kind(1) == TTABLE:
    let hdoc = L.toJson(1)
    if hdoc.kind == JObject and hdoc.hasKey("x") and hdoc.hasKey("y") and hdoc.hasKey("z"):
      home = some((hdoc{"x"}.getInt, hdoc{"y"}.getInt, hdoc{"z"}.getInt))
  elif cur.memory{"idle", "home"} != nil:
    let hdoc = cur.memory{"idle", "home"}
    if hdoc.kind == JObject and hdoc.hasKey("x") and hdoc.hasKey("y") and hdoc.hasKey("z"):
      home = some((hdoc{"x"}.getInt, hdoc{"y"}.getInt, hdoc{"z"}.getInt))
  var village = none(tuple[x, z: int])
  var vdoc = cur.memory{"nearest_village"}
  if vdoc == nil or vdoc.kind != JObject:
    vdoc = cur.memory{"village"}
  if vdoc != nil and vdoc.kind == JObject and vdoc.hasKey("x") and vdoc.hasKey("z"):
    village = some((vdoc{"x"}.getInt, vdoc{"z"}.getInt))
  var existing = cur.memory{"world_discoveries"}
  let found = detectScenicDiscovery(cur.botGridPos(), cur.lastView.nonOverworld,
    cur.lastView.nearStructure, home, village, existing, tickNow,
    proc(pos: BlockPos): string = cur.localBlockAt(pos))
  if found.isSome and appendDiscovery(existing, found.get()):
    cur.memory["world_discoveries"] = existing
    cur.memoryDirty = true
    L.pushJson(found.get())
    return 1
  L.pushnil()
  1

proc luaRecordAdventure(L: PState): cint {.cdecl.} =
  ## recordAdventure(taskKind, message, [x, y, z]) -> persist a deduped privacy-safe adventure story.
  if cur.staging or L.gettop() < 2:
    L.pushnil()
    return 1
  let
    taskKind = L.toString(1)
    msg = L.toString(2)
    grid = cur.botGridPos()
  var
    ax = grid.x
    ay = grid.y
    az = grid.z
  if L.gettop() >= 5 and L.kind(3) == TNUMBER and L.kind(4) == TNUMBER and L.kind(5) == TNUMBER:
    ax = int(L.toNumber(3))
    ay = int(L.toNumber(4))
    az = int(L.toNumber(5))
  let entry = makeAdventureStory(taskKind, msg, ax, ay, az, tickNow)
  if entry == nil:
    L.pushnil()
    return 1
  var existing = cur.memory{"adventure_stories"}
  if upsertAdventureStory(existing, entry):
    cur.memory["adventure_stories"] = existing
    cur.memoryDirty = true
    L.pushJson(entry)
    return 1
  L.pushnil()
  1

proc luaJournalRecap(L: PState): cint {.cdecl.} =
  ## journalRecap([forIdle]) -> compact privacy-safe summary of recent builds, adventures, and scenic discoveries.
  let forIdle = L.gettop() >= 1 and L.kind(1) == TBOOLEAN and L.toBool(1)
  L.pushstring(formatJournalRecap(cur.memory{"built_landmarks"}, cur.memory{"world_discoveries"},
    forIdle, cur.memory{"adventure_stories"}))
  1

proc luaPlanTourStops(L: PState): cint {.cdecl.} =
  ## planTourStops([query]) -> ordered stop list of recent builds and scenic discoveries for guided tours.
  let query = if L.gettop() >= 1 and L.kind(1) == TSTRING: L.toString(1) else: ""
  let stops = planTourStops(cur.memory{"built_landmarks"}, cur.memory{"world_discoveries"},
    query, cur.lastView.x, cur.lastView.y, cur.lastView.z)
  L.pushJson(stops)
  1

proc luaPollVrWelcome(L: PState): cint {.cdecl.} =
  ## pollVrWelcome(safeToGreet) -> bounded, cooldown-gated welcome catch-up when a player returns.
  let safe = L.gettop() >= 1 and L.toBool(1)
  var state = cur.memory{"vr_welcome"}
  let hadState = state != nil and state.kind == JObject
  let (msg, dirty) = evaluateVrWelcome(cur.lastView.x, cur.lastView.z, cur.lastView.players, safe,
    tickNow, state, cur.memory{"built_landmarks"}, cur.memory{"world_discoveries"}, cur.memory{"adventure_stories"})
  if not hadState or dirty:
    cur.memory["vr_welcome"] = state
  if dirty:
    cur.memoryDirty = true
  L.pushstring(msg)
  1

proc luaBookmarkSpot(L: PState): cint {.cdecl.} =
  ## bookmarkSpot([label], [x, y, z]) -> persist a privacy-safe player-requested spot in world_discoveries.
  if cur.staging:
    L.pushnil()
    return 1
  let rawLabel = if L.gettop() >= 1 and L.kind(1) == TSTRING: L.toString(1) else: ""
  let grid = cur.botGridPos()
  var
    bx = grid.x
    by = grid.y
    bz = grid.z
  if L.gettop() >= 4 and L.kind(2) == TNUMBER and L.kind(3) == TNUMBER and L.kind(4) == TNUMBER:
    bx = int(L.toNumber(2))
    by = int(L.toNumber(3))
    bz = int(L.toNumber(4))
  let entry = makePlayerBookmark(rawLabel, bx, by, bz, tickNow)
  var existing = cur.memory{"world_discoveries"}
  if upsertPlayerBookmark(existing, entry):
    cur.memory["world_discoveries"] = existing
    cur.memoryDirty = true
    L.pushJson(entry)
    return 1
  L.pushnil()
  1

proc luaCreativePitch(L: PState): cint {.cdecl.} =
  ## creativePitch([stockTable]) -> instant compact VR pitch of 2-3 terrain/stock-matched build ideas.
  var stock = initTable[string, int]()
  if L.gettop() >= 1 and L.kind(1) == TTABLE:
    let doc = L.toJson(1)
    if doc.kind == JObject:
      for k, v in doc:
        if v.kind in {JInt, JFloat}:
          stock[k] = v.getInt
  L.pushstring(formatCreativePitch(cur.lastView.inventory, stock,
    cur.memory{"built_landmarks"}, cur.memory{"world_discoveries"}))
  1

proc luaMorningCheckin(L: PState): cint {.cdecl.} =
  ## morningCheckin([playerName], [stockTable]) -> dawn co-op greeting pitching a fresh unbuilt idea.
  let playerName = if L.gettop() >= 1 and L.kind(1) == TSTRING: L.toString(1) else: ""
  var stock = initTable[string, int]()
  if L.gettop() >= 2 and L.kind(2) == TTABLE:
    let doc = L.toJson(2)
    if doc.kind == JObject:
      for k, v in doc:
        if v.kind in {JInt, JFloat}:
          stock[k] = v.getInt
  let pitch = formatCreativePitch(cur.lastView.inventory, stock,
    cur.memory{"built_landmarks"}, cur.memory{"world_discoveries"})
  L.pushstring(formatMorningCheckin(playerName, pitch, cur.memory{"adventure_stories"}))
  1

proc luaSharedWorldRecap(L: PState): cint {.cdecl.} =
  ## sharedWorldRecap() -> privacy-safe VR rundown of original builds, player bookmarks, adventures, and scenic discoveries.
  L.pushstring(formatSharedWorldRundown(cur.memory{"built_landmarks"}, cur.memory{"world_discoveries"},
    cur.memory{"adventure_stories"}))
  1

proc luaAdventureCatchup(L: PState): cint {.cdecl.} =
  ## adventureCatchup() -> natural spoken storytelling recap weaving recent adventures, builds, and scenic finds.
  L.pushstring(formatAdventureCatchup(cur.memory{"built_landmarks"}, cur.memory{"world_discoveries"},
    cur.memory{"adventure_stories"}))
  1

proc luaCoopBuildBrief(L: PState): cint {.cdecl.} =
  ## coopBuildBrief(theme, [ax, ay, az], [stockTable]) -> clear-plot + palette + creative theme brief for VR chat.
  let theme = if L.gettop() >= 1 and L.kind(1) == TSTRING: L.toString(1) else: ""
  var anchor = cur.botGridPos()
  if L.gettop() >= 4 and L.kind(2) == TNUMBER and L.kind(3) == TNUMBER and L.kind(4) == TNUMBER:
    anchor = (int(L.toNumber(2)), int(L.toNumber(3)), int(L.toNumber(4)))
  var stock = initTable[string, int]()
  if L.gettop() >= 5 and L.kind(5) == TTABLE:
    let doc = L.toJson(5)
    if doc.kind == JObject:
      for k, v in doc:
        if v.kind in {JInt, JFloat}:
          stock[k] = v.getInt
  let botGrid = cur.botGridPos()
  let scanCenter =
    if abs(anchor.x - botGrid.x) <= 2 and abs(anchor.y - botGrid.y) <= 1 and abs(anchor.z - botGrid.z) <= 2:
      anchor
    else:
      botGrid
  let clearPlot = findLocalClearPlot(scanCenter, proc(pos: BlockPos): string = cur.localBlockAt(pos),
    completedPlots = cur.settlementPlots())
  L.pushstring(formatCoopCreativeBuildBrief(theme, anchor, cur.lastView.inventory, stock,
    cur.memory{"built_landmarks"}, cur.memory{"world_discoveries"}, clearPlot))
  1

proc luaNearbySightseeing(L: PState): cint {.cdecl.} =
  ## nearbySightseeing([seenTable], [radius]) -> nearest unmentioned landmark/discovery for sightseeing commentary.
  var seen: JsonNode = nil
  if L.gettop() >= 1 and L.kind(1) == TTABLE:
    seen = L.toJson(1)
  let radius = if L.gettop() >= 2 and L.kind(2) == TNUMBER: clamp(L.toNumber(2), 4.0, 24.0) else: 14.0
  let found = findNearbySightseeing(cur.lastView.x, cur.lastView.y, cur.lastView.z,
    cur.memory{"built_landmarks"}, cur.memory{"world_discoveries"}, seen, radius)
  if found.isSome:
    L.pushJson(found.get())
  else:
    L.pushnil()
  1

proc registerConversation*(L: PState) =
  ## Register companion and Autopilot conversation callbacks.
  L.register("say", luaSay)
  L.register("remoteSay", luaRemoteSay)
  L.register("notifyRequester", luaNotifyRequester)
  L.register("reply", luaReply)
  L.register("agentTurn", luaAgentTurn)
  L.register("pilotGoal", luaPilotGoal)
  L.register("agentPending", luaAgentPending)
  L.register("recallLocation", luaRecallLocation)
  L.register("recallMemories", luaRecallMemories)
  L.register("settlementBrief", luaSettlementBrief)
  L.register("recordBuiltLandmark", luaRecordBuiltLandmark)
  L.register("recordDiscovery", luaRecordDiscovery)
  L.register("recordAdventure", luaRecordAdventure)
  L.register("bookmarkSpot", luaBookmarkSpot)
  L.register("creativePitch", luaCreativePitch)
  L.register("morningCheckin", luaMorningCheckin)
  L.register("sharedWorldRecap", luaSharedWorldRecap)
  L.register("adventureCatchup", luaAdventureCatchup)
  L.register("coopBuildBrief", luaCoopBuildBrief)
  L.register("journalRecap", luaJournalRecap)
  L.register("planTourStops", luaPlanTourStops)
  L.register("pollVrWelcome", luaPollVrWelcome)
  L.register("nearbySightseeing", luaNearbySightseeing)

proc addressWord(word:string):string =
  ## Normalize one address word without changing the underlying chat text.
  word.strip(chars={'\x00'..'\xff'}-{'a'..'z','A'..'Z','0'..'9','_','@'}).toLowerAscii

proc addressNotice(actor,message:string,candidates:seq[string]) =
  ## Send an ambiguity notice only to the player who addressed these actors.
  var bot=ownership.ownedBot(actor)
  if bot notin folkByName:
    if candidates.len>0: bot=candidates[0]
    else:
      for name in folkByName.keys: bot=name; break
  if bot in folkByName: conversation.say(bot,message)

proc namedBots(word: string): seq[string] =
  ## Find running bots by name or their existing display names.
  ## Stable names are ordinary game addresses. Free-form display nicknames
  ## require @: a nickname such as an English auxiliary is otherwise just
  ## speech, never evidence to reroute/cache another player's bot.
  let name=word.strip(chars={'\x00'..'\xff'}-{'a'..'z','A'..'Z','0'..'9','_'}).toLowerAscii
  for identity in folkByName.keys:
    if identity.toLowerAscii==name: return @[identity]
  if not word.startsWith("@"): return
  for identity,folk in folkByName:
    if name!="" and folk.memory{"display_name"}.getStr.toLowerAscii==name: result.add identity

proc publicAudience(actor, text: string): seq[string] =
  ## Resolve public addressing and continuation for the authenticated sender.
  ## Resolve addresses before creating a bot's chat job. The audience is sticky
  ## until a different explicit bot/group address or removal; private messages
  ## do not switch it. With no saved audience (including cold startup), use the
  ## speaker's own bot. Hot reload retains it. Selection never grants authority.
  let words=text.strip.replace(","," ").replace(":"," ").replace("&"," and ").splitWhitespace
  var i=0
  while i<words.len and namedBots(words[i]).len==0 and
      addressWord(words[i]) in ["hey","hi","hello","please","can","could","would","will"]: inc i
  if i<words.len:
    let word=addressWord(words[i])
    let next=if i+1<words.len:addressWord(words[i+1]) else:""
    let third=if i+2<words.len:addressWord(words[i+2]) else:""
    let collective=word in ["everyone","everybody","bots"] or
      (word in ["all","both"] and (next in ["bots","you"] or (next=="of" and third=="you"))) or
      (word=="you" and next in ["two","all","both"])
    if collective:
      for name in folkByName.keys: result.add name
    else:
      while i<words.len:
        let matches=namedBots(words[i])
        if matches.len>1:
          addressNotice(actor,"Several bots use that name. Please use /tell with a unique bot name: " & matches.join(", ") & ".",matches)
          return @[]
        if matches.len==0:
          if words[i].startsWith("@"):
            addressNotice(actor,"I couldn't find that bot. Try its Minecraft name or @nickname.",@[])
            return @[]
          break
        if matches[0] notin result: result.add matches[0]
        inc i
        if i<words.len and addressWord(words[i])=="and": inc i
  if result.len==0 and ownership.validUuid(actor):
    for name in publicRecipients.getOrDefault(actor):
      if name in folkByName: result.add name
    if result.len==0:
      let own=ownership.ownedBot(actor)
      if own in folkByName: result.add own
  if result.len>0 and ownership.validUuid(actor): publicRecipients[actor]=result
  # Standalone/unowned worlds and legacy callers keep public interaction.
  # Per-bot owner/delegate checks remain authoritative after routing.
  if result.len==0:
    for name in folkByName.keys: result.add name

proc heard*(senderId: int32, sender, text: string, actor="") =
  ## Route public chat without sending one player's task to unrelated bots.
  ownership.notePlayer(actor, sender)
  withLock eventLock:
    playerNames[senderId] = sender
    let messageKey = "chat:" & $getMonoTime().ticks & ":" & $nextQueryId
    inc nextQueryId
    for name in publicAudience(actor,text):
      let folk=folkByName[name]
      if folk.memory{"__remote"}.getBool(): continue
      folk.events.add Event(kind: ekChat, senderId: senderId,
        sender: sender, text: text, key: messageKey,actor:actor)

proc heardPrivate*(folkName: string, senderId: int32, sender, text, recipient: string) =
  ## Enqueue a private message only for the named bot, retaining its reply route.
  if recipient.len!=36: raise newException(ValueError,"private chat needs a player UUID")
  if folkName notin folkByName: raise newException(ValueError,"private message target is not a live bot")
  if folkByName[folkName].memory{"__remote"}.getBool(): return
  ownership.notePlayer(recipient, sender)
  withLock eventLock:
    playerNames[senderId]=sender
    let key="whisper:" & $getMonoTime().ticks & ":" & $nextQueryId
    inc nextQueryId
    folkByName[folkName].events.add Event(kind:ekChat,senderId:senderId,sender:sender,text:text,key:key,recipient:recipient,actor:recipient)
