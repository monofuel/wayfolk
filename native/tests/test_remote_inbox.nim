import
  std/[strutils, unittest],
  jsony,
  ../[decide, remote_inbox]

proc msg(id: int64, actor = "a-uuid", authority = "owner", text = "hi", recipient = ""): InboxMessage =
  ## Construct one addressed chat event in the fixture.
  InboxMessage(id: id, sender: "Alex", actor: actor, authority: authority, text: text, recipient: recipient)

proc events(messages: varargs[InboxMessage]): seq[RawJson] =
  ## Encode inbox entries as received from the server.
  for message in messages:
    result.add RawJson(toJson(message))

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
    let a = absorb(state, "s", @[RawJson("""{"id":2,"text":"legacy"}"""), RawJson(toJson(msg(7)))])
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
