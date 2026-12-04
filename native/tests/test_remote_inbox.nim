import
  std/[json, options, strutils, unittest],
  jsony,
  ../[decide, remote_inbox, remote_wire]

proc msg(id: int64, actor = "a-uuid", authority = "owner", text = "hi", recipient = ""): InboxMessage =
  ## Construct one addressed chat event in the fixture.
  InboxMessage(id: id, sender: "Alex", actor: actor, authority: authority, text: text, recipient: recipient)

proc events(messages: varargs[InboxMessage]): seq[InboxWireEntry] =
  ## Create the typed entries exposed by the remote API.
  for message in messages:
    result.add InboxWireEntry(id: message.id, actor: message.actor, authority: message.authority,
      recipient: message.recipient, sender: some(message.sender), text: some(message.text))

suite "remote inbox":
  test "cold boot sets high water without replaying retained chat":
    var state: InboxCursor
    let a = absorb(state, "s1", events(msg(3), msg(4)))
    check a.established and a.fresh.len == 0
    check state.cursor == 4
    let b = absorb(state, "s1", events(msg(4), msg(5)))
    check b.fresh.len == 1 and b.fresh[0].id == 5 and not b.overflow

  test "changed session re-establishes without replay":
    var state: InboxCursor
    discard absorb(state, "s1", events(msg(9)))
    let a = absorb(state, "s2", events(msg(1), msg(2)))
    check a.established and a.fresh.len == 0 and state.cursor == 2

  test "legacy messages are ignored and gaps report overflow":
    var state: InboxCursor
    discard absorb(state, "s", events(msg(1)))
    let legacy = fromJson("""{"id":2,"text":"legacy"}""", InboxWireEntry)
    let a = absorb(state, "s", @[legacy] & events(msg(7)))
    check a.overflow and a.fresh.len == 1 and a.fresh[0].id == 7
    var empty: InboxCursor
    discard absorb(empty, "s", [])
    check absorb(empty, "s", events(msg(17))).overflow

  test "stop authority":
    let actor = "a-uuid"
    check control("Stop!") == "stop" and control("stop mining") == ""
    check mayStop(actor, msg(1, "a-uuid", "delegate"))
    check mayStop(actor, msg(1, "b-uuid", "owner"))
    check not mayStop(actor, msg(1, "b-uuid", "delegate"))
    check not mayStop(actor, msg(1, "a-uuid", "none"))
    check not msg(1, authority = "none").mayCommand

  test "craft plan refuses an invalid sibling output without spending on the others":
    let plan = craftPlan(fromJson("""{"items":[{"item":"stick","count":4},{"item":"stick","count":2},
      {"item":"minecraft:bad","count":1},{"item":"chest","count":0},{"item":"torch","count":8}]}""", DecisionArguments))
    check plan.accepted == @["stick", "torch"]
    check plan.rejected.len == 3
    check plan.lua == ""
    let valid = craftPlan(fromJson("""{"items":[{"item":"stick","count":4},{"item":"torch","count":8}]}""", DecisionArguments))
    check valid.lua == "craft(\"stick\", 4)\ncraft(\"torch\", 8)\n"
    let named = craftPlan(fromJson("""{"name":"Drop Off","items":[{"item":"crafting_table","count":1}]}""",
      DecisionArguments))
    check named.lua == "craft(\"crafting_table\", 1, \"Drop Off\")\n"

  test "old receipts round trip with exact Minecraft outcomes and omitted fields":
    let wire = """{"version":1,"id":"original","state":"done","results":[
      {"skill":"observe","ok":true,"onGround":true,"health":20,"inventoryKnown":true,
      "position":{"x":1.5,"y":65,"z":0.5},"look":{"x":1,"y":64,"z":0,"block":"grass_block"},
      "inventory":[{"item":"spruce_log","count":3,"slot":2,"custom":false}]},
      {"skill":"craft","item":"crafting_table","count":1,"destination":"Drop Off","ok":true}]}"""
    let reply = fromJson(wire, RemoteReply)
    let receipt = RemoteReceipt(reply)
    check receipt.results.get()[1].count == some(1)
    let encoded = parseJson(toJson(receipt))
    check not encoded.hasKey("reason") and not encoded["results"][1].hasKey("inventory")
    check encoded["results"][0]["health"].getFloat == 20.0
    check encoded["results"][0]["position"]["y"].getFloat == 65.0
    check fromJson(toJson(receipt), RemoteReceipt).results == receipt.results

  test "legacy wood adapter and say":
    check woodPlan(fromJson("""{"items":[{"item":"spruce_log","count":8}],"malformed":0}""",
      DecisionArguments)) == "gather_wood(\"spruce\", 8, \"wood\")"
    check woodPlan(fromJson("""{"items":[{"item":"stone","count":8}],"malformed":0}""", DecisionArguments)) == ""
    check sayPlan("hi\n\"there\"") == "say(\"hi \\\"there\\\"\")"
    check sayPlan(repeat('x', 400)).len < 220

  test "history is bounded and keyed by recipient":
    var history: seq[ConversationLine]
    for i in 1..40: remember(history, (if i mod 2 == 0: "p-uuid" else: ""), "<A> line " & $i)
    check history.len == MaxHistory
    check history[^1].recipient == "p-uuid"
    check eventHeader("s1", "42") == "s1:42"

  test "only explicit scoped memory commands route to memory":
    const uuid = "11111111-1111-1111-1111-111111111111"
    proc intent(text: string, authority = "delegate", actor = uuid): string =
      msg(1, actor, authority, text).memoryIntent
    check intent("Remember: the farm key is under the oak") == "remember"
    check intent("correct the farm key, it is under the birch") == "remember"
    check intent("update memory farm key") == "remember"
    check intent("forget the farm key") == "forget"
    check intent("recall farm") == "recall"
    check intent("What do you remember about the farm?") == "recall"
    check intent("I remember the farm was here") == ""
    check intent("please remember this") == ""
    check intent("update the farm") == ""
    check intent("remember the farm", authority = "none") == ""
    check intent("recall farm", authority = "none") == ""
    check intent("remember the farm", actor = "a-uuid") == ""
    check memoryAccess("remember") == "remember" and memoryAccess("forget") == "forget"
    check memoryAccess("recall") == ""
