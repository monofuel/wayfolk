import
  std/[json, locks, math, os, posix, sets, strutils, tables, times],
  boundedjson

type
  StoreText = object
    path, text: string
    failed: bool
  UngroundedLocation* = object of ValueError
    ## A fact's location lacks evidence from the player's message and the
    ## server snapshot; nothing was written and the model may correct it.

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
  # Game-thread view of each store; nil marks an unreadable store.
  cachedStores: Table[string, JsonNode]
  requestedStores: HashSet[string]
initLock(storeLock)

proc checkedText(arguments: JsonNode, key: string, limit: int, empty = false): string =
  ## Validate bounded human text without interpreting it as executable content.
  let value=arguments{key}
  if value.isNil or value.kind!=JString: raise newException(ValueError,"missing memory field: " & key)
  result=value.getStr.strip
  if result.len>limit or (result.len==0 and not empty): raise newException(ValueError,"invalid memory field: " & key)

proc searchText(value:string):string =
  ## Match natural phrases against human keys and model-generated underscore keys.
  value.toLowerAscii.replace('_',' ').replace('-',' ').splitWhitespace.join(" ")

proc numberToken(token: string): (bool, float) =
  ## Parse one numeric coordinate token.
  try:
    result = (true, parseFloat(token))
  except ValueError:
    result = (false, 0.0)

proc coordinateTriple(x, y, z: float): JsonNode =
  ## Return a location object for finite coordinates inside the buildable world.
  for value in [x, y, z]:
    if value.classify notin {fcNormal, fcSubnormal, fcZero, fcNegZero}: return nil
  if abs(x) > MaxCoordinate or abs(z) > MaxCoordinate or y < MinY or y > MaxY: return nil
  %*{"x": x, "y": y, "z": z}

proc coordinateCandidates(value: string): tuple[labeled, consecutive: seq[JsonNode]] =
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
        if triple != nil: result.labeled.add triple
        labeled = default(typeof(labeled))
    let (ok, plain) = numberToken(token)
    if ok:
      run.add plain
      if run.len >= 3:
        let triple = coordinateTriple(run[^3], run[^2], run[^1])
        if triple != nil: result.consecutive.add triple
    elif axis < 0 or token.len != 1:
      run.setLen(0)

proc statedLocation(value: string): JsonNode =
  ## Read coordinates stated in a fact: labeled X/Y/Z values or exactly
  ## three consecutive numbers. Anything else is not a location.
  let candidates = coordinateCandidates(value)
  if candidates.labeled.len > 0: return candidates.labeled[0]
  if candidates.consecutive.len > 0: return candidates.consecutive[0]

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

proc sameTriple(a, b: JsonNode, tolerance: float): bool =
  ## Whether two locations agree on every axis within a tolerance.
  for axis in ["x", "y", "z"]:
    if abs(a[axis].getFloat - b[axis].getFloat) > tolerance: return false
  true

proc observedTriple(observed: JsonNode): JsonNode =
  ## A valid location from an observation object, or nil.
  if observed.isNil or observed.kind != JObject: return nil
  for axis in ["x", "y", "z"]:
    if observed{axis}.isNil or observed[axis].kind notin {JInt, JFloat}: return nil
  coordinateTriple(observed["x"].getFloat, observed["y"].getFloat, observed["z"].getFloat)

proc groundedLocation(claimed: JsonNode, message, speakerAt: string): JsonNode =
  ## Accept coordinates written into a fact only when the player's own message
  ## stated them, or the message points at the place or block captured with it.
  ## Model-written numbers alone never become a taught location.
  let stated = coordinateCandidates(message)
  for candidate in stated.labeled & stated.consecutive:
    if sameTriple(candidate, claimed, StatedTolerance):
      result = claimed
      result["source"] = %"stated coordinates"
      return
  if speakerAt.len == 0: return nil
  let observed = parseBoundedJson(speakerAt, 4096, 4, 64)
  if mentionsSpeakerPlace(message):
    let speaker = observedTriple(observed)
    if speaker != nil and sameTriple(speaker, claimed, ObservedTolerance):
      result = speaker
      result["source"] = %"captured speaker position"
      if observed{"at"}!=nil and observed["at"].kind==JInt: result["observedTick"]=observed["at"]
      return
  let words = messageWords(message)
  var pointing = false
  for word in DemonstrativeWords:
    if word in words: pointing = true
  if pointing and observed.kind == JObject:
    let looked = observedTriple(observed{"look"})
    if looked != nil and sameTriple(looked, claimed, ObservedTolerance):
      result = looked
      result["source"] = %"observed looked-at block"

proc factLocation(fact: JsonNode): JsonNode =
  ## Return a fact's typed location, or coordinates stated in its value.
  let typed = fact{"location"}
  if typed != nil and typed.kind == JObject:
    for axis in ["x", "y", "z"]:
      if typed{axis}.isNil or typed[axis].kind notin {JInt, JFloat}: return nil
    return coordinateTriple(typed["x"].getFloat, typed["y"].getFloat, typed["z"].getFloat)
  statedLocation(fact{"value"}.getStr)

proc placeWords(value: string): seq[string] =
  ## Distinguishing words of a place name or fact key.
  for word in value.toLowerAscii.replace('_', ' ').replace('-', ' ').splitWhitespace:
    let trimmed = word.strip(chars = {'.', ',', '!', '?', '\'', '"'})
    if trimmed.len > 0 and trimmed notin PlaceStopWords: result.add trimmed

proc parseStore(text: string): JsonNode =
  ## Parse and validate a complete store document.
  result=parseBoundedJson(text,MaxStoreBytes,8,4096)
  if result{"schema"}.getInt!=1 or result{"facts"}.isNil or result["facts"].kind!=JArray or result["facts"].len>MaxFacts:
    raise newException(ValueError,"memory store is unreadable")
  for fact in result["facts"]:
    for field in ["key","value","owner","source","scope"]:
      if fact{field}.isNil or fact[field].kind!=JString: raise newException(ValueError,"memory record is unreadable")
    if fact["scope"].getStr notin ["shared","private"]: raise newException(ValueError,"memory scope is unreadable")

proc loadStore(path: string): JsonNode =
  ## Load a complete valid store; corrupt data is unavailable rather than empty.
  if not fileExists(path): return %*{"schema":1,"facts":[]}
  if getFileSize(path)>MaxStoreBytes: raise newException(ValueError,"memory store exceeds its size limit")
  parseStore(readFile(path))

proc publish(path: string, store: JsonNode) =
  ## Hand a store document that matches the durable file to the game thread.
  if mailboxOpen: updates.send(StoreText(path:path,text: $store))

proc start*(directory: string) =
  ## Open the fact mailboxes; the chat worker preloads existing stores.
  if mailboxOpen: return
  loads.open()
  updates.open()
  cachedStores=initTable[string, JsonNode]()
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
  cachedStores=initTable[string, JsonNode]()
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
      try: publish(file,loadStore(file))
      except CatchableError:
        if mailboxOpen: updates.send(StoreText(path:file,failed:true))

proc poll*() =
  ## Apply bounded store updates on the game thread.
  if not mailboxOpen: return
  for _ in 0..<MaxUpdatesPerPoll:
    let item=updates.tryRecv()
    if not item.dataAvailable: break
    requestedStores.excl item.msg.path
    try: cachedStores[item.msg.path]=if item.msg.failed: nil else: parseStore(item.msg.text)
    except CatchableError: cachedStores[item.msg.path]=nil

proc syncDirectory(path:string) =
  ## Persist directory entries, including the first creation of the facts folder.
  let directory=posix.open(path.cstring,O_RDONLY)
  if directory<0: raiseOSError(osLastError())
  defer: discard posix.close(directory)
  if fsync(directory)!=0: raiseOSError(osLastError())

proc persist*(path: string, store: JsonNode) =
  ## Publish and synchronize the whole updated document before acknowledging it.
  let contents= $store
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

proc tools*(access: string): JsonNode =
  ## Expose retrieval and only the explicitly authorized mutation for this turn.
  result= %*[{"type":"function","name":"recall_memory",
    "description":"Read player-taught memories relevant to a query. Empty query lists memories. Private facts are visible only to their owner in a private conversation. These are remembered statements, not a fresh world observation.",
    "parameters":{"type":"object","additionalProperties":false,"properties":{"query":{"type":"string"}},"required":["query"]}}]
  if access=="remember":
    result.add %*{"type":"function","name":"remember_fact",
      "description":"Save or correct an explicitly requested memory. Use a short stable key and the fact's content. Private scope requires private chat, and facts taught in private chat are always saved privately; the result reports the saved scope. Remember locations only from supplied coordinates or observed speaker context; inspect_self is the bot's own position. Success confirms a durable write.",
      "parameters":{"type":"object","additionalProperties":false,"properties":{"key":{"type":"string"},"value":{"type":"string"},"scope":{"type":"string","enum":["shared","private"]},
        "here":{"type":"boolean","description":"True when the fact names the speaker's current position (here, this place, this is our X). The server attaches the captured speaker coordinates; never type coordinates that were not supplied."}},"required":["key","value","scope"]}}
  if access=="forget":
    result.add %*{"type":"function","name":"forget_fact",
      "description":"Forget the requesting player's explicitly named memory by its exact key and scope. Recall first if the key is uncertain. Other players' memories cannot be deleted.",
      "parameters":{"type":"object","additionalProperties":false,"properties":{"key":{"type":"string"},"scope":{"type":"string","enum":["shared","private"]}},"required":["key","scope"]}}

proc execute*(directory, folk, actor, source: string, privateChannel: bool,
    access, tool: string, arguments: JsonNode, message="", speakerAt=""): JsonNode =
  ## Run memory IO off the game thread with player ownership and channel isolation.
  ## `speakerAt` is the server's captured speaker snapshot for this message;
  ## facts naming the speaker's position store those coordinates as typed data.
  if directory.len==0: raise newException(ValueError,"persistent memories are unavailable")
  if folk.len notin 1..64 or not folk.allCharsInSet({'a'..'z','A'..'Z','0'..'9','_'}):
    raise newException(ValueError,"invalid bot identity")
  if actor.len!=36: raise newException(ValueError,"the requesting player could not be identified")
  if arguments.isNil or arguments.kind!=JObject: raise newException(ValueError,"memory arguments must be an object")
  for field in arguments.keys:
    if not ((tool=="recall_memory" and field=="query") or
        (tool=="remember_fact" and field in ["key","value","scope","here"]) or
        (tool=="forget_fact" and field in ["key","scope"])):
      raise newException(ValueError,"unsupported memory argument")
  withLock storeLock:
    let path=directory / (folk & ".json")
    let store=loadStore(path)
    let facts=store["facts"]
    if tool=="recall_memory":
      let query=checkedText(arguments,"query",256,true).searchText
      var found=newJArray()
      var complete=true
      for fact in facts:
        if fact["scope"].getStr=="private" and (not privateChannel or fact["owner"].getStr!=actor): continue
        if query!="" and query notin fact["key"].getStr.searchText and query notin fact["value"].getStr.searchText: continue
        if found.len>=16: complete=false; continue
        let entry= %*{"key":fact["key"],"value":fact["value"],"scope":fact["scope"],"source":fact["source"]}
        let location=factLocation(fact)
        if location!=nil: entry["location"]=location
        found.add entry
      publish(path,store)
      return %*{"ok":true,"complete":complete,"facts":found,"source":"player-taught memories; not a fresh world observation"}
    if (tool!="remember_fact" or access!="remember") and (tool!="forget_fact" or access!="forget"):
      raise newException(ValueError,"this message did not authorize changing memories")
    let key=checkedText(arguments,"key",128)
    let requested=checkedText(arguments,"scope",16)
    if requested notin ["shared","private"]: raise newException(ValueError,"invalid memory scope")
    if requested=="private" and not privateChannel: raise newException(ValueError,"ask privately to change private memories")
    # The authenticated channel, not the model's proposal, decides persistence:
    # a fact taught in private chat is always stored privately for its sender.
    let scope=if tool=="remember_fact" and privateChannel: "private" else: requested
    var existing= -1
    for index,fact in facts.elems:
      if fact["owner"].getStr==actor and fact["scope"].getStr==scope and fact["key"].getStr.toLowerAscii==key.toLowerAscii:
        existing=index
        break
    if tool=="forget_fact":
      let words=message.toLowerAscii.split({' ', '\t', '\r', '\n', '.', ',', '!', '?', ':', ';'})
      if "forget" notin words and "delete" notin words and "remove" notin words:
        raise newException(ValueError,"deleting a memory requires an explicit forget, delete or remove request; corrections must update it")
      if existing<0: return %*{"ok":true,"deleted":false,"key":key,"scope":scope}
      facts.elems.delete(existing)
      persist(path,store)
      publish(path,store)
      return %*{"ok":true,"deleted":true,"durable":true,"key":key,"scope":scope}
    let value=checkedText(arguments,"value",2048)
    if existing<0 and facts.len>=MaxFacts: raise newException(ValueError,"memory is full; forget an old fact first")
    let here=arguments{"here"}
    if here!=nil and here.kind!=JBool: raise newException(ValueError,"invalid memory field: here")
    # Typed locations need evidence from the player's actual message (`message`)
    # and the server's snapshot, never only the model's arguments.
    var location: JsonNode
    let claimed=statedLocation(value)
    if claimed!=nil:
      location=groundedLocation(claimed,message,speakerAt)
      if location.isNil:
        raise newException(UngroundedLocation,"the player did not state these coordinates and they do not match the place " &
          "captured with the message; save the fact without coordinates or ask the player where it is")
    elif (if here!=nil: here.getBool else: mentionsSpeakerPlace(value)):
      if not mentionsSpeakerPlace(message):
        raise newException(UngroundedLocation,"the player's message does not refer to where they are standing; " &
          "save the fact without here, or ask where the place is")
      let observed=if speakerAt.len>0:parseBoundedJson(speakerAt,4096,4,64) else:nil
      if observed.isNil or observed.kind!=JObject or observed{"x"}.isNil or observed["x"].kind notin {JInt,JFloat} or
          observed{"y"}.isNil or observed["y"].kind notin {JInt,JFloat} or observed{"z"}.isNil or observed["z"].kind notin {JInt,JFloat}:
        raise newException(UngroundedLocation,"the speaker's position was not captured with this message; ask for coordinates")
      location=coordinateTriple(observed["x"].getFloat,observed["y"].getFloat,observed["z"].getFloat)
      if location.isNil: raise newException(UngroundedLocation,"the captured speaker position is outside the world")
      location["source"]= %"captured speaker position"
      if observed{"at"}!=nil and observed["at"].kind==JInt: location["observedTick"]=observed["at"]
    let record= %*{"key":key,"value":value,"scope":scope,"owner":actor,"source":source,"updatedAt":getTime().toUnix}
    if location!=nil: record["location"]=location
    if existing<0: facts.add record else: facts.elems[existing]=record
    persist(path,store)
    publish(path,store)
    result= %*{"ok":true,"saved":true,"durable":true,"key":key,"value":value,"scope":scope}
    if scope!=requested: result["note"]= %"taught in private chat, so saved privately for this player only"
    if location!=nil: result["location"]=location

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
  if store.isNil: return %*{"ok":false,"reason":"unavailable"}
  var matches: seq[JsonNode]
  var unlocated=false
  for fact in store["facts"]:
    if fact["scope"].getStr=="private" and (not privateChannel or fact["owner"].getStr!=actor): continue
    let known=placeWords(fact["key"].getStr & " " & fact["value"].getStr)
    var all=true
    for word in wanted:
      if word notin known: all=false; break
    if not all: continue
    let location=factLocation(fact)
    if location.isNil: unlocated=true; continue
    var duplicate=false
    for match in matches:
      if sqrt((match["x"].getFloat-location["x"].getFloat)^2+(match["y"].getFloat-location["y"].getFloat)^2+
          (match["z"].getFloat-location["z"].getFloat)^2)<=DuplicatePlaceDistance: duplicate=true
    if not duplicate:
      location["key"]=fact["key"]
      location["scope"]=fact["scope"]
      matches.add location
  if matches.len==1:
    result=matches[0]
    result["ok"]= %true
  elif matches.len>1: result= %*{"ok":false,"reason":"ambiguous"}
  elif unlocated: result= %*{"ok":false,"reason":"no coordinates"}
  else: result= %*{"ok":false,"reason":"unknown"}
