import
  std/[json, locks, math, options, os, posix, sets, strutils, tables, times],
  jsony,
  modelwire

type
  StoreText = object
    path, text: string
    failed: bool
  UngroundedLocation* = object of ValueError
    ## A fact's location lacks evidence from the player's message and the
    ## server snapshot; nothing was written and the model may correct it.
  Position = object
    x, y, z: float
  Location = object
    x, y, z: float
    source: string
    observedTick: Option[int64]
  PositionInput = object
    x, y, z: Option[float]
  SpeakerObservation = object
    x, y, z: Option[float]
    at: RawJson
    look: RawJson
  MemoryInput = object
    key, value, scope, query: Option[string]
    here: Option[bool]
  StoredFact = object
    key, value, owner, source, scope: Option[string]
    location: RawJson
  MemoryFact = object
    key, value, owner, source, scope: string
    updatedAt: int64
    location: Option[Location]
  Fact = object
    key, value, owner, source, scope: string
    location: RawJson
    # Keep other producers' fields on existing facts when another fact changes.
    encoded: RawJson
  FactStore = object
    document: OrderedTable[string, RawJson]
    facts: seq[Fact]

const
  MaxFacts = 128
  MaxStoreBytes = 262_144
  MaxCoordinate = 30_000_000.0
  MinY = -64.0
  MaxY = 320.0
  # Speaker-relative words whose meaning is the captured speaker position.
  DeicticWords = ["here"]
  # Phrases are matched after apostrophes split words ("where i'm" is "where i m").
  DeicticPhrases = ["this location", "this spot", "this place", "this position", "current location", "my location",
    "this is our", "this is my", "this is the", "this is a", "this is an", "this is where",
    "where i am", "where i m", "where we are", "i am standing", "i m standing"]
  # Words that point at something the speaker can see, such as the looked-at block.
  DemonstrativeWords = ["this", "that", "here"]
  # Stated coordinates must match the player's own numbers; a model may round
  # an observed position to whole blocks.
  StatedTolerance = 1e-6
  ObservedTolerance = 1.0
  # Determiners, spatial prepositions and generic place words that do not
  # distinguish named places ("by the tower" names the tower).
  PlaceStopWords = ["the", "our", "my", "a", "an", "at", "to", "location", "place", "spot", "position", "coordinates",
    "by", "near", "nearby", "next", "beside", "inside", "in", "into", "outside", "around", "behind", "on", "of"]
  DuplicatePlaceDistance = 2.0
  MaxPreloadStores = 64
  MaxUpdatesPerPoll = 4

var
  storeLock: Lock
  factsDirectory*: string
  # Worker-to-game mailbox for validated store documents and game-to-worker
  # load requests, so the game thread never reads fact files.
  loads: Channel[string]
  updates: Channel[StoreText]
  mailboxOpen: bool
  preloadPending: bool
  # Game-thread view of each store; none marks an unreadable store.
  cachedStores: Table[string, Option[FactStore]]
  requestedStores: HashSet[string]
initLock(storeLock)

proc checkedText(value: Option[string], key: string, limit: int, empty = false): string =
  ## Validate bounded human text without interpreting it as executable content.
  if value.isNone: raise newException(ValueError,"missing memory field: " & key)
  result=value.get().strip
  if result.len>limit or (result.len==0 and not empty): raise newException(ValueError,"invalid memory field: " & key)

proc searchText(value:string):string =
  ## Match natural phrases against human keys and model-generated underscore keys.
  value.toLowerAscii.replace('_',' ').replace('-',' ').splitWhitespace.join(" ")

proc memoryKey(value: string): string =
  ## Treat model-produced underscore keys as the same fact name as their spaced spelling.
  result = value.toLowerAscii.replace('_', ' ').splitWhitespace.join(" ")
  if result == "": result = value.toLowerAscii

proc matchesQuery(fact: Fact, query: string, terms: openArray[string]): bool =
  ## A fact remains searchable when the query names parts of both its key and value.
  let key = fact.key.searchText
  let value = fact.value.searchText
  if query in key or query in value: return true
  let words = (" " & key & " " & value & " ")
  for term in terms:
    if " " & term & " " notin words: return false
  true

proc numberToken(token: string): (bool, float) =
  ## Parse one numeric coordinate token.
  try:
    result = (true, parseFloat(token))
  except ValueError:
    result = (false, 0.0)

proc coordinateTriple(x, y, z: float): Option[Position] =
  ## Return a location object for finite coordinates inside the buildable world.
  for value in [x, y, z]:
    if value.classify notin {fcNormal, fcSubnormal, fcZero, fcNegZero}: return none(Position)
  if abs(x) > MaxCoordinate or abs(z) > MaxCoordinate or y < MinY or y > MaxY: return none(Position)
  some(Position(x:x, y:y, z:z))

proc coordinateCandidates(value: string): tuple[labeled, consecutive: seq[Position]] =
  ## Every valid triple stated in text: each complete labeled X/Y/Z set, in
  ## order, and every three consecutive numbers.
  var text = value.toLowerAscii
  for c in [',', '=', ':', '(', ')', ';', '[', ']', '!', '?']: text = text.replace(c, ' ')
  var tokens: seq[string]
  for token in text.splitWhitespace:
    let trimmed = token.strip(leading = false, chars = {'.'})
    if trimmed.len > 0: tokens.add trimmed
  var labeled: array[3, tuple[seen: bool, value: float]]
  var run: seq[float]
  for i, token in tokens:
    let axis = "xyz".find(token[0])
    var number = (false, 0.0)
    if axis >= 0 and token.len > 1: number = numberToken(token[1..^1])
    elif axis >= 0 and token.len == 1 and i < tokens.high: number = numberToken(tokens[i + 1])
    if number[0]:
      if labeled[axis].seen: labeled = default(typeof(labeled))
      labeled[axis] = (true, number[1])
      if labeled[0].seen and labeled[1].seen and labeled[2].seen:
        let triple = coordinateTriple(labeled[0].value, labeled[1].value, labeled[2].value)
        if triple.isSome: result.labeled.add triple.get()
        labeled = default(typeof(labeled))
    let (ok, plain) = numberToken(token)
    if ok:
      run.add plain
      if run.len >= 3:
        let triple = coordinateTriple(run[^3], run[^2], run[^1])
        if triple.isSome: result.consecutive.add triple.get()
    elif axis < 0 or token.len != 1:
      run.setLen(0)

proc statedLocation(value: string): Option[Position] =
  ## Read coordinates stated in a fact: labeled X/Y/Z values or exactly
  ## three consecutive numbers. Anything else is not a location.
  let candidates = coordinateCandidates(value)
  if candidates.labeled.len > 0: return some(candidates.labeled[0])
  if candidates.consecutive.len > 0: return some(candidates.consecutive[0])

proc messageWords(value: string): seq[string] =
  ## Lowercase words with punctuation and apostrophes as separators.
  value.toLowerAscii.split({' ', '\t', '\r', '\n', '.', ',', '!', '?', ':', ';', '"', '\''})

proc mentionsSpeakerPlace(value: string): bool =
  ## Whether text refers to the speaker's own location rather than stating one.
  let words = messageWords(value)
  for word in DeicticWords:
    if word in words: return true
  let text = words.join(" ")
  for phrase in DeicticPhrases:
    if phrase in text: return true

proc sameTriple(a, b: Position, tolerance: float): bool =
  ## Compare stated and observed coordinates within their allowed rounding error.
  abs(a.x-b.x)<=tolerance and abs(a.y-b.y)<=tolerance and abs(a.z-b.z)<=tolerance

proc observedTriple(x, y, z: Option[float]): Option[Position] =
  ## Use a complete observed position with valid Minecraft coordinates.
  if x.isSome and y.isSome and z.isSome:
    coordinateTriple(x.get(),y.get(),z.get())
  else:
    none(Position)

proc observedTriple(value: RawJson): Option[Position] =
  ## Read an optional location from the saved or captured wire record.
  if not string(value).startsWith("{"): return none(Position)
  try:
    let point = fromJson(string(value), PositionInput)
    observedTriple(point.x,point.y,point.z)
  except CatchableError:
    none(Position)

proc capturedLocation(point: Position, source: string, tick = none(int64)): Location =
  ## Store a location with the observation that grounds it.
  Location(x:point.x,y:point.y,z:point.z,source:source,observedTick:tick)

proc capturedTick(observed: SpeakerObservation): Option[int64] =
  ## Retain the capture tick when the delivered speaker snapshot includes one.
  try: some(fromJson(string(observed.at),int64))
  except CatchableError: none(int64)

proc groundedLocation(claimed: Position, message, speakerAt: string): Option[Location] =
  ## Accept coordinates supplied by the player or supported by the position
  ## captured with the message.
  let stated = coordinateCandidates(message)
  for candidate in stated.labeled & stated.consecutive:
    if sameTriple(candidate, claimed, StatedTolerance):
      return some(capturedLocation(claimed,"stated coordinates"))
  if speakerAt.len == 0: return none(Location)
  let observed = fromJson(speakerAt, SpeakerObservation)
  if mentionsSpeakerPlace(message):
    let speaker = observedTriple(observed.x,observed.y,observed.z)
    if speaker.isSome and sameTriple(speaker.get(), claimed, ObservedTolerance):
      return some(capturedLocation(speaker.get(),"captured speaker position",capturedTick(observed)))
  let words = messageWords(message)
  for word in DemonstrativeWords:
    if word in words:
      let looked = observedTriple(observed.look)
      if looked.isSome and sameTriple(looked.get(), claimed, ObservedTolerance):
        return some(capturedLocation(looked.get(),"observed looked-at block"))
      break

proc factLocation(fact: Fact): Option[Position] =
  ## Preserve legacy fact values containing explicit coordinates.
  if string(fact.location).startsWith("{"): observedTriple(fact.location)
  else: statedLocation(fact.value)

proc placeWords(value: string): seq[string] =
  ## Distinguishing words of a place name or fact key.
  for word in value.toLowerAscii.replace('_', ' ').replace('-', ' ').splitWhitespace:
    let trimmed = word.strip(chars = {'.', ',', '!', '?', '\'', '"'})
    if trimmed.len > 0 and trimmed notin PlaceStopWords: result.add trimmed

proc parseFact(encoded: RawJson): Fact =
  ## Validate one recorded fact while keeping its original extension fields.
  let fields = fromJson(string(encoded), StoredFact)
  if fields.key.isNone or fields.value.isNone or fields.owner.isNone or fields.source.isNone or fields.scope.isNone:
    raise newException(ValueError,"memory record is unreadable")
  let scope = fields.scope.get()
  if scope notin ["shared","private"]: raise newException(ValueError,"memory scope is unreadable")
  Fact(key:fields.key.get(), value:fields.value.get(), owner:fields.owner.get(), source:fields.source.get(),
    scope:scope, location:fields.location, encoded:encoded)

proc parseStore(text: string): FactStore =
  ## Parse and validate a complete store document without changing its schema.
  result.document = fromJson(text, OrderedTable[string,RawJson])
  let records = string(result.document.getOrDefault("facts"))
  if string(result.document.getOrDefault("schema"))!="1" or not records.startsWith("["):
    raise newException(ValueError,"memory store is unreadable")
  let encoded = fromJson(records,seq[RawJson])
  if encoded.len>MaxFacts: raise newException(ValueError,"memory store exceeds its fact limit")
  for record in encoded: result.facts.add parseFact(record)

proc loadStore(path: string): FactStore =
  ## Read a bounded fact store, using an empty document when none exists.
  if not fileExists(path): return parseStore("""{"schema":1,"facts":[]}""")
  if getFileSize(path)>MaxStoreBytes: raise newException(ValueError,"memory store exceeds its size limit")
  parseStore(readFile(path))

proc encodeStore(store: FactStore): string =
  ## Preserve the store's existing metadata while replacing its facts.
  var document = store.document
  var encoded: seq[RawJson]
  for fact in store.facts: encoded.add fact.encoded
  document["facts"] = RawJson(toJson(encoded))
  toJson(document)

proc publish(path, contents: string) =
  ## Hand the durable store document to the game thread.
  if mailboxOpen: updates.send(StoreText(path:path,text:contents))

proc start*(directory: string) =
  ## Open the fact mailboxes; the chat worker preloads existing stores.
  if mailboxOpen: return
  loads.open()
  updates.open()
  cachedStores=initTable[string, Option[FactStore]]()
  requestedStores=initHashSet[string]()
  factsDirectory=directory
  withLock storeLock: preloadPending=directory.len>0
  mailboxOpen=true

proc shutdown*() =
  ## Dispose the mailboxes and cache only after the chat worker has stopped.
  if not mailboxOpen: return
  while loads.tryRecv().dataAvailable: discard
  while updates.tryRecv().dataAvailable: discard
  loads.close()
  updates.close()
  loads=default(Channel[string])
  updates=default(Channel[StoreText])
  cachedStores=initTable[string, Option[FactStore]]()
  requestedStores=initHashSet[string]()
  preloadPending=false
  mailboxOpen=false

proc nextLoad*(): (bool, string) =
  ## Claim the next store the chat worker should read; "" preloads the directory.
  if not mailboxOpen: return (false, "")
  withLock storeLock:
    if preloadPending:
      preloadPending=false
      return (true, "")
  let item=loads.tryRecv()
  if item.dataAvailable: return (true, item.msg)

proc service*(directory, path: string) =
  ## Read stores on the chat worker and publish them. An empty path loads
  ## every store in the facts directory; unreadable stores are published as
  ## failed so lookups report them unavailable instead of empty.
  var paths: seq[string]
  if path.len>0: paths.add path
  elif directory.len>0 and dirExists(directory):
    for kind, file in walkDir(directory):
      if kind==pcFile and file.endsWith(".json") and paths.len<MaxPreloadStores: paths.add file
  for file in paths:
    withLock storeLock:
      try: publish(file,encodeStore(loadStore(file)))
      except CatchableError:
        if mailboxOpen: updates.send(StoreText(path:file,failed:true))

proc poll*() =
  ## Apply bounded store updates on the game thread.
  if not mailboxOpen: return
  for _ in 0..<MaxUpdatesPerPoll:
    let item=updates.tryRecv()
    if not item.dataAvailable: break
    requestedStores.excl item.msg.path
    try: cachedStores[item.msg.path]=if item.msg.failed: none(FactStore) else: some(parseStore(item.msg.text))
    except CatchableError: cachedStores[item.msg.path]=none(FactStore)

proc syncDirectory(path:string) =
  ## Persist directory entries, including the first creation of the facts folder.
  let directory=posix.open(path.cstring,O_RDONLY)
  if directory<0: raiseOSError(osLastError())
  defer: discard posix.close(directory)
  if fsync(directory)!=0: raiseOSError(osLastError())

proc persist(path, contents: string) =
  ## Publish and synchronize the whole updated document before acknowledging it.
  if contents.len>MaxStoreBytes: raise newException(ValueError,"memory is full; forget an old fact first")
  if not dirExists(path.parentDir):
    createDir(path.parentDir)
    syncDirectory(path.parentDir.parentDir)
  let temporary=path & ".tmp"
  var file=open(temporary,fmWrite)
  try:
    file.write(contents)
    file.flushFile()
    if fsync(file.getFileHandle())!=0: raiseOSError(osLastError())
  finally: file.close()
  moveFile(temporary,path)
  syncDirectory(path.parentDir)

proc persist*(path: string, store: JsonNode) =
  ## Compatibility entrypoint for callers holding a dynamic document.
  persist(path, $store)

proc tools*(canRemember, canForget: bool): seq[FunctionTool] =
  ## Expose retrieval and the memory changes supported by the caller.
  let
    key = RawJson("""{"type":"string","description":"Short, stable name for the fact."}""")
    scope = RawJson("""{"type":"string","enum":["shared","private"],"description":"Private facts stay in private chat. Facts taught in private chat are saved privately."}""")
  result.add functionTool("recall_memory",
    "Read player-taught facts and named places, including meeting points. Use for questions about where a named place is or what a player told you, even when they do not say remember. This reads remembered facts; it does not observe the current world. Private facts are visible only in their owner's private conversation.",
    [("query", RawJson("""{"type":"string","description":"A short search for the named fact or place. Empty lists visible memories."}"""))],
    ["query"])
  if canRemember:
    result.add functionTool("remember_fact",
      "Save or correct a fact when the player asks you to remember it, including requests phrased as questions. Confirm the change only after this tool reports a durable write. When the player teaches a location at their current position, use the server's captured speaker position.",
      [("key", key), ("value", RawJson("""{"type":"string","description":"The fact supplied by the player."}""")),
       ("scope", scope), ("here", RawJson("""{"type":"boolean","description":"True when the player identifies their current location as the named place. The server supplies the actual speaker coordinates."}"""))],
      ["key", "value", "scope"])
  if canForget:
    result.add functionTool("forget_fact",
      "Delete the requesting player's explicitly named memory. Look up the exact key if uncertain. Report the actual deletion result.",
      [("key", key), ("scope", scope)], ["key", "scope"])

proc visible(fact: Fact, actor: string, privateChannel: bool): bool =
  ## Show a private fact only in its owner's private conversation.
  fact.scope!="private" or (privateChannel and fact.owner==actor)

proc execute*(directory, folk, actor, source: string, privateChannel: bool,
    tool, encoded: string, message="", speakerAt=""): JsonNode =
  ## Run memory IO off the game thread with player ownership and channel isolation.
  if directory.len==0: raise newException(ValueError,"persistent memories are unavailable")
  if folk.len notin 1..64 or not folk.allCharsInSet({'a'..'z','A'..'Z','0'..'9','_'}):
    raise newException(ValueError,"invalid bot identity")
  if actor.len!=36: raise newException(ValueError,"the requesting player could not be identified")
  if tool notin ["recall_memory", "remember_fact", "forget_fact"]:
    raise newException(ValueError,"unknown memory tool")
  if not encoded.strip().startsWith("{"): raise newException(ValueError,"memory arguments must be an object")
  let arguments = fromJson(encoded, Table[string,RawJson])
  for field in arguments.keys:
    if not ((tool=="recall_memory" and field=="query") or
        (tool=="remember_fact" and field in ["key","value","scope","here"]) or
        (tool=="forget_fact" and field in ["key","scope"])):
      raise newException(ValueError,"unsupported memory argument")
  let input = fromJson(encoded,MemoryInput)
  withLock storeLock:
    let path=directory / (folk & ".json")
    var store=loadStore(path)
    if tool=="recall_memory":
      let query=checkedText(input.query,"query",256,true).searchText
      let terms = query.splitWhitespace()
      var found=newJArray()
      var complete=true
      for fact in store.facts:
        if not fact.visible(actor,privateChannel): continue
        if query != "" and not fact.matchesQuery(query, terms): continue
        if found.len>=16: complete=false; continue
        let entry= %*{"key":fact.key,"value":fact.value,"scope":fact.scope,"source":fact.source}
        let location=factLocation(fact)
        if location.isSome: entry["location"] = %location.get()
        found.add entry
      publish(path,encodeStore(store))
      return %*{"ok":true,"complete":complete,"facts":found,"source":"player-taught memories; not a fresh world observation"}
    let key=checkedText(input.key,"key",128)
    let requested=checkedText(input.scope,"scope",16)
    if requested notin ["shared","private"]: raise newException(ValueError,"invalid memory scope")
    if requested=="private" and not privateChannel: raise newException(ValueError,"ask privately to change private memories")
    let scope=if tool=="remember_fact" and privateChannel: "private" else: requested
    let normalizedKey = memoryKey(key)
    var matches: seq[int]
    for index,fact in store.facts:
      if fact.owner==actor and fact.scope==scope and memoryKey(fact.key)==normalizedKey:
        matches.add index
    if tool=="forget_fact":
      if matches.len == 0: return %*{"ok":true,"deleted":false,"key":key,"scope":scope}
      for i in countdown(matches.high, 0): store.facts.delete(matches[i])
      let contents=encodeStore(store)
      persist(path,contents)
      publish(path,contents)
      return %*{"ok":true,"deleted":true,"durable":true,"key":key,"scope":scope}
    let value=checkedText(input.value,"value",2048)
    if matches.len == 0 and store.facts.len>=MaxFacts: raise newException(ValueError,"memory is full; forget an old fact first")
    if arguments.hasKey("here") and input.here.isNone: raise newException(ValueError,"invalid memory field: here")
    var location: Option[Location]
    let claimed=statedLocation(value)
    if claimed.isSome:
      location=groundedLocation(claimed.get(),message,speakerAt)
      if location.isNone:
        raise newException(UngroundedLocation,"the player did not state these coordinates and they do not match the place " &
          "captured with the message; save the fact without coordinates or ask the player where it is")
    elif input.here.get(mentionsSpeakerPlace(value)):
      if not mentionsSpeakerPlace(message):
        raise newException(UngroundedLocation,"the player's message does not refer to where they are standing; " &
          "save the fact without here, or ask where the place is")
      if speakerAt=="":
        raise newException(UngroundedLocation,"the speaker's position was not captured with this message; ask for coordinates")
      let observed = fromJson(speakerAt, SpeakerObservation)
      if observed.x.isNone or observed.y.isNone or observed.z.isNone:
        raise newException(UngroundedLocation,"the speaker's position was not captured with this message; ask for coordinates")
      let point=observedTriple(observed.x,observed.y,observed.z)
      if point.isNone: raise newException(UngroundedLocation,"the captured speaker position is outside the world")
      location=some(capturedLocation(point.get(),"captured speaker position",capturedTick(observed)))
    let storedKey = if matches.len == 0: key else: store.facts[matches[0]].key
    let record = MemoryFact(key:storedKey,value:value,scope:scope,owner:actor,source:source,
      updatedAt:getTime().toUnix,location:location)
    let fact=parseFact(RawJson(toJson(record)))
    if matches.len == 0:
      store.facts.add fact
    else:
      store.facts[matches[0]] = fact
      for i in countdown(matches.high, 1): store.facts.delete(matches[i])
    let contents=encodeStore(store)
    persist(path,contents)
    publish(path,contents)
    result= %*{"ok":true,"saved":true,"durable":true,"key":storedKey,"value":value,"scope":scope}
    if scope!=requested: result["note"]= %"taught in private chat, so saved privately for this player only"
    if location.isSome: result["location"] = %location.get()

proc execute*(directory, folk, actor, source: string, privateChannel: bool,
    tool: string, arguments: JsonNode, message="", speakerAt=""): JsonNode =
  ## The developer and fixture entrypoints already carry dynamic JSON.
  if arguments.isNil: raise newException(ValueError,"memory arguments must be an object")
  execute(directory,folk,actor,source,privateChannel,tool,$arguments,message,speakerAt)

proc locate*(directory, folk, actor: string, privateChannel: bool, name: string): JsonNode =
  ## Resolve a named place from taught facts visible in this channel, using
  ## only the game thread's cached store; it never reads files. Returns the
  ## location, or an object with `reason` "unknown", "no coordinates",
  ## "ambiguous", "pending" (store still loading) or "unavailable"; it never
  ## guesses a nearby or similar place.
  if directory.len==0 or not mailboxOpen: return %*{"ok":false,"reason":"unavailable"}
  if folk.len notin 1..64 or not folk.allCharsInSet({'a'..'z','A'..'Z','0'..'9','_'}):
    raise newException(ValueError,"invalid bot identity")
  let wanted=placeWords(name)
  if wanted.len==0 or name.len>128: return %*{"ok":false,"reason":"unknown"}
  poll()
  let path=directory / (folk & ".json")
  if path notin cachedStores:
    if path notin requestedStores:
      requestedStores.incl path
      loads.send(path)
    return %*{"ok":false,"reason":"pending"}
  let store=cachedStores[path]
  if store.isNone: return %*{"ok":false,"reason":"unavailable"}
  var matches: seq[tuple[position:Position,key,scope:string]]
  var unlocated=false
  for fact in store.get().facts:
    if not fact.visible(actor,privateChannel): continue
    let known=placeWords(fact.key & " " & fact.value)
    var all=true
    for word in wanted:
      if word notin known: all=false; break
    if not all: continue
    let location=factLocation(fact)
    if location.isNone: unlocated=true; continue
    let point = location.get()
    var duplicate=false
    for match in matches:
      if sqrt((match.position.x-point.x)^2+(match.position.y-point.y)^2+
          (match.position.z-point.z)^2)<=DuplicatePlaceDistance: duplicate=true
    if not duplicate: matches.add (point,fact.key,fact.scope)
  if matches.len==1:
    let match=matches[0]
    result= %*{"ok":true,"x":match.position.x,"y":match.position.y,"z":match.position.z,"key":match.key,"scope":match.scope}
  elif matches.len>1: result= %*{"ok":false,"reason":"ambiguous"}
  elif unlocated: result= %*{"ok":false,"reason":"no coordinates"}
  else: result= %*{"ok":false,"reason":"unknown"}
