## Loopback model fixture for the isolated Forge ordinary-chest chat test.
## Prints its dynamic port, then verifies the live game's tool results before
## writing the scripted replies. Run with the Forge test namespace only.
import std/[json, net, strutils]

let listener = newSocket()
listener.bindAddr(Port(0), "127.0.0.1")
listener.listen()
echo listener.getLocalAddr()[1].int
flushFile(stdout)

const count = "I found 4 pickaxes: 1 wooden, 1 stone, 1 iron, and 1 diamond."
const kinds = "I found 1 wooden, 1 iron, 1 diamond, and 1 netherite pickaxes."
for round in 0..<4:
  var client: Socket
  listener.accept(client)
  doAssert client.recvLine().startsWith("POST /v1/responses ")
  var size = 0
  while true:
    let line = client.recvLine().strip
    if line == "": break
    if line.toLowerAscii.startsWith("content-length:"): size = parseInt(line.split(':', 1)[1].strip)
  var body: string
  while body.len < size: body.add client.recv(size - body.len)
  let request = parseJson(body)
  let input = request["input"]
  var output: JsonNode
  if round in [0, 2]:
    doAssert input[^1]["content"][0]["text"].getStr == (if round == 0: "How many pickaxes do we have?" else: "what kind?")
    if round == 2:
      var hasEvidence = false
      for entry in input:
        if entry{"type"}.getStr == "function_call_output":
          hasEvidence = parseJson(entry["output"].getStr){"result","item_breakdown","stone_pickaxe"}.getInt == 1
      doAssert hasEvidence, "the follow-up did not receive the original chest observation"
    output = %*[{"type":"function_call","name":"inspect_chests","call_id":"count","arguments":"{\"item\":\"pickaxes\"}"}]
  else:
    let observation = parseJson(input[^1]["output"].getStr)
    doAssert observation["known_counts"]["pickaxes"].getInt == 4, $observation
    let expected = if round == 1:
        %*{"wooden_pickaxe":1,"stone_pickaxe":1,"iron_pickaxe":1,"diamond_pickaxe":1}
      else: %*{"wooden_pickaxe":1,"iron_pickaxe":1,"diamond_pickaxe":1,"netherite_pickaxe":1}
    doAssert observation["item_breakdown"] == expected, $observation
    output = %*[{"type":"message","content":[{"type":"output_text","text":(if round == 1: count else: kinds)}]}]
  let response = $(%*{"output":output})
  client.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " & $response.len & "\r\n\r\n" & response)
  client.close()
listener.close()
echo "Forge companion model fixture verified both real chest receipts and history"
