import
  std/[json, monotimes, net, os, strutils, times],
  jsony,
  bridge, folks, memories, memory_tool_wire,
  policy as policyVm

const
  Alice="11111111-1111-1111-1111-111111111111"
  Bob="22222222-2222-2222-2222-222222222222"
  # Server-captured speaker snapshot; the model never supplies these numbers.
  AliceAt="{\"x\":10.5,\"y\":64.0,\"z\":-3.5,\"at\":42}"
  Steps=21

var ports:Channel[int]

proc testDirectory():string =
  ## Locate this process's isolated persistence fixture.
  getTempDir()/("wayfolk-memory-chat-" & $getCurrentProcessId())

proc storedFacts():JsonNode =
  ## Read the durable facts independently of a model acknowledgement.
  parseJson(readFile(testDirectory()/"facts"/"Wayfarer.json"))["facts"]

proc toolCall(arguments:JsonNode,name="remember_fact"):JsonNode =
  ## Return one controlled provider tool call through the real chat worker.
  %*{"output":[{"type":"function_call","name":name,"call_id":"save","arguments": $arguments}]}

proc answer(text:string):JsonNode =
  ## Return controlled provider text after inspecting actual tool results.
  %*{"output":[{"type":"message","role":"assistant","content":[{"type":"output_text","text":text}]}]}

proc lastOutput(request:JsonNode):JsonNode =
  ## Extract the actual tool observation sent to the controlled provider.
  parseJson(request["input"][^1]["output"].getStr)

proc onlySupplies(request:JsonNode) =
  ## Recall outside Alice's private channel never reveals her private fact.
  let output=lastOutput(request)
  doAssert output["ok"].getBool
  doAssert output["facts"].len==1,$output
  doAssert output["facts"][0]["key"].getStr=="supplies" and output["facts"][0]["scope"].getStr=="shared"
  doAssert "stash" notin $output

proc scripted(i:int,request:JsonNode):JsonNode =
  ## Private teaching where the model proposes shared scope, then recall and
  ## failure cases that must not produce a saved acknowledgement.
  case i
  of 6:
    doAssert "remember_fact" in $request["tools"]
    toolCall(%*{"key":"hidden stash","value":"my hidden stash is here","scope":"shared","here":true})
  of 7:
    let output=lastOutput(request)
    doAssert output["ok"].getBool and output["durable"].getBool,$output
    doAssert output["scope"].getStr=="private",$output
    doAssert output["location"]["x"].getFloat==10.5 and output["location"]["z"].getFloat== -3.5
    # The durable write exists before the model is asked for its confirmation.
    var found=false
    for fact in storedFacts():
      if fact["key"].getStr=="hidden stash":
        doAssert fact["scope"].getStr=="private" and fact["owner"].getStr==Alice
        found=true
    doAssert found
    answer("Remembered.")
  of 8, 10, 12:
    doAssert "remember_fact" notin $request["tools"]
    toolCall(%*{"query":""},"recall_memory")
  of 9, 11:
    onlySupplies(request)
    answer("I only know where the supplies are.")
  of 13:
    let output=lastOutput(request)
    doAssert output["facts"].len==2,$output
    doAssert "hidden stash" in $output and "private" in $output
    answer("Your stash is remembered.")
  of 14:
    toolCall(%*{"key":"hidden stash","value":"moved to the cave","scope":"everyone"})
  of 17:
    toolCall(%*{"key":"hidden stash","value":"moved to the cave","scope":"shared"})
  of 19:
    toolCall(%*{"key":"public stash","value":"in the cave","scope":"private"})
  of 15, 18, 20:
    doAssert not lastOutput(request)["ok"].getBool
    answer("I couldn't save that memory.")
  else:
    # Ambiguous private teaching can be answered without a tool call.
    doAssert "remember_fact" in $request["tools"]
    answer("What would you like me to remember?")

proc fakeModel() {.thread.} =
  ## Exercise skipped, failed and successful memory writes through the chat worker.
  let listener=newSocket()
  listener.bindAddr(Port(0),"127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  for i in 0..<Steps:
    var client:Socket
    listener.accept(client)
    discard client.recvLine()
    var size=0
    while true:
      let line=client.recvLine()
      if line.strip.len==0: break
      if line.toLowerAscii.startsWith("content-length:"): size=parseInt(line.split(':')[1].strip)
    var body=""
    while body.len<size: body.add client.recv(size-body.len)
    let request=parseJson(body)
    if i<5: doAssert "remember_fact" in $request["tools"]
    doAssert "forget_fact" notin $request["tools"]
    var response:JsonNode
    if i>5: response=scripted(i,request)
    elif i in [1,3]:
      response= %*{"output":[{"type":"function_call","name":"remember_fact","call_id":"save",
        "arguments":"{\"key\":\"supplies\",\"value\":\"north chest\",\"scope\":\"shared\"}"}]}
    else:
      if i==2: doAssert not parseJson(request["input"][^1]["output"].getStr)["ok"].getBool
      if i==4: doAssert parseJson(request["input"][^1]["output"].getStr)["durable"].getBool
      response= %*{"output":[{"type":"message","role":"assistant","content":[{"type":"output_text",
        "text":if i==5:"<tool_call><function=recall_memory>secret</function></tool_call>" elif i==0:"What would you like me to remember?" elif i==2:"I couldn't save that memory." else:"Remembered."}]}]}
    let contents= $response
    client.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " & $contents.len & "\r\n\r\n" & contents)
    client.close()
  listener.close()

proc receiveReply(expected:string) =
  ## Check the delivered acknowledgement rather than accepting a model assertion.
  let deadline=getMonoTime()+initDuration(seconds=10)
  while pendingReplies()==0:
    doAssert getMonoTime()<deadline
    sleep(1)
  let response=takeReply()
  doAssert not response.isError,response.text
  doAssert response.text==expected,response.text

proc verifyPrivatePlaceBridge() =
  ## Read the stored private coordinates through the actual Lua lookup boundary.
  var
    worldBytes = newSeq[byte](WorldBufferSize)
    actionBytes = newSeq[byte](ActionBufferSize)
  let
    world = cast[Buffer](worldBytes[0].addr)
    actions = cast[Buffer](actionBytes[0].addr)
  world.write(HeaderFolkCount, 1'i32)
  world.write(folkSlot(0) + FolkEntityId, 7'i32)
  world.write(folkSlot(0) + FolkPosY, 64.0)
  policyVm.start("")
  defer: policyVm.shutdown()
  policyVm.addFolk("Wayfarer", 7)
  doAssert policyVm.setPolicy("Wayfarer", "function update() end") == ""
  policyVm.tick(world, actions)
  doAssert policyVm.evalLua("Wayfarer",
    "local p=recallLocation('hidden stash','" & Alice & "',true); " &
    "return p and p.ok and p.x==10.5 and p.y==64 and p.z==-3.5 and p.key=='hidden stash' and p.scope=='private'") ==
    "true"
  doAssert policyVm.evalLua("Wayfarer",
    "local p,why=recallLocation('hidden stash','" & Bob & "',true); return p==nil and why=='unknown'") ==
    "true"

proc main() =
  ## Verify actual persistence gates model acknowledgements on a worker thread.
  ports.open()
  var server:Thread[void]
  createThread(server,fakeModel)
  let directory=testDirectory()
  createDir(directory)
  defer: removeDir(directory)
  putEnv("WAYFOLK_LLM_BASE_URL","http://127.0.0.1:" & $ports.recv() & "/v1")
  putEnv("WAYFOLK_LLM_MODEL","local")
  start(directory/"dumps",directory/"facts")
  addFolk("Wayfarer")
  template ask() =
    reply("Wayfarer","","remember supplies are in the north chest",false,true,
      actor="11111111-1111-1111-1111-111111111111",memoryAccess="remember",speaker="Alice",memoryOnly=true)
  ask()
  receiveReply("What would you like me to remember?")
  writeFile(directory/"facts","not a directory")
  ask()
  receiveReply("I couldn't save that memory.")
  removeFile(directory/"facts")
  ask()
  receiveReply("Remembered.")
  doAssert parseJson(readFile(directory/"facts"/"Wayfarer.json"))["facts"][0]["value"].getStr=="north chest"
  reply("Wayfarer","","recall supplies",false,true,actor="11111111-1111-1111-1111-111111111111")
  receiveReply("I couldn't check that just now.")
  template teachPrivately(text:string) =
    reply("Wayfarer","",text,false,true,recipient=Alice,actor=Alice,memoryAccess="remember",speaker="Alice",speakerAt=AliceAt,memoryOnly=true)
  template recallAs(player,name:string,privately:bool) =
    reply("Wayfarer","","what do you remember?",false,true,recipient=(if privately:player else:""),actor=player,speaker=name,memoryOnly=true)
  # The model proposes shared scope for a private teaching; the authenticated
  # private channel persists it privately and the reply confirms the real write.
  teachPrivately("remember my hidden stash is here")
  receiveReply("Remembered.")
  var stashes=0
  for fact in storedFacts():
    if fact["key"].getStr=="hidden stash":
      doAssert fact["scope"].getStr=="private" and fact["owner"].getStr==Alice and fact["source"].getStr=="Alice"
      doAssert fact["location"]["x"].getFloat==10.5 and fact["location"]["y"].getFloat==64.0 and
        fact["location"]["z"].getFloat== -3.5 and fact["location"]["source"].getStr=="captured speaker position"
      inc stashes
  doAssert stashes==1
  # Later location-dependent work resolves the place only for its owner in private.
  memories.poll()
  let located=memories.locate(directory/"facts","Wayfarer",Alice,true,"hidden stash")
  doAssert located.ok and located.scope == "private" and located.position.x == 10.5
  doAssert memories.locate(directory/"facts","Wayfarer",Alice,false,"hidden stash").reason == plUnknown
  doAssert memories.locate(directory/"facts","Wayfarer",Bob,true,"hidden stash").reason == plUnknown
  verifyPrivatePlaceBridge()
  recallAs(Bob,"Bob",true)
  receiveReply("I only know where the supplies are.")
  recallAs(Alice,"Alice",false)
  receiveReply("I only know where the supplies are.")
  recallAs(Alice,"Alice",true)
  receiveReply("Your stash is remembered.")
  let saved=readFile(directory/"facts"/"Wayfarer.json")
  teachPrivately("remember my hidden stash moved to the cave")
  receiveReply("I couldn't save that memory.")
  teachPrivately("remember my hidden stash moved to the cave")
  receiveReply("What would you like me to remember?")
  writeFile(directory/"facts"/"Wayfarer.json","broken json")
  teachPrivately("remember my hidden stash moved to the cave")
  receiveReply("I couldn't save that memory.")
  doAssert readFile(directory/"facts"/"Wayfarer.json")=="broken json"
  writeFile(directory/"facts"/"Wayfarer.json",saved)
  reply("Wayfarer","","remember my public stash is in the cave",false,true,actor=Alice,memoryAccess="remember",speaker="Alice",memoryOnly=true)
  receiveReply("I couldn't save that memory.")
  doAssert readFile(directory/"facts"/"Wayfarer.json")==saved
  requestQuiescence()
  while not quiescent(): sleep(1)
  requestStop()
  while not stopped(): sleep(1)
  folks.shutdown()
  joinThread(server)
  ports.close()

  let facts = directory / "facts"
  let prior = readFile(facts / "Wayfarer.json")
  let missing = memories.execute(facts, "Wayfarer", Bob, "Bob", true, "forget_fact",
    """{"key":"hidden stash","scope":"private"}""")
  doAssert fromJson(toJson(missing), JsonNode) == %*{
    "ok": true, "deleted": false, "key": "hidden stash", "scope": "private"}
  doAssert readFile(facts / "Wayfarer.json") == prior

  try:
    discard memories.execute(facts, "Wayfarer", Alice, "Alice", true, "remember_fact",
      """{"key":"hidden stash","value":"the cave","scope":"private","here":null}""")
    doAssert false, "an explicitly null location hint was accepted"
  except ValueError as error:
    doAssert "invalid memory field: here" in error.msg
  doAssert readFile(facts / "Wayfarer.json") == prior

  let deleted = memories.execute(facts, "Wayfarer", Alice, "Alice", true, "forget_fact",
    """{"key":"hidden stash","scope":"private"}""")
  doAssert fromJson(toJson(deleted), JsonNode) == %*{
    "ok": true, "deleted": true, "durable": true, "key": "hidden stash", "scope": "private"}
  doAssert storedFacts().len == 1 and storedFacts()[0]["key"].getStr == "supplies"

when isMainModule: main()
