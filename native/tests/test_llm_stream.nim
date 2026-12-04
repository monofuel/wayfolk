import
  std/[json, monotimes, net, options, os, strutils, times],
  openai_leap/[common, tokenstreams],
  modelconfig

var ports: Channel[int]

proc request(client: Socket): string =
  ## Read the fixture request and verify that the client asks for a stream.
  result = client.recvLine()
  var size = 0
  while true:
    let line = client.recvLine().strip()
    if line == "": break
    if line.toLowerAscii().startsWith("content-length:"):
      size = parseInt(line[15..^1].strip())
  var body: string
  while body.len < size: body.add client.recv(size - body.len)
  doAssert parseJson(body)["stream"].getBool

proc model() {.thread.} =
  ## Exercise split token events, transport heartbeats and a subsequent request.
  let server = newSocket()
  server.bindAddr(Port(0), "127.0.0.1")
  server.listen()
  ports.send(server.getLocalAddr()[1].int)
  for round in 0..<4:
    var client: Socket
    server.accept(client)
    let path = client.request()
    doAssert (if round == 3: "/chat/completions" else: "/responses") in path
    client.send("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\nX-MLE-Request-Id: stream-case\r\n\r\n")
    case round
    of 0:
      for i in 0..<9:
        # Deliberately split each event in the middle of the wire data.
        client.send("data: {\"type\":\"response.reasoning_text.delta\",")
        sleep(160)
        client.send("\"delta\":\"" & $i & "\"}\r\n\r\n")
      client.send("data: {\"type\":\"response.completed\",\"response\":{\"output\":[{\"type\":\"function_call\",\"name\":\"recall_memory\",\"arguments\":\"{}\",\"call_id\":\"1\"}]}}\n\n")
    of 1:
      # Transport heartbeats alone do not extend the model's lifetime.
      try:
        for _ in 0..<16:
          client.send(": keep-alive\n\n", flags={}, maxRetries=0)
          sleep(130)
      except OSError:
        discard
    of 2:
      client.send("event: response.failed\ndata: {\"response\":{\"status\":\"failed\"}}\n\n")
    else:
      client.send("data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"mapping\",\"content\":\"{\\\"choice\\\":\"},\"finish_reason\":null}]}\n\n")
      client.send("data: {\"choices\":[{\"delta\":{\"content\":\"\\\"walk\\\"}\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n")
    client.close()
  server.close()

if paramCount() == 1 and paramStr(1) == "--live":
  let base = llmBaseUrl()
  let route = llmModel()
  let api = openModelConnection(base, getEnv("WAYFOLK_LLM_API_KEY", "none"))
  let request = CreateResponseReq(model: route, max_output_tokens: some(512), input: some(@[
    ResponseInput(`type`: "message", role: some("user"),
      content: some(@[ResponseInputContent(`type`: "input_text", text: some("Reply only with the word spruce."))]))]))
  let reply = api.streamResponse(request, 90)
  doAssert reply.wire.streamed
  doAssert reply.output[^1].content.get()[0].text.get("").toLowerAscii().contains("spruce")
  api.close()
  quit(0)

ports.open()
var thread: Thread[void]
createThread(thread, model)
let api = openModelConnection("http://127.0.0.1:" & $ports.recv() & "/v1", "fixture")
let start = getMonoTime()
let typedRequest = CreateResponseReq(model: "fixture")
let response = api.streamResponse(typedRequest, 1)
doAssert getMonoTime() - start > initDuration(seconds=1)
doAssert response.wire.reasoning == "012345678"
doAssert response.wire.streamed
doAssert response.wire.headers == @[("x-mle-request-id", "stream-case")]
doAssert response.output[0].name.get() == "recall_memory"
doAssert response.output[0].arguments.get() == "{}"
let idleStart = getMonoTime()
try:
  discard api.streamResponse(typedRequest, 1)
  doAssert false, "heartbeats kept an idle model alive"
except ModelIdleError:
  let elapsed = getMonoTime() - idleStart
  doAssert elapsed >= initDuration(seconds=1) and elapsed < initDuration(seconds=3)
try:
  discard api.streamResponse(typedRequest, 3)
  doAssert false, "the provider failure became a completed response"
except IOError as error:
  doAssert "response.failed" in error.msg
let decision = api.postModel("/chat/completions", """{"stream":true}""", 3)
doAssert decision.reasoning == "mapping"
doAssert parseJson(decision.body)["choices"][0]["message"]["content"].getStr == """{"choice":"walk"}"""
api.close()
joinThread(thread)
ports.close()
