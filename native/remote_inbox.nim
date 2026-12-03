## Pure inbox, authority and capability rules for the persistent remote
## controller. No IO: every proc takes and returns JSON state so the serve loop
## can persist it atomically before acting.
import std/[json, strutils, sets]

const
  MaxHistory* = 32          ## bounded conversation lines kept off-server
  MaxLine* = 256
  MaxSay* = 200
  MaxCraftOutputs* = 4
  MaxCraftCount* = 64
  Authorities* = ["unowned", "owner", "delegate", "none"]
  ControlWords = ["stop", "stay", "cancel"]
  WoodLogs* = ["oak_log", "spruce_log", "birch_log", "jungle_log", "acacia_log",
    "dark_oak_log", "mangrove_log", "cherry_log"]

type
  InboxMessage* = object
    id*: int64
    sender*, actor*, authority*, text*, recipient*, session*: string

  Absorbed* = object
    fresh*: seq[InboxMessage]
    established*: bool   ## this GET only set the high water mark
    overflow*: bool      ## messages after the cursor were lost by the server

proc structured*(node: JsonNode): bool =
  ## New-format messages carry a positive id, actor UUID and known authority.
  node.kind == JObject and node{"id"}.getBiggestInt(0) > 0 and
    node{"actor"}.getStr != "" and node{"authority"}.getStr in Authorities and
    node.hasKey("text") and node["text"].kind == JString and node.hasKey("sender") and node["sender"].kind == JString

proc toMessage*(node: JsonNode): InboxMessage =
  InboxMessage(id: node["id"].getBiggestInt, sender: node["sender"].getStr,
    actor: node["actor"].getStr, authority: node["authority"].getStr,
    text: node["text"].getStr, recipient: node{"recipient"}.getStr, session: node{"session"}.getStr)

proc `%`*(m: InboxMessage): JsonNode =
  %*{"id": m.id, "sender": m.sender, "actor": m.actor, "authority": m.authority,
    "text": m.text, "recipient": m.recipient, "session": m.session}

proc absorb*(state, view: JsonNode): Absorbed =
  ## Advance the durable cursor from one GET. A cold boot or a changed server
  ## session without a cursor for it never replays retained older chat.
  ## Legacy (unstructured) messages are ignored.
  let session = view{"session"}.getStr
  if not state.hasKey("inbox") or state["inbox"].kind != JObject:
    state["inbox"] = %*{"session": "", "cursor": 0, "established": false}
  let inbox = state["inbox"]
  var highest = 0'i64
  var lowest = int64.high
  var messages: seq[InboxMessage]
  if view.hasKey("messages") and view["messages"].kind == JArray:
    for node in view["messages"]:
      if node.structured:
        var m = node.toMessage
        m.session = session
        messages.add m
        highest = max(highest, m.id)
        lowest = min(lowest, m.id)
  if inbox["session"].getStr != session or not inbox["established"].getBool:
    inbox["session"] = %session
    inbox["cursor"] = %highest
    inbox["established"] = %true
    result.established = true
    return
  let cursor = inbox["cursor"].getBiggestInt
  if messages.len > 0 and lowest > cursor + 1: result.overflow = true
  for m in messages:
    if m.id > cursor: result.fresh.add m
  if highest > cursor: inbox["cursor"] = %highest

proc control*(text: string): string =
  ## Exact stop/stay/cancel request, else "".
  let word = text.strip.toLowerAscii.strip(chars = {'!', '.', ' '})
  if word in ControlWords: word else: ""

proc mayStop*(job: JsonNode, m: InboxMessage): bool =
  ## Only the job's own actor or the current owner may stop it.
  m.authority != "none" and not job.isNil and job.kind == JObject and
    (m.actor == job{"message"}{"actor"}.getStr or m.authority == "owner")

proc mayCommand*(m: InboxMessage): bool =
  ## Authority to start new physical work.
  m.authority in ["unowned", "owner", "delegate"]

proc conversation*(state: JsonNode, recipient: string): seq[string] =
  for entry in state["history"]:
    if entry{"recipient"}.getStr == recipient: result.add entry["line"].getStr

proc remember*(state: JsonNode, recipient, line: string) =
  ## Bounded history keyed by recipient (empty = public) so private lines are
  ## never mixed into public context.
  if not state.hasKey("history"): state["history"] = newJArray()
  state["history"].add %*{"recipient": recipient, "line": line[0 ..< min(line.len, MaxLine)]}
  while state["history"].len > MaxHistory: state["history"].elems.delete(0)

proc ordinaryItem*(item: string): bool =
  item.len in 1..64 and item.allCharsInSet({'a'..'z', '0'..'9', '_'}) and
    not item.startsWith('_') and not item.endsWith('_')

proc itemPlan(details: JsonNode, skill: string): tuple[lua: string, accepted, rejected: seq[string]] =
  ## Do not submit a subset when any requested output is invalid.
  var seen: HashSet[string]
  if details{"malformed"}.getInt != 0 or details{"items"}.isNil or details["items"].kind != JArray: return
  for entry in details["items"]:
    let item = entry{"item"}.getStr.toLowerAscii
    let count = entry{"count"}.getInt
    if not item.ordinaryItem or count notin 1..MaxCraftCount or item in seen or
        result.accepted.len >= MaxCraftOutputs:
      result.rejected.add item
      continue
    seen.incl item
    result.accepted.add item
    result.lua.add skill & "(" & $(%item) & ", " & $count & ")\n"
  if result.rejected.len > 0:
    result.lua = ""

proc craftPlan*(details: JsonNode): tuple[lua: string, accepted, rejected: seq[string]] =
  itemPlan(details, "craft")

proc minePlan*(details: JsonNode): string =
  if details{"name"}.getStr != "": return ""
  itemPlan(details, "mine").lua

proc structurePlan*(details: JsonNode): string =
  let spec = details{"structure"}
  let shape = spec{"shape"}.getStr
  let items = details{"items"}
  if shape notin ["pyramid", "wall", "platform"] or items.isNil or items.kind != JArray or
      items.len != 1 or details{"malformed"}.getInt != 0 or details{"name"}.getStr != "":
    return ""
  let material = items[0]{"item"}.getStr
  let width = spec{"width"}.getInt
  let height = spec{"height"}.getInt
  let depth = spec{"depth"}.getInt
  if not material.ordinaryItem or width notin 1..9 or height notin 1..5 or depth notin 1..9: return ""
  "build_structure(" & $(%shape) & ", " & $width & ", " & $height & ", " & $depth & ", " & $(%material) & ")"

proc woodPlan*(details: JsonNode): string =
  ## Legacy exact wood adapter.
  if details{"items"}.isNil or details["items"].kind != JArray or details["items"].len != 1 or details{"malformed"}.getInt != 0:
    return ""
  let item = details["items"][0]{"item"}.getStr
  let count = details["items"][0]{"count"}.getInt
  if item notin WoodLogs or count notin 1..MaxCraftCount: return ""
  "gather_wood(" & $(%item[0..^5]) & ", " & $count & ", \"wood\")"

proc sayPlan*(text: string): string =
  ## Quote one short Minecraft chat line. The server chooses the route.
  var line = text.replace('\n', ' ').replace('\r', ' ').strip
  if line.find({'\x00'..'\x1f', '\x7f'}) >= 0 or line.startsWith("/"): return ""
  if line.len > MaxSay: line = line[0 ..< MaxSay]
  if line == "": return ""
  "say(" & $(%line) & ")"

proc memoryIntent*(m: InboxMessage): string =
  ## Explicit memory command from the message's leading verb: "remember"
  ## (also correct/update), "forget" or "recall"; else "". Mutation needs
  ## command authority; ordinary chat never reaches a memory write.
  let words = m.text.strip.toLowerAscii.split({' ', ',', ':', '!', '.', '?'})
  if words.len == 0 or m.authority == "none" or m.actor.len != 36: return ""
  let lead = words[0]
  let mutation = lead in ["remember", "correct", "forget"] or
    (lead == "update" and words.len > 1 and words[1] in ["memory", "your"])
  if mutation and not m.mayCommand: return ""
  if lead in ["remember", "correct", "update"] and mutation: return "remember"
  if lead == "forget": return "forget"
  if lead == "recall" or (words.len > 3 and words[0..2] == @["what", "do", "you"] and words[3] == "remember"):
    return "recall"
  ""

proc memoryAccess*(intent: string): string =
  ## The single mutation exposed to the model for an explicit intent.
  if intent in ["remember", "forget"]: intent else: ""

proc eventHeader*(session, id: string): string = session & ":" & id
