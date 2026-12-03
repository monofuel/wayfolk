import std/[json, strutils, unittest]
import ../remote_inbox

proc msg(id: int, actor = "a-uuid", authority = "owner", text = "hi", recipient = ""): JsonNode =
  %*{"id": id, "sender": "Alex", "actor": actor, "authority": authority, "text": text, "recipient": recipient}

suite "remote inbox":
  test "cold boot sets high water without replaying retained chat":
    let state = newJObject()
    let a = absorb(state, %*{"session": "s1", "messages": [msg(3), msg(4)]})
    check a.established and a.fresh.len == 0
    check state["inbox"]["cursor"].getInt == 4
    let b = absorb(state, %*{"session": "s1", "messages": [msg(4), msg(5)]})
    check b.fresh.len == 1 and b.fresh[0].id == 5 and not b.overflow

  test "changed session re-establishes without replay":
    let state = newJObject()
    discard absorb(state, %*{"session": "s1", "messages": [msg(9)]})
    let a = absorb(state, %*{"session": "s2", "messages": [msg(1), msg(2)]})
    check a.established and a.fresh.len == 0 and state["inbox"]["cursor"].getInt == 2

  test "legacy messages are ignored and gaps report overflow":
    let state = newJObject()
    discard absorb(state, %*{"session": "s", "messages": [msg(1)]})
    let a = absorb(state, %*{"session": "s", "messages": [%*{"id": 2, "text": "legacy"}, msg(7)]})
    check a.overflow and a.fresh.len == 1 and a.fresh[0].id == 7
    let empty = newJObject()
    discard absorb(empty, %*{"session": "s", "messages": []})
    check absorb(empty, %*{"session": "s", "messages": [msg(17)]}).overflow

  test "stop authority":
    let job = %*{"message": {"actor": "a-uuid"}}
    check control("Stop!") == "stop" and control("stop mining") == ""
    check mayStop(job, msg(1, "a-uuid", "delegate").toMessage)
    check mayStop(job, msg(1, "b-uuid", "owner").toMessage)
    check not mayStop(job, msg(1, "b-uuid", "delegate").toMessage)
    check not mayStop(job, msg(1, "a-uuid", "none").toMessage)
    check not msg(1, authority = "none").toMessage.mayCommand

  test "craft plan refuses an invalid sibling output without spending on the others":
    let plan = craftPlan(%*{"items": [{"item": "stick", "count": 4}, {"item": "stick", "count": 2},
      {"item": "minecraft:bad", "count": 1}, {"item": "chest", "count": 0}, {"item": "torch", "count": 8}]})
    check plan.accepted == @["stick", "torch"]
    check plan.rejected.len == 3
    check plan.lua == ""
    let valid = craftPlan(%*{"items": [{"item": "stick", "count": 4}, {"item": "torch", "count": 8}]})
    check valid.lua == "craft(\"stick\", 4)\ncraft(\"torch\", 8)\n"

  test "legacy wood adapter and say":
    check woodPlan(%*{"items": [{"item": "spruce_log", "count": 8}], "malformed": 0}) == "gather_wood(\"spruce\", 8, \"wood\")"
    check woodPlan(%*{"items": [{"item": "stone", "count": 8}], "malformed": 0}) == ""
    check sayPlan("hi\n\"there\"") == "say(\"hi \\\"there\\\"\")"
    check sayPlan(repeat('x', 400)).len < 220

  test "history is bounded and keyed by recipient":
    let state = newJObject()
    for i in 1..40: remember(state, (if i mod 2 == 0: "p-uuid" else: ""), "<A> line " & $i)
    check state["history"].len == MaxHistory
    check state["history"][^1]["recipient"].getStr == "p-uuid"
    check eventHeader("s1", "42") == "s1:42"

  test "only explicit scoped memory commands route to memory":
    const uuid = "11111111-1111-1111-1111-111111111111"
    proc intent(text: string, authority = "delegate", actor = uuid): string =
      msg(1, actor, authority, text).toMessage.memoryIntent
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
