import
  std/[json, options, os, strutils],
  jsony,
  genny,
  bridge, policy_state

# Genny resolves unqualified JNI names such as devInspect. Keep the internal
# implementations qualified so they cannot compete with the matching JNI names.
from brain import nil
from decide import nil
from folks import nil
from minecraftfacts import nil
from ownership import nil
from policy import nil

type
  Reply* = ref object
    speaker*: string
    text*: string
    trace*: string
    isError*: bool
    recipient*: string

  Query* = ref object
    id*: int
    folk*, kind*, name*: string
    radius*: int

  WayfolkError = object of ValueError

  RuntimeSnapshot = object
    schema, layout: int
    policy: PolicySnapshot
    chat: Option[folks.ChatState]
    decide: Option[decide.DecisionState]

const SnapshotSchema = 2

var lastError: ref WayfolkError

template guard(body: untyped) =
  try:
    body
  except Exception as e:
    raise newException(WayfolkError, e.msg)

proc checkError(): bool =
  lastError != nil

proc takeError(): string =
  result = lastError.msg
  lastError = nil

proc layoutHash(): int =
  LayoutHash

proc helloWorld(): string =
  "Hello world from Nim!"

proc devInspect(folk, name, arguments: string): int {.raises: [WayfolkError].} =
  guard: result = policy.devInspect(folk, name, arguments)

proc devInspectResult(id: int): string {.raises: [WayfolkError].} =
  guard: result = policy.devInspectResult(id)

proc devInspectCancel(id: int) {.raises: [WayfolkError].} =
  guard: policy.devInspectCancel(id)

proc devSignals(): string {.raises: [WayfolkError].} =
  guard: result = policy.devSignals()

proc devFact(query: string): string {.raises: [WayfolkError].} =
  guard: result = $minecraftfacts.lookupMinecraftFact(query)

proc start(luaDir: string) {.raises: [WayfolkError].} =
  guard:
    folks.start(luaDir.parentDir / "chat-dumps",luaDir.parentDir / "facts")
    decide.start()
    policy.start(luaDir)

proc shutdown() {.raises: [WayfolkError].} =
  guard:
    if not folks.stopped() or not decide.stopped():
      raise newException(ValueError, "native disposal is still pending")
    decide.shutdown()
    folks.shutdown()
    policy.shutdown()
    brain.reset()

proc requestQuiescence() {.raises: [WayfolkError].} =
  guard:
    folks.requestQuiescence()
    decide.requestQuiescence()

proc quiescent(): bool = folks.quiescent() and decide.quiescent() and ownership.quiescent()

proc workersReady(): bool {.raises: [WayfolkError].} =
  guard:
    let fault = folks.workerFault() & decide.workerFault()
    if fault != "": raise newException(ValueError, fault)
    result = folks.workerReady() and decide.workerReady()

proc requestDispose() {.raises: [WayfolkError].} =
  guard:
    if not quiescent():
      raise newException(ValueError, "native workers are busy")
    folks.requestStop()
    decide.requestStop()

proc disposed(): bool = folks.stopped() and decide.stopped()

proc resumeReload() {.raises: [WayfolkError].} =
  guard:
    policy.resumeReload()
    folks.resume()
    decide.resume()

proc requestCheckpoint() {.raises: [WayfolkError].} =
  guard: policy.requestCheckpoint()

proc checkpointsReady(): bool {.raises: [WayfolkError].} =
  guard: result = policy.checkpointsReady()

proc exportState(): string {.raises: [WayfolkError].} =
  ## Serialize the committed engine and both model worker checkpoints.
  guard:
    result = toJson(RuntimeSnapshot(schema: SnapshotSchema, layout: LayoutHash,
      policy: policy.checkpoint(), chat: some(folks.checkpoint()), decide: some(decide.checkpoint())))

proc restoreState(snapshot: string, generation: int) {.raises: [WayfolkError].} =
  ## Start workers for compatible prior state, preserving queued work.
  guard:
    let state = fromJson(snapshot, RuntimeSnapshot)
    if state.schema != SnapshotSchema or state.layout != LayoutHash or state.chat.isNone or state.decide.isNone:
      raise newException(ValueError, "incompatible runtime snapshot")
    policy.generation = generation
    folks.setGeneration(generation)
    decide.setGeneration(generation)
    let stateDir = state.policy.directory.parentDir
    folks.start(stateDir / "chat-dumps",stateDir / "facts")
    decide.start()
    requestQuiescence()
    policy.restore(state.policy)
    folks.restore(state.chat.get())
    decide.restore(state.decide.get())

proc restoreStep(): bool {.raises: [WayfolkError].} =
  guard: result = policy.restoreStep()

proc prepareLua(bundle: string) {.raises: [WayfolkError].} =
  guard: policy.prepareLua(bundle)
proc stageLua(): bool {.raises: [WayfolkError].} =
  guard: result = policy.stageLua()
proc commitLua() {.raises: [WayfolkError].} =
  guard: policy.commitLua()
proc cancelLua() = policy.cancelLua()
proc pendingWrites(): int = policy.pendingWrites() + ownership.pendingWrites()
proc takeWrite(): string =
  ## Next durable write for the host IO thread. Ownership writes carry an
  ## `ack` that must be reported through `writeCompleted`.
  if ownership.pendingWrites() > 0: ownership.takeWrite() else: policy.takeWrite()

proc addFolk(name: string, entityId: int32) {.raises: [WayfolkError].} =
  guard:
    folks.addFolk(name)
    policy.addFolk(name, entityId)

proc addFolkNamed(name: string, entityId: int32, displayName: string) {.raises: [WayfolkError].} =
  ## Restore the presented name while retaining the original native state key.
  guard:
    folks.addFolk(name)
    policy.addFolk(name,entityId,displayName)

proc removeFolk(name: string) {.raises: [WayfolkError].} =
  guard:
    folks.removeFolk(name)
    policy.removeFolk(name)

proc playerJoined(entityId: int32, name: string) {.raises: [WayfolkError].} =
  guard policy.playerJoined(entityId, name)

proc playerIdentity(entityId: int32, name, uuid: string) {.raises: [WayfolkError].} =
  ## Record a joined player's server-authenticated UUID for delegation lookups.
  guard:
    policy.playerJoined(entityId, name)
    policy.playerIdentity(uuid, name)

var ownershipResults: seq[string]

proc changeJson(change: ownership.ChangeResult): string =
  ## Describe an ownership command result; pending results finish later.
  $(%*{"ok": change.ok, "pending": change.pending, "ticket": change.ticket, "message": change.message})

proc assignOwner(bot, botUuid, owner, ownerName: string): string {.raises: [WayfolkError].} =
  ## Administratively assign an unowned bot to a player; returns a JSON result.
  ## A pending result is confirmed later by `takeOwnershipResult`.
  guard:
    result = changeJson(ownership.assign(bot, botUuid, owner, ownerName,
      ownership.ReplyRoute(origin: ownership.coCommand)))

proc clearOwner(bot: string): string {.raises: [WayfolkError].} =
  ## Administratively remove a bot's owner and delegates; returns a JSON result.
  guard: result = changeJson(ownership.clear(bot, ownership.ReplyRoute(origin: ownership.coCommand)))

proc writeCompleted(ack: string, ok: bool, error: string) {.raises: [WayfolkError].} =
  ## Report the outcome of a durable write taken from `takeWrite` with an ack.
  guard:
    for completion in policy.ownershipWritten(ack, ok, error):
      ownershipResults.add $(%*{"ticket": completion.ticket, "ok": completion.ok, "message": completion.message})

proc takeOwnershipResult(): string =
  ## Next finished ownership command as `{"ticket","ok","message"}`, or empty.
  if ownershipResults.len > 0:
    result = ownershipResults[0]
    ownershipResults.delete(0)

proc authority(bot, player: string): string {.raises: [WayfolkError].} =
  ## "owner", "delegate", "unowned" or "none" for an authenticated player UUID.
  guard: result = $ownership.authority(bot, player)

proc voiceTarget(player, bot: string): string {.raises: [WayfolkError].} =
  ## Choose the bot a player may pair voice with; returns `{"ok","bot","message"}`.
  guard:
    let target = ownership.voiceTarget(player, bot)
    result = $(%*{"ok": target.bot != "", "bot": target.bot, "message": target.message})

proc ownedBot(owner: string): string {.raises: [WayfolkError].} =
  ## The stable identity of the bot owned by a player UUID, or empty.
  guard: result = ownership.ownedBot(owner)

proc onboardOwner(owner, ownerName, bot, botUuid: string): string {.raises: [WayfolkError].} =
  ## Give an authenticated player their own bot once; returns
  ## `{"bot","saved","taken","ticket","message"}`. An empty `bot` only
  ## reports the player's existing or still-saving bot.
  guard:
    let given = ownership.provision(owner, ownerName, bot, botUuid)
    result = $(%*{"bot": given.bot, "saved": given.saved, "taken": given.taken,
      "ticket": given.ticket, "message": given.message})

proc botNameCandidates(player: string): string {.raises: [WayfolkError].} =
  ## Newline-separated default bot names for a player, most preferred first.
  guard: result = ownership.botNameCandidates(player).join("\n")

proc ownedBots(): string {.raises: [WayfolkError].} =
  ## Newline-separated stable identities of every owned bot.
  guard: result = ownership.ownedBots().join("\n")

proc onChat(senderId: int32, sender, text: string) {.raises: [WayfolkError].} =
  guard:
    policy.heard(senderId, sender, text)
    folks.onChat(sender, text)

proc onPrivateChat(folk: string, senderId: int32, sender, text, recipient: string) {.raises: [WayfolkError].} =
  ## Forward a vanilla whisper without adding it to public conversation history.
  guard:
    policy.heardPrivate(folk,senderId,sender,text,recipient)
    folks.onPrivateChat(folk,recipient,sender,text)

proc onPublicChat(senderId: int32, sender, text, actor: string) {.raises: [WayfolkError].} =
  ## Preserve the authoritative player UUID for explicitly taught public facts.
  guard:
    policy.heard(senderId,sender,text,actor)
    folks.onChat(sender,text)

proc onBuildingEdit(folk, actor: string, x, y, z: int32, action: string) {.raises: [WayfolkError].} =
  ## Forward one human block break or place (or "overflow" after lost events)
  ## for a live bot whose level contains the edited cell.
  guard policy.recordBuildingEdit(folk, actor, x, y, z, action)

proc bindBuffers(world: pointer, worldLen: int, actions: pointer, actionsLen: int) {.raises: [WayfolkError].} =
  guard brain.bindBuffers(world, worldLen, actions, actionsLen)

proc tick() {.raises: [WayfolkError].} =
  guard brain.tick()

proc evalLua(folk, code: string): string {.raises: [WayfolkError].} =
  guard:
    result = policy.evalLua(folk, code)

proc remoteControl(folk, lease, operation, id, code: string): string {.raises: [WayfolkError].} =
  guard:
    result = policy.remoteControl(folk, lease, operation, id, code)
    if operation == "enable": folks.removeFolk(folk)

proc reloadLua(): string {.raises: [WayfolkError].} =
  guard:
    result = policy.reloadLua()

proc setNames(kind: int, names: string) {.raises: [WayfolkError].} =
  guard policy.setNames(kind, names)

proc setPolicy(folk, code: string): string {.raises: [WayfolkError].} =
  guard:
    result = policy.setPolicy(folk, code)

proc pendingQueries(): int {.raises: [WayfolkError].} =
  guard:
    result = policy.pendingQueries()

proc takeQuery(): Query {.raises: [WayfolkError].} =
  guard:
    let q = policy.takeQuery()
    result = Query(id: q.id, folk: q.folk, kind: q.kind, name: q.name, radius: q.radius)

proc queryResult(id: int, folk, results: string) {.raises: [WayfolkError].} =
  guard policy.queryResult(id, folk, results)

proc pendingLogs(): int {.raises: [WayfolkError].} =
  guard:
    result = policy.pendingLogs()

proc takeLog(): string {.raises: [WayfolkError].} =
  guard:
    result = policy.takeLog()

proc pendingReplies(): int =
  folks.pendingReplies()

proc takeReply(): Reply {.raises: [WayfolkError].} =
  guard:
    let r = folks.takeReply()
    result = Reply(speaker: r.folk, text: r.text, trace: r.trace, isError: r.isError,recipient:r.recipient)

exportConsts:
  SnapshotSchema
  LayoutHash
  MaxFolks
  MaxPlayers
  InventorySize
  MaxDrops
  MaxContainerSlots
  DropPosX
  DropPosY
  DropPosZ
  DropItem
  DropCount
  DropSize
  GridWidth
  GridHeight
  GridDepth
  HeaderTick
  HeaderFolkCount
  HeaderPlayerCount
  FolkEntityId
  FolkPosX
  FolkPosY
  FolkPosZ
  FolkVelX
  FolkVelY
  FolkVelZ
  FolkYaw
  FolkPitch
  FolkOnGround
  FolkHorizontalCollision
  FolkHealth
  FolkLookHit
  FolkLookFace
  FolkLookX
  FolkLookY
  FolkLookZ
  FolkLookBlock
  FolkSelectedSlot
  FolkMining
  FolkDropCount
  FolkInventory
  FolkDrops
  FolkContainerCount
  FolkContainer
  FolkGrid
  FolkSlotSize
  PlayerEntityId
  PlayerLookHit
  PlayerPosX
  PlayerPosY
  PlayerPosZ
  PlayerLookX
  PlayerLookY
  PlayerLookZ
  PlayerLookBlock
  PlayerLookStorageHi
  PlayerLookStorageLo
  PlayerSlotSize
  FolksOffset
  PlayersOffset
  WorldBufferSize
  ActionForward
  ActionStrafe
  ActionYaw
  ActionPitch
  ActionJump
  ActionSprint
  ActionSneak
  ActionMine
  ActionUse
  ActionDeposit
  ActionSelectSlot
  ActionDepositItem
  ActionWithdraw
  ActionWithdrawItem
  ActionCraft
  ActionCraftItem
  ActionSwapFrom
  ActionSwapTo
  ActionSlotSize
  ActionBufferSize

exportRefObject Query:
  fields:
    id
    folk
    kind
    name
    radius

exportRefObject Reply:
  fields:
    speaker
    text
    trace
    isError
    recipient

exportProcs:
  checkError
  takeError
  layoutHash
  helloWorld
  devInspect
  devInspectResult
  devInspectCancel
  devSignals
  devFact
  start
  shutdown
  addFolk
  addFolkNamed
  remoteControl
  removeFolk
  playerJoined
  playerIdentity
  assignOwner
  clearOwner
  writeCompleted
  takeOwnershipResult
  authority
  voiceTarget
  ownedBot
  ownedBots
  onboardOwner
  botNameCandidates
  onChat
  onPublicChat
  onPrivateChat
  bindBuffers
  tick
  pendingLogs
  takeLog
  evalLua
  reloadLua
  setNames
  setPolicy
  pendingQueries
  takeQuery
  queryResult
  pendingReplies
  takeReply
  requestCheckpoint
  checkpointsReady
  requestQuiescence
  quiescent
  workersReady
  requestDispose
  disposed
  resumeReload
  exportState
  restoreState
  restoreStep
  prepareLua
  stageLua
  commitLua
  cancelLua
  pendingWrites
  takeWrite
  onBuildingEdit

when defined(wayfolkAutopilot):
  import std/[math, options, tables], navigation

  type
    PilotCell = object
      x, y, z: int

    PilotSurvey = object
      low, high, start: Option[array[3, int]]
      cells: seq[string]
      x, z, radius: Option[float]
      avoidSupport: Option[PilotCell]
      targetY: Option[float]

    PilotRouteNode = object
      x, z: float
      y: int

    PilotRoute = object
      ok, reached: bool
      nodes: seq[PilotRouteNode]
      error: string

  proc pilotPath(observation: string): string {.raises: [WayfolkError].} =
    ## Reuse supported-walking navigation over a bounded client-observed volume.
    guard:
      let data = fromJson(observation, PilotSurvey)
      if data.low.isNone or data.high.isNone or data.start.isNone or data.x.isNone or data.z.isNone or data.radius.isNone:
        raise newException(ValueError, "client walking survey omits its bounds or destination")
      let
        low = data.low.get
        high = data.high.get
        origin = data.start.get
      var terrain = Terrain(low:(low[0],low[1],low[2]),high:(high[0],high[1],high[2]))
      if data.avoidSupport.isSome:
        let support = data.avoidSupport.get
        let cell: RouteCell = (support.x, support.y, support.z)
        terrain.avoidSupport = some(cell)
      if high[0]-low[0] notin 0..24 or high[1]-low[1] notin 0..8 or high[2]-low[2] notin 0..24:
        raise newException(ValueError,"client walking survey exceeds bounds")
      let cells = data.cells
      if cells.len != (high[0]-low[0]+1)*(high[1]-low[1]+1)*(high[2]-low[2]+1):
        raise newException(ValueError,"incomplete client walking survey")
      var index=0
      for y in low[1]..high[1]:
        for z in low[2]..high[2]:
          for x in low[0]..high[0]:
            terrain.blocks[(x,y,z)] = cells[index]
            inc index
      let x = data.x.get
      let z = data.z.get
      let radius = clamp(data.radius.get, 0.2, 3.0)
      # Match Queries.walkingPath's cell-centre tolerance. The shared goTo
      # still checks the original fractional destination on its final leg.
      let cellRadius=max(radius,sqrt(0.5))
      let targetY = data.targetY.get(NaN)
      let route=planRoute(terrain,(origin[0],origin[1],origin[2]),x,z,cellRadius,0,targetY)
      var nodes: seq[PilotRouteNode]
      for step in route.steps:
        nodes.add PilotRouteNode(x: step.cell.x.float + 0.5, y: step.cell.y, z: step.cell.z.float + 0.5)
      let close=hypot(origin[0].float+0.5-x,origin[2].float+0.5-z)<=cellRadius and
        (targetY.isNaN or abs(origin[1].float-targetY)<=0.2)
      let originSupport: RouteCell = (origin[0], origin[1]-1, origin[2])
      var reached=nodes.len>0 or (close and terrain.avoidSupport != some(originSupport))
      if data.targetY.isSome:
        let y = if nodes.len > 0: nodes[^1].y.float else: origin[1].float
        reached=reached and abs(y-targetY)<=0.2
      result = toJson(PilotRoute(ok: true, reached: reached, nodes: nodes,
        error: if reached: "" else: "no supported walking route in the loaded nearby terrain"))

  proc pilotControl(folk, command, payload: string): string {.raises: [WayfolkError].} =
    ## Send a bounded local control event without interpreting text as Lua code.
    guard:
      if command notin ["goal", "pause", "resume", "cancel", "remember", "edit", "forget"] or payload.len>4096:
        raise newException(ValueError,"invalid autopilot control event")
      result=policy.evalLua(folk,"autopilotControl(" & command.escape() & "," & payload.escape() & ")")
      policy.flushMemory(folk)

  proc pilotCheckpoint(folk: string) {.raises: [WayfolkError].} =
    ## Queue changed task state; Java writes it off the client tick.
    guard:policy.flushMemory(folk)

  proc pilotView(folk: string): string {.raises: [WayfolkError].} =
    ## Describe this isolated client's goal, observed progress and notes.
    guard:
      let state=policy.memorySnapshot(folk)
      var view=newJObject()
      for (field,key) in [("task","autopilot"),("memories","autopilot_notes"),
          ("checkpoint","__job"),("workstation","crafting_table")]:
        view[field]=if state.hasKey(key):state[key] else:newJNull()
      result= $view

  exportProcs:
    pilotControl
    pilotView
    pilotPath
    pilotCheckpoint
  writeFiles("build/genny-autopilot", "Wayfolk")
  include "../build/genny-autopilot/internal"
else:
  writeFiles("build/genny", "Wayfolk")
  include ../build/genny/internal
