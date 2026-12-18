import
  std/[options, os, strutils],
  jsony,
  genny,
  bridge, policy_state

# Genny resolves unqualified JNI names such as devInspect. Keep the internal
# implementations qualified so they cannot compete with the matching JNI names.
from brain import nil
from folks import nil
from minecraftfacts import nil
from observations/host_version import nil
from ownership import nil
from policy import nil
from remote_mcp import nil
from visual_audit import nil

type
  Reply* = ref object
    speaker*: string
    text*: string
    trace*: string
    isError*: bool
    recipient*: string
    alreadySpoken*: bool

  SpeechChunkWire = object
    speaker, recipient, text: string

  Query* = ref object
    id*: int
    folk*, kind*, name*: string
    radius*: int

  WayfolkError = object of ValueError

  RuntimeSnapshot = object
    schema, layout: int
    policy: PolicySnapshot
    chat: Option[folks.ChatState]

type
  OwnershipChange = object
    ok, pending: bool
    ticket: int
    message: string

  OwnershipCommandReply = object
    ticket: int
    ok: bool
    message: string

  VoiceTargetReply = object
    ok: bool
    bot, message: string

  OwnerProvisionReply = object
    bot: string
    saved, taken: bool
    ticket: int
    message: string

const SnapshotSchema = 2

var lastError: ref WayfolkError

template guard(body: untyped) =
  try:
    body
  except Exception as e:
    raise newException(WayfolkError, e.msg)

proc checkError(): bool =
  ## Report whether the previous JNI call left an error for Java to read.
  lastError != nil

proc takeError(): string =
  ## Read and clear the pending JNI error after Java detects it.
  result = lastError.msg
  lastError = nil

proc layoutHash(): int =
  ## Advertise the direct-buffer ABI fingerprint to the Java loader.
  LayoutHash

proc helloWorld(): string =
  ## Return the fixed JNI smoke-test response without starting a runtime.
  "Hello world from Nim!"

proc setMinecraftVersion(version: string) {.raises: [WayfolkError].} =
  ## Record the host Minecraft version for live world observation metadata.
  guard: host_version.setMinecraftVersion(version)

proc devInspect(folk, name, arguments: string): int {.raises: [WayfolkError].} =
  ## Queue the developer observation and return the ID used to poll it.
  guard: result = policy.devInspect(folk, name, arguments)

proc devInspectResult(id: int): string {.raises: [WayfolkError].} =
  ## Read the result of a developer observation by its request ID.
  guard: result = policy.devInspectResult(id)

proc devInspectCancel(id: int) {.raises: [WayfolkError].} =
  ## Release a cancelled developer observation so its reply cannot be reused.
  guard: policy.devInspectCancel(id)

proc devSignals(): string {.raises: [WayfolkError].} =
  ## Return the runtime's current diagnostic signals to the host.
  guard: result = policy.devSignals()

proc devFact(query: string): string {.raises: [WayfolkError].} =
  ## Look up a bundled game reference without reading or changing the world.
  guard: result = toJson(minecraftfacts.lookupMinecraftFact(query))

proc start(luaDir: string) {.raises: [WayfolkError].} =
  ## Start the policy runtime and model workers using directories beside the active Lua bundle.
  guard:
    folks.start(luaDir.parentDir / "chat-dumps",luaDir.parentDir / "facts")
    visual_audit.startVisualAudit(luaDir.parentDir)
    policy.start(luaDir)

proc shutdown() {.raises: [WayfolkError].} =
  ## Dispose the quiesced runtime and release Java's shared buffer references.
  guard:
    if not folks.stopped():
      raise newException(ValueError, "native disposal is still pending")
    visual_audit.shutdownVisualAudit()
    folks.shutdown()
    policy.shutdown()
    brain.reset()

proc requestQuiescence() {.raises: [WayfolkError].} =
  ## Pause new model work while pending operations settle before reload.
  guard: folks.requestQuiescence()

proc quiescent(): bool =
  ## Check both the model workers and ownership writes before an engine swap.
  folks.quiescent() and ownership.quiescent() and visual_audit.visualAuditQuiescent()

proc workersReady(): bool {.raises: [WayfolkError].} =
  ## Expose model worker startup failures before Java adopts the runtime.
  guard:
    let fault = folks.workerFault()
    if fault != "": raise newException(ValueError, fault)
    result = folks.workerReady()

proc requestDispose() {.raises: [WayfolkError].} =
  ## Request model worker disposal only after pending native work is quiet.
  guard:
    if not quiescent():
      raise newException(ValueError, "native workers are busy")
    folks.requestStop()

proc disposed(): bool =
  ## Report when worker disposal has finished so Java can release the library.
  folks.stopped()

proc resumeReload() {.raises: [WayfolkError].} =
  ## Resume the prepared runtime and allow its workers to accept new work.
  guard:
    policy.resumeReload()
    folks.resume()

proc requestCheckpoint() {.raises: [WayfolkError].} =
  ## Capture the actors' current durable policy checkpoints before reload.
  guard: policy.requestCheckpoint()

proc checkpointsReady(): bool {.raises: [WayfolkError].} =
  ## Check whether the actor checkpoints are ready for export.
  guard: result = policy.checkpointsReady()

proc exportState(): string {.raises: [WayfolkError].} =
  ## Serialize the committed engine and conversation checkpoint.
  guard:
    result = toJson(RuntimeSnapshot(schema: SnapshotSchema, layout: LayoutHash,
      policy: policy.checkpoint(), chat: some(folks.checkpoint())))

proc restoreState(snapshot: string, generation: int) {.raises: [WayfolkError].} =
  ## Start workers for compatible prior state, preserving queued work.
  guard:
    let state = fromJson(snapshot, RuntimeSnapshot)
    if state.schema != SnapshotSchema or state.layout != LayoutHash or state.chat.isNone:
      raise newException(ValueError, "incompatible runtime snapshot")
    if state.policy.bundle.isSome:
      let activePolicy = state.policy.bundle.get()[lfPolicy]
      if "function on_decision(" in activePolicy and "function on_agent_reply(" notin activePolicy:
        raise newException(ValueError, "active Lua still uses the retired reply callback; update the full Wayfolk package")
    policy.generation = generation
    folks.setGeneration(generation)
    let stateDir = state.policy.directory.parentDir
    folks.start(stateDir / "chat-dumps",stateDir / "facts")
    visual_audit.startVisualAudit(stateDir)
    requestQuiescence()
    policy.restore(state.policy)
    folks.restore(state.chat.get())

proc restoreStep(): bool {.raises: [WayfolkError].} =
  ## Advance checkpoint restoration without blocking the Java tick on all actors.
  guard: result = policy.restoreStep()

proc prepareLua(bundle: string) {.raises: [WayfolkError].} =
  ## Load and validate the candidate Lua bundle before touching running policies.
  guard: policy.prepareLua(bundle)
proc stageLua(): bool {.raises: [WayfolkError].} =
  ## Stage restored policies while keeping the previous bundle available.
  guard: result = policy.stageLua()
proc commitLua() {.raises: [WayfolkError].} =
  ## Swap in the staged policies after the host confirms the reload.
  guard: policy.commitLua()
proc cancelLua() =
  ## Discard the staged Lua candidate when preparation or adoption fails.
  policy.cancelLua()
proc pendingWrites(): int =
  ## Count policy and ownership writes still waiting for the host I/O queue.
  policy.pendingWrites() + ownership.pendingWrites()
proc takeWrite(): string =
  ## Next durable write for the host IO thread. Ownership writes carry an
  ## `ack` that must be reported through `writeCompleted`.
  if ownership.pendingWrites() > 0: ownership.takeWrite() else: policy.takeWrite()

proc addFolk(name: string, entityId: int32) {.raises: [WayfolkError].} =
  ## Attach an actor to a live entity ID and start its conversation state.
  guard:
    folks.addFolk(name)
    policy.addFolk(name, entityId)

proc addFolkNamed(name: string, entityId: int32, displayName: string) {.raises: [WayfolkError].} =
  ## Restore the presented name while retaining the original native state key.
  guard:
    folks.addFolk(name)
    policy.addFolk(name,entityId,displayName)

proc removeFolk(name: string) {.raises: [WayfolkError].} =
  ## Detach the named actor from both the conversation and policy runtimes.
  guard:
    folks.removeFolk(name)
    policy.removeFolk(name)

proc playerJoined(entityId: int32, name: string) {.raises: [WayfolkError].} =
  ## Update the policy's player entity mapping from the authenticated server event.
  guard policy.playerJoined(entityId, name)

proc playerIdentity(entityId: int32, name, uuid: string) {.raises: [WayfolkError].} =
  ## Record a joined player's server-authenticated UUID for delegation lookups.
  guard:
    policy.playerJoined(entityId, name)
    policy.playerIdentity(uuid, name)

var ownershipResults: seq[OwnershipCommandReply]

proc changeJson(change: ownership.ChangeResult): string =
  ## Describe an ownership command result; pending results finish later.
  toJson(OwnershipChange(ok: change.ok, pending: change.pending, ticket: change.ticket, message: change.message))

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
      ownershipResults.add OwnershipCommandReply(ticket: completion.ticket, ok: completion.ok, message: completion.message)

proc takeOwnershipResult(): string =
  ## Next finished ownership command as `{"ticket","ok","message"}`, or empty.
  if ownershipResults.len > 0:
    result = toJson(ownershipResults[0])
    ownershipResults.delete(0)

proc authority(bot, player: string): string {.raises: [WayfolkError].} =
  ## "owner", "delegate", "unowned" or "none" for an authenticated player UUID.
  guard: result = $ownership.authority(bot, player)

proc voiceTarget(player, bot: string): string {.raises: [WayfolkError].} =
  ## Choose the bot a player may pair voice with; returns `{"ok","bot","message"}`.
  guard:
    let target = ownership.voiceTarget(player, bot)
    result = toJson(VoiceTargetReply(ok: target.bot != "", bot: target.bot, message: target.message))

proc ownedBot(owner: string): string {.raises: [WayfolkError].} =
  ## The stable identity of the bot owned by a player UUID, or empty.
  guard: result = ownership.ownedBot(owner)

proc onboardOwner(owner, ownerName, bot, botUuid: string): string {.raises: [WayfolkError].} =
  ## Give an authenticated player their own bot once; returns
  ## `{"bot","saved","taken","ticket","message"}`. An empty `bot` only
  ## reports the player's existing or still-saving bot.
  guard:
    let given = ownership.provision(owner, ownerName, bot, botUuid)
    result = toJson(OwnerProvisionReply(bot: given.bot, saved: given.saved, taken: given.taken,
      ticket: given.ticket, message: given.message))

proc botNameCandidates(player: string): string {.raises: [WayfolkError].} =
  ## Newline-separated default bot names for a player, most preferred first.
  guard: result = ownership.botNameCandidates(player).join("\n")

proc ownedBots(): string {.raises: [WayfolkError].} =
  ## Newline-separated stable identities of every owned bot.
  guard: result = ownership.ownedBots().join("\n")

proc onChat(senderId: int32, sender, text: string) {.raises: [WayfolkError].} =
  ## Deliver a public chat line to the policy and its conversation history.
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

proc bindBuffers(world: pointer, worldLen: int, actions: pointer, actionsLen: int) {.raises: [WayfolkError].} =
  ## Bind Java's direct world and action buffers after validating the shared ABI sizes.
  guard brain.bindBuffers(world, worldLen, actions, actionsLen)

proc tick() {.raises: [WayfolkError].} =
  ## Step policies once over the latest host snapshot and fill the action buffer.
  guard brain.tick()

proc evalLua(folk, code: string): string {.raises: [WayfolkError].} =
  ## Run an existing developer Lua request for the named runtime and return its result.
  guard:
    result = policy.evalLua(folk, code)

proc remoteControl(folk, lease, operation, id, code: string): string {.raises: [WayfolkError].} =
  ## Apply one authenticated remote lifecycle command and release local conversation on enable.
  guard:
    result = policy.remoteControl(folk, lease, operation, id, code)
    if operation == "enable": folks.removeFolk(folk)

proc remoteMcp(folk, lease, body, hostData: string): string {.raises: [WayfolkError].} =
  ## Process one authenticated RemoteBots MCP JSON-RPC 2.0 request through mcport/mcp_core.
  guard:
    result = remote_mcp.handleRemoteMcp(folk, lease, body, hostData)

proc remoteLlmsTxt(): string =
  ## Return the bundled llms.txt documentation for connecting to the Remote Bot MCP server.
  remote_mcp.RemoteLlmsTxt

proc reloadLua(): string {.raises: [WayfolkError].} =
  ## Reload the policy bundle through the native runtime and return its diagnostic result.
  guard:
    result = policy.reloadLua()

proc setNames(kind: int, names: string) {.raises: [WayfolkError].} =
  ## Install one host registry's ordered ID-to-name table for snapshot decoding.
  guard policy.setNames(kind, names)

proc setPolicy(folk, code: string): string {.raises: [WayfolkError].} =
  ## Set one actor's policy for the existing developer interface.
  guard:
    result = policy.setPolicy(folk, code)

proc pendingQueries(): int {.raises: [WayfolkError].} =
  ## Count world requests waiting to be executed on the Java game thread.
  guard:
    result = policy.pendingQueries()

proc takeQuery(): Query {.raises: [WayfolkError].} =
  ## Give the game thread the next world request and its reply correlation ID.
  guard:
    let q = policy.takeQuery()
    result = Query(id: q.id, folk: q.folk, kind: q.kind, name: policy.name(q), radius: q.radius)

proc queryResult(id: int, folk, results: string) {.raises: [WayfolkError].} =
  ## Return the host result to the exact actor and query that issued it.
  guard policy.queryResult(id, folk, results)

proc pendingLogs(): int {.raises: [WayfolkError].} =
  ## Count policy log messages waiting for consumption by Java.
  guard:
    result = policy.pendingLogs()

proc takeLog(): string {.raises: [WayfolkError].} =
  ## Take the next policy log line for the host, or empty if the queue is drained.
  guard:
    result = policy.takeLog()

proc pendingSpeechChunks(): int =
  ## Count streamed spoken clauses waiting for the voice service.
  folks.pendingSpeechChunks()

proc takeSpeechChunk(): string {.raises: [WayfolkError].} =
  ## Take the next streamed spoken clause as JSON, or empty if retired.
  guard:
    let c = folks.takeSpeechChunk()
    if c.folk.len > 0 and c.recipient.len > 0 and c.text.len > 0:
      result = toJson(SpeechChunkWire(speaker: c.folk, recipient: c.recipient, text: c.text))

proc pendingReplies(): int =
  ## Count completed conversation replies available to the host.
  folks.pendingReplies()

proc takeReply(): Reply {.raises: [WayfolkError].} =
  ## Return the next model reply with its private recipient and diagnostic metadata.
  guard:
    let r = folks.takeReply()
    result = Reply(speaker: r.folk, text: r.text, trace: r.trace, isError: r.isError,
      recipient: r.recipient, alreadySpoken: r.alreadySpoken)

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
  FolkThreatDist
  FolkThreatDx
  FolkThreatDz
  FolkHostileId
  FolkThreatFlags
  FolkThreatCount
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
    alreadySpoken

exportProcs:
  checkError
  takeError
  layoutHash
  helloWorld
  setMinecraftVersion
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
  remoteMcp
  remoteLlmsTxt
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
  pendingSpeechChunks
  takeSpeechChunk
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

when defined(wayfolkAutopilot):
  import std/[math, options, tables], navigation, policy/pilot_monitor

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
    ## Return the client monitor's known display fields.
    guard: result = toJson(pilotMonitor(policy.memorySnapshot(folk)))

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
