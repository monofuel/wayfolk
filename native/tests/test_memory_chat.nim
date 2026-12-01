import
  std/[json, monotimes, net, os, strutils, times],
  folks

var ports:Channel[int]

proc fakeModel() {.thread.} =
  ## Exercise skipped, failed and successful memory writes through the chat worker.
  let listener=newSocket()
  listener.bindAddr(Port(0),"127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  for i in 0..5:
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
    if i in [1,3]:
      response= %*{"output":[{"type":"function_call","name":"remember_fact","call_id":"save",
        "arguments":"{\"key\":\"supplies\",\"value\":\"north chest\",\"scope\":\"shared\"}"}]}
    else:
      if i==2: doAssert not parseJson(request["input"][^1]["output"].getStr)["ok"].getBool
      if i==4: doAssert parseJson(request["input"][^1]["output"].getStr)["durable"].getBool
      response= %*{"output":[{"type":"message","role":"assistant","content":[{"type":"output_text",
        "text":if i==5:"<tool_call><function=recall_memory>secret</function></tool_call>" else:"Remembered."}]}]}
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

proc main() =
  ## Verify actual persistence gates model acknowledgements on a worker thread.
  ports.open()
  var server:Thread[void]
  createThread(server,fakeModel)
  let directory=getTempDir()/("wayfolk-memory-chat-" & $getCurrentProcessId())
  createDir(directory)
  defer: removeDir(directory)
  putEnv("WAYFOLK_LLM_BASE_URL","http://127.0.0.1:" & $ports.recv() & "/v1")
  putEnv("WAYFOLK_LLM_MODEL","local")
  start(directory/"dumps",directory/"facts")
  addFolk("Wayfarer")
  template ask() =
    reply("Wayfarer","","remember supplies are in the north chest",false,true,
      actor="11111111-1111-1111-1111-111111111111",memoryAccess="remember",speaker="Alice")
  ask()
  receiveReply("I couldn't confirm that memory change.")
  writeFile(directory/"facts","not a directory")
  ask()
  receiveReply("I couldn't confirm that memory change.")
  removeFile(directory/"facts")
  ask()
  receiveReply("Remembered.")
  doAssert parseJson(readFile(directory/"facts"/"Wayfarer.json"))["facts"][0]["value"].getStr=="north chest"
  reply("Wayfarer","","recall supplies",false,true,actor="11111111-1111-1111-1111-111111111111")
  receiveReply("I couldn't check that just now.")
  requestQuiescence()
  while not quiescent(): sleep(1)
  requestStop()
  while not stopped(): sleep(1)
  shutdown()
  joinThread(server)
  ports.close()

when isMainModule: main()
