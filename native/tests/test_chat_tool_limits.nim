import
  std/[json, monotimes, net, os, strutils, times],
  folks, chattools,
  observations/[actor_status, outcomes]

var ports: Channel[int]

proc fakeModel(mode: int) {.thread.} =
  ## Simulate model inactivity or an endlessly tool-calling provider.
  let listener=newSocket()
  listener.bindAddr(Port(0),"127.0.0.1"); listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  for round in 0..(if mode==0:0 else:3):
    var client: Socket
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
    if round==3: doAssert request["tool_choice"].getStr=="none"
    if mode == 0:
      sleep(3000)
      client.close()
      break
    let response=if mode==2:
        $(%*{"output":[{"type":"message","role":"assistant","content":[{"type":"output_text","text":"What are you doing?"}]}]})
      else: $(%*{"output":[{"type":"function_call","name":"inspect_self","call_id":"self" & $round,"arguments":"{}"}]})
    client.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " & $response.len & "\r\n\r\n" & response)
    client.close()
  listener.close()

ports.open()
let dumpDir=getTempDir()/("wayfolk-tool-limits-" & $getCurrentProcessId())
createDir(dumpDir)
for mode in 0..2:
  var server: Thread[int]
  createThread(server,fakeModel,mode)
  putEnv("WAYFOLK_LLM_BASE_URL","http://127.0.0.1:" & $ports.recv() & "/v1")
  putEnv("WAYFOLK_LLM_TIMEOUT_SECONDS","2")
  folks.start(dumpDir); folks.addFolk("Wayfarer")
  if mode==2:
    folks.say("Wayfarer","How are you?")
    discard folks.takeReply()
  let start=getMonoTime()
  folks.reply("Wayfarer","Use read tools.","What are you doing?",false,mode!=2)
  while folks.pendingReplies()==0:
    doAssert getMonoTime()-start<initDuration(seconds=4),"the idle or tool-round limit did not stop the fixture"
    for request in chattools.poll():
      if mode != 0:
        let self = actorStatus(%*{"job":"homestead"}, ActorSnapshot(), request.folk, request.recipient, 100)
        chattools.respond(request, ReadOutcome(kind: readSelf, self: self))
    sleep(1)
  let reply=folks.takeReply()
  if mode==2:
    doAssert not reply.isError,reply.text
    doAssert reply.text=="Fair enough.",reply.text
  else:
    doAssert reply.isError,reply.text
    doAssert (if mode==0:"model inactivity timeout" else:"round limit") in reply.text,reply.text
    while folks.pendingReplies()==0:
      doAssert getMonoTime()-start<initDuration(seconds=4),"failure acknowledgement was lost"
      sleep(1)
    let acknowledgement=folks.takeReply()
    doAssert not acknowledgement.isError
    doAssert acknowledgement.text=="I couldn't answer just now. Try me again in a moment."
  folks.requestQuiescence()
  while not folks.quiescent(): sleep(1)
  folks.requestStop()
  while not folks.stopped(): sleep(1)
  folks.shutdown()
  joinThread(server)
ports.close()
for path in walkFiles(dumpDir/"*.md"): removeFile(path)
removeDir(dumpDir)
