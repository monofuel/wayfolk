import
  std/[json, monotimes, net, os, strutils, times],
  folks

var ports: Channel[int]

proc fakeModel() {.thread.} =
  ## Inspect the actual chat requests without running an inference model.
  let listener=newSocket()
  listener.bindAddr(Port(0),"127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  for i in 0..4:
    var client: Socket
    listener.accept(client)
    doAssert client.recvLine().startsWith("POST /v1/responses ")
    var size=0
    while true:
      let line=client.recvLine()
      if line.strip.len==0: break
      if line.toLowerAscii.startsWith("content-length:"):
        size=parseInt(line.split(':')[1].strip)
    var body=""
    while body.len<size: body.add client.recv(size-body.len)
    let
      request=parseJson(body)
      input=request["input"]
      instructions=input[0]["content"][0]["text"].getStr
      message=input[^1]["content"][0]["text"].getStr
    doAssert input[0]["role"].getStr=="system"
    doAssert input[^1]["role"].getStr=="user"
    doAssert request["model"].getStr=="local-max"
    doAssert request["max_output_tokens"].getInt>=4096
    doAssert request["reasoning"]["effort"].getStr=="none"
    doAssert "cannot aim at mature wheat" notin $input
    if i==0:
      doAssert "PRIVATE_ACTIVITY" notin instructions
      doAssert message=="diggy diggy hole!"
      doAssert "later message" notin $input
    elif i==1:
      doAssert "PRIVATE_ACTIVITY" in instructions
      doAssert "eight planted crops" in instructions
      doAssert message=="how is the farm?"
    elif i==2:
      doAssert "You have recently asked a question" in instructions
      doAssert message=="Peaceful mode is relaxing."
    elif i==3:
      doAssert "Replace that question" in message
      doAssert input[^2]["content"][0]["text"].getStr=="What are you doing?"
      doAssert "Peaceful mode is relaxing." in $input
    else:
      doAssert message=="hello"
    let text=if i==0: "Fixture reply. How are you?" elif i==1: "Fixture reply"
      elif i==2: "What are you doing?"
      elif i==3: "Peaceful days are lovely."
      else: ""
    let response = $(%*{"output":[{"type":"message","role":"assistant",
      "content":[{"type":"output_text","text":text}]}]})
    client.send("HTTP/1.1 200 OK\r\nx-mle-request-id: fixture-request-" & $i &
      "\r\nx-model-router-selected-model: fixture-backend\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " &
      $response.len & "\r\n\r\n" & response)
    client.close()
  listener.close()

proc receiveReply(expected: string) =
  ## Verify a reply arrives through the bounded chat worker.
  let deadline=getMonoTime()+initDuration(seconds=10)
  while pendingReplies()==0:
    doAssert getMonoTime()<deadline,"chat fixture timed out"
    sleep(1)
  let response=takeReply()
  doAssert not response.isError,response.text
  doAssert response.text==expected,response.text

ports.open()
var server: Thread[void]
createThread(server,fakeModel)
let port=ports.recv()
putEnv("WAYFOLK_LLM_BASE_URL","http://127.0.0.1:" & $port & "/v1")
putEnv("WAYFOLK_LLM_MODEL","local-max")
let dumpDir=getTempDir()/("wayfolk-chat-context-" & $getCurrentProcessId())
createDir(dumpDir)
start(dumpDir)
addFolk("Wayfarer")
setStatus("Wayfarer","PRIVATE_ACTIVITY")
say("Wayfarer","I can't finish this chore: cannot aim at mature wheat")
discard takeReply()
onChat("monofuel","diggy diggy hole!")
onChat("monofuel","later message")
reply("Wayfarer","Reply naturally.","diggy diggy hole!",false)
receiveReply("Fixture reply. How are you?")
reply("Wayfarer","Verified farm: eight planted crops.","how is the farm?",true)
receiveReply("Fixture reply")
onChat("monofuel","Peaceful mode is relaxing.")
reply("Wayfarer","React naturally.","Peaceful mode is relaxing.",false)
receiveReply("Peaceful days are lovely.")
reply("Wayfarer","Reply naturally.","hello",false)
receiveReply("I lost my train of thought for a moment.")
requestQuiescence()
while not quiescent(): sleep(1)
requestStop()
while not stopped(): sleep(1)
shutdown()
joinThread(server)
ports.close()
var dumps=0
for path in walkFiles(dumpDir/"*.md"):
  let content=readFile(path)
  doAssert "Exact request JSON" in content
  doAssert "Exact response JSON" in content
  doAssert "x-mle-request-id: fixture-request-" in content
  doAssert "x-model-router-selected-model: fixture-backend" in content
  doAssert "Fixture reply" in content or "Peaceful days are lovely." in content
  inc dumps
  removeFile(path)
doAssert dumps==4,$dumps
removeDir(dumpDir)
