## A held background HTTP request must not prevent a typed human decision.
import
  std/[json, monotimes, nativesockets, net, os, strutils, times],
  decide

var ports:Channel[int]
var received:Channel[bool]
var release:Channel[bool]

proc body(client:Socket):JsonNode =
  ## Read the local fixture request without involving a serving backend.
  var size=0
  discard client.recvLine()
  while true:
    let line=client.recvLine()
    if line.strip.len==0: break
    if line.toLowerAscii.startsWith("content-length:"): size=parseInt(line.split(':')[1].strip)
  var text=""
  while text.len<size: text.add client.recv(size-text.len)
  result = parseJson(text)
  doAssert result["model"].getStr == "fixture"

proc answer(client:Socket,content:string) =
  ## Complete one fixture HTTP request.
  let payload= $(%*{"choices":[{"message":{"content":content}}]})
  client.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " & $payload.len & "\r\n\r\n" & payload)
  client.close()

proc server() {.thread.} =
  ## Hold the first connection while serving the independently queued second.
  let listener=newSocket()
  listener.bindAddr(Port(0),"127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  var background:Socket
  listener.accept(background)
  discard background.body()
  received.send(true)
  while true:
    if release.tryRecv().dataAvailable: break
    var ready= @[listener.getFd()]
    if selectRead(ready,50)>0:
      var foreground:Socket
      listener.accept(foreground)
      let request=foreground.body()
      doAssert request["reasoning_effort"].getStr=="low","argument extraction lost the explicit human-intent setting"
      doAssert request["response_format"]["json_schema"]["schema"]["required"] ==
        %*["choice", "items", "reference_query"]
      foreground.answer("{\"choice\":\"craft_items\",\"items\":[{\"item\":\"chest\",\"count\":2}],\"reference_query\":null}")
      discard release.recv()
      break
  background.answer("{\"choice\":\"wait\"}")
  listener.close()

proc main() =
  ## Verify actual transport concurrency with the existing independent worker.
  ports.open(); received.open(); release.open()
  var fixture:Thread[void]
  createThread(fixture,server)
  putEnv("WAYFOLK_LLM_BASE_URL","http://127.0.0.1:" & $ports.recv() & "/v1")
  putEnv("WAYFOLK_LLM_API_KEY","none")
  putEnv("WAYFOLK_LLM_MODEL","fixture")
  putEnv("WAYFOLK_INTENT_REASONING","low")
  start()
  defer:
    release.send(true)
    requestQuiescence()
    while not quiescent(): sleep(1)
    requestStop()
    while not stopped(): sleep(1)
    shutdown()
    joinThread(fixture)
  ask(DecisionJob(folk:"Probe",key:"homestead_plan:held",instructions:"fixture",state:"fixture",options: @[("wait","wait")]))
  discard received.recv()
  let started=getMonoTime()
  ask(DecisionJob(folk:"Probe",key:"intent_args:quantity",instructions:"fixture",state:"two chests",options: @[("craft_items","craft")],itemSlots:4))
  while getMonoTime()-started<initDuration(seconds=3):
    for response in poll():
      doAssert response.key=="intent_args:quantity","background response was released before the foreground decision"
      doAssert response.error=="" and response.choice=="craft_items"
      doAssert parseJson(response.details)["items"][0]["count"].getInt==2
      doAssert not quiescent(),"the background work was not held"
      return
    sleep(1)
  doAssert false,"a human action decision waited behind background planning"

when isMainModule: main()
