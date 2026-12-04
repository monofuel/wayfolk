## Taught-place provenance: typed locations come from the player's actual
## message or the server's snapshot, never from model-written arguments.
import
  std/[json, monotimes, net, os, strutils, times],
  jsony,
  folks, memories, memory_tool_wire

const
  Alice = "00000000-0000-0000-0000-00000000000a"
  Bob = "00000000-0000-0000-0000-00000000000b"
  ModelRequests = 5

var
  ports: Channel[int]
  rejections: Channel[string]

let
  root = getTempDir() / ("wayfolk-continuity-r3-" & $getCurrentProcessId())
  speakerAt = $(%*{"x": -37.860667414165, "y": 69, "z": 9.5985907756771, "at": 12,
    "look": {"block": "minecraft:chest", "x": -36, "y": 69, "z": 11}})

proc remember(directory, actor, message: string, arguments: JsonNode, private = false, at = speakerAt): JsonNode =
  ## Run the worker's remember tool for one human message.
  let reply = memories.execute(directory, "Probe", actor, if actor == Alice: "Alice" else: "Bob", private,
    "remember_fact", $arguments, message, at)
  memories.poll()
  fromJson(toJson(reply), JsonNode)

proc rejected(directory, actor, message: string, arguments: JsonNode, expected: string, private = false,
    at = speakerAt) =
  ## Require a tool error before any durable write.
  let path = directory / "Probe.json"
  let before = if fileExists(path): readFile(path) else: ""
  try:
    discard remember(directory, actor, message, arguments, private, at)
    doAssert false, "saved without provenance: " & message & " " & $arguments
  except ValueError as error:
    doAssert expected in error.msg, error.msg
  doAssert (if fileExists(path): readFile(path) else: "") == before, message

proc located(directory, actor, name: string, private = false): PlaceLookup =
  ## Resolve a place from a freshly loaded cache.
  memories.service(directory, "")
  memories.poll()
  memories.locate(directory, "Probe", actor, private, name)

proc provenance() =
  ## Genuine, invented, contradictory and non-finite coordinates.
  let directory = root / "facts"
  createDir(directory)
  memories.start(directory)
  defer: memories.shutdown()

  # Deictic teaching stores the captured speaker position.
  let mine = remember(directory, Alice, "please remember this is our mine entrance",
    %*{"key": "mine_entrance", "value": "our mine entrance", "scope": "shared", "here": true})
  doAssert mine["location"]["source"].getStr == "captured speaker position" and mine["location"]["x"].getFloat == -37.860667414165
  doAssert mine["location"]["observedTick"].getInt == 12
  let older = remember(directory, Alice, "remember this is our camp",
    %*{"key": "camp", "value": "our camp", "scope": "shared", "here": true},
    at = """{"x":2,"y":64,"z":3,"at":"unknown","look":false}""")
  doAssert older["location"]["x"].getFloat == 2
  doAssert older["location"]["observedTick"].kind == JNull

  # Invented nearby-building coordinates are refused, with or without here.
  for arguments in [%*{"key": "mine_entrance", "value": "mine entrance at 12 64 30", "scope": "shared"},
      %*{"key": "mine_entrance", "value": "mine entrance at 12 64 30", "scope": "shared", "here": true}]:
    rejected(directory, Alice, "please remember this is our mine entrance", arguments, "did not state")
  # A here flag or deictic value needs a human place reference.
  rejected(directory, Alice, "remember the mine entrance",
    %*{"key": "mine_entrance", "value": "mine entrance", "scope": "shared", "here": true}, "does not refer")
  rejected(directory, Alice, "remember the mine entrance",
    %*{"key": "mine_entrance", "value": "the mine entrance is here", "scope": "shared"}, "does not refer")
  # Contradicting the player's own numbers is refused.
  rejected(directory, Alice, "remember the quarry is at 10 64 -20",
    %*{"key": "quarry", "value": "quarry at 10 64 20", "scope": "shared"}, "did not state")
  # Non-finite or out-of-world message numbers ground nothing.
  rejected(directory, Alice, "remember the vault is at x=1e999 y=64 z=1",
    %*{"key": "vault", "value": "vault x=1 y=64 z=1", "scope": "shared"}, "did not state")
  rejected(directory, Alice, "remember the vault is at nan 64 1",
    %*{"key": "vault", "value": "vault at 0 64 1", "scope": "shared"}, "did not state")
  let nonFinite = remember(directory, Alice, "remember the vault is at inf 64 1",
    %*{"key": "vault", "value": "vault at inf 64 1", "scope": "shared"})
  doAssert nonFinite{"location"}.isNil

  # Explicit stated coordinates, including the second place in one message.
  let quarry = remember(directory, Alice, "remember the quarry is at 10, 64, -20.",
    %*{"key": "quarry", "value": "quarry at 10 64 -20", "scope": "shared"})
  doAssert quarry["location"]["source"].getStr == "stated coordinates" and quarry["location"]["z"].getFloat == -20.0
  let farm = remember(directory, Alice, "remember the barn is at x=1 y=70 z=2 and the silo at x=5 y=71 z=9",
    %*{"key": "silo", "value": "silo x=5 y=71 z=9", "scope": "shared"})
  doAssert farm["location"]["x"].getFloat == 5.0
  # A rounded observed position is replaced by the exact captured snapshot.
  let rounded = remember(directory, Alice, "remember this spot is the lookout",
    %*{"key": "lookout", "value": "lookout at -38, 69, 10", "scope": "shared"})
  doAssert rounded["location"]["source"].getStr == "captured speaker position" and rounded["location"]["z"].getFloat == 9.5985907756771
  # Pointing at a block grounds that block's coordinates.
  let chest = remember(directory, Alice, "remember this chest is the iron chest",
    %*{"key": "iron_chest", "value": "iron chest at -36 69 11", "scope": "shared"})
  doAssert chest["location"]["source"].getStr == "observed looked-at block"
  # Without a pointing word, the looked-at block is not evidence.
  rejected(directory, Alice, "remember the gold chest",
    %*{"key": "gold_chest", "value": "gold chest at -36 69 11", "scope": "shared"}, "did not state")

  # Nonspatial memories stay ordinary.
  let plain = remember(directory, Alice, "remember supplies are in the north chest",
    %*{"key": "supplies", "value": "north chest", "scope": "shared"})
  doAssert plain{"location"}.isNil and plain["durable"].getBool

  # Private teaching stays private; another player cannot resolve it.
  let stash = remember(directory, Alice, "remember this spot is my secret stash",
    %*{"key": "secret_stash", "value": "secret stash", "scope": "private", "here": true}, private = true)
  doAssert stash["location"]["x"].getFloat == -37.860667414165
  rejected(directory, Alice, "remember my secret den",
    %*{"key": "secret_den", "value": "secret den at 1 2 3", "scope": "private"}, "did not state", private = true)
  doAssert located(directory, Alice, "secret stash", true).ok
  doAssert located(directory, Alice, "secret stash").reason == plUnknown
  doAssert located(directory, Bob, "secret stash", true).reason == plUnknown

  # Duplicates: a correction updates one record; another player's different
  # mine entrance makes the name ambiguous instead of guessed.
  discard remember(directory, Alice, "correction: the mine entrance is at -37.5 69 9.5",
    %*{"key": "Mine_Entrance", "value": "mine entrance -37.5 69 9.5", "scope": "shared"})
  var count = 0
  for fact in parseJson(readFile(directory / "Probe.json"))["facts"]:
    if fact["key"].getStr.toLowerAscii == "mine_entrance": inc count
  doAssert count == 1
  doAssert located(directory, Bob, "the mine entrance").position.x == -37.5
  discard remember(directory, Bob, "remember the mine entrance is at 200 40 200",
    %*{"key": "mine_entrance", "value": "mine entrance at 200 40 200", "scope": "shared"})
  doAssert located(directory, Bob, "mine entrance").reason == plAmbiguous
  doAssert located(directory, Alice, "vault").reason == plUnlocated
  doAssert located(directory, Alice, "old well").reason == plUnknown

  # Legacy value-text coordinates still resolve as before.
  let legacy = root / "legacy"
  createDir(legacy)
  let broken = %*{"key": "dock", "value": "dock at 11 65 12", "scope": "shared",
    "owner": Alice, "source": "monofuel", "location": {"x": "unknown", "y": 65, "z": 12},
    "extension": {"color": "blue"}}
  writeFile(legacy / "Probe.json", $(%*{"schema": 1, "facts": [
    {"key": "tower", "value": "tower at 10 80 10.", "scope": "shared", "owner": Alice, "source": "monofuel"}, broken]}))
  doAssert located(legacy, Bob, "tower").position.y == 80.0
  doAssert located(legacy, Bob, "dock").reason == plUnlocated
  discard remember(legacy, Alice, "remember the bridge is spruce",
    %*{"key": "bridge", "value": "spruce", "scope": "shared"})
  doAssert parseJson(readFile(legacy / "Probe.json"))["facts"][1] == broken

proc fakeModel() {.thread.} =
  ## Model that corrects invented coordinates after the tool error and asks
  ## where a second place is after its save is refused.
  let listener = newSocket()
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  for index in 0 ..< ModelRequests:
    var client: Socket
    listener.accept(client)
    discard client.recvLine()
    var size = 0
    while true:
      let line = client.recvLine()
      if line.strip.len == 0: break
      if line.toLowerAscii.startsWith("content-length:"): size = parseInt(line.split(':')[1].strip)
    var body = ""
    while body.len < size: body.add client.recv(size - body.len)
    let input = parseJson(body)["input"]
    let latest = input[^1]
    var call: JsonNode
    var text = "Done."
    if latest{"type"}.getStr == "function_call_output":
      let output = parseJson(latest["output"].getStr)
      if not output{"ok"}.getBool: rejections.send(output{"error"}.getStr)
    case index
    of 0: call = %*{"key": "mine_entrance", "value": "mine entrance at 12 64 30", "scope": "shared"}
    of 1: call = %*{"key": "mine_entrance", "value": "our mine entrance", "scope": "shared", "here": true}
    of 3: call = %*{"key": "old_well", "value": "old well", "scope": "shared", "here": true}
    of 4: text = "I didn't save that place. Where is the old well?"
    else: discard
    let response = if call != nil:
        %*{"output": [{"type": "function_call", "name": "remember_fact", "call_id": "memory" & $input.len, "arguments": $call}]}
      else: %*{"output": [{"type": "message", "role": "assistant", "content": [{"type": "output_text", "text": text}]}]}
    let contents = $response
    client.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " &
      $contents.len & "\r\n\r\n" & contents)
    client.close()
  listener.close()

proc receiveReply(): string =
  ## Wait for the worker's delivered reply.
  let deadline = getMonoTime() + initDuration(seconds = 10)
  while folks.pendingReplies() == 0:
    doAssert getMonoTime() < deadline, "the chat worker did not reply"
    sleep(1)
  let reply = folks.takeReply()
  doAssert not reply.isError, reply.text
  reply.text

proc correctionThroughWorker() =
  ## The actual tool error reaches the model, which corrects or asks.
  let directory = root / "worker-facts"
  createDir(directory)
  ports.open()
  rejections.open()
  var server: Thread[void]
  createThread(server, fakeModel)
  putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:" & $ports.recv() & "/v1")
  putEnv("WAYFOLK_LLM_MODEL", "local")
  folks.start(root / "dumps", directory)
  folks.addFolk("Probe")
  folks.reply("Probe", "", "please remember this is our mine entrance", false, true, actor = Alice,
    memoryAccess = "remember", speaker = "Alice", speakerAt = speakerAt, memoryOnly = true)
  doAssert receiveReply() == "Done."
  doAssert "did not state" in rejections.recv()
  let facts = parseJson(readFile(directory / "Probe.json"))["facts"]
  doAssert facts.len == 1 and facts[0]["location"]["x"].getFloat == -37.860667414165, $facts
  folks.reply("Probe", "", "remember the old well", false, true, actor = Alice,
    memoryAccess = "remember", speaker = "Alice", speakerAt = speakerAt, memoryOnly = true)
  let clarification = receiveReply()
  doAssert clarification == "I didn't save that place. Where is the old well?", clarification
  doAssert "does not refer" in rejections.recv()
  doAssert parseJson(readFile(directory / "Probe.json"))["facts"].len == 1
  joinThread(server)
  ports.close()
  rejections.close()
  folks.requestQuiescence()
  while not folks.quiescent(): sleep(1)
  folks.requestStop()
  while not folks.stopped(): sleep(1)
  folks.shutdown()

proc main() =
  ## Run the provenance checks in an owned temporary directory.
  createDir(root)
  defer: removeDir(root)
  provenance()
  correctionThroughWorker()

when isMainModule: main()
