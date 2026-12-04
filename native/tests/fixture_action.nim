## Feed a controlled game action or chat receipt to an existing policy fixture.

import
  std/[json, strutils],
  jsony,
  ../[game_actions, policy]

type
  FixtureAction* = object
    folk*, key*, choice*, error*, details*: string
    payload*: ActionArguments
    generation*: int

proc fixtureArguments*(text: string): ActionArguments =
  ## Read the saved argument shape used by the gameplay fixtures.
  if text.len > 0: result = fromJson(text, ActionArguments)

proc luaLiteral(value: JsonNode): string =
  ## Encode fixture values as data for the interpreter's test entry point.
  case value.kind
  of JNull: "nil"
  of JString: value.getStr.escape()
  of JArray:
    var elements: seq[string]
    for element in value: elements.add element.luaLiteral
    "{" & elements.join(",") & "}"
  of JObject:
    var fields: seq[string]
    for key, item in value: fields.add "[" & key.escape() & "]=" & item.luaLiteral
    "{" & fields.join(",") & "}"
  else: $value

proc deliverFixtureAction*(fixture: FixtureAction) =
  ## Exercise the present game-action or reply callback with a controlled input.
  if fixture.generation != 0 and fixture.generation != policy.generation: return
  if fixture.key.startsWith("chat_route:"): return
  let turn = if fixture.key.startsWith("intent:"): "agent:" & fixture.key[7..^1] else: fixture.key
  let arguments = if fixture.details.len == 0: fromJson(toJson(fixture.payload), JsonNode)
    else: fromJson(fixture.details, JsonNode)
  if fixture.choice.len != 0:
    let result = policy.evalLua(fixture.folk,
      "on_agent_action(" & turn.escape() & "," & fixture.choice.escape() & "," & arguments.luaLiteral & ")")
    doAssert not result.startsWith("error:"), result
  let reply = if fixture.choice.len == 0 and arguments.hasKey("text"): arguments["text"].getStr else: ""
  let result = policy.evalLua(fixture.folk, "on_agent_reply(" & turn.escape() & ",{text=" & reply.escape() & "})")
  doAssert not result.startsWith("error:"), result
