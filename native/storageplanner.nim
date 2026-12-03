import
  std/[json, sets, strutils],
  boundedjson

const
  SharedStorageTool* = "inspect_chests"
  FinishStorageTool* = "finish_storage_turn"
  StoragePlanInstructions* = """For a stock question, call inspect_chests with category 'all' and the requested item. Use 'pickaxes' for pickaxes of any material. Answer with the count in nearby chests, not a whole-world total. Call them chests, not shared, tracked, or registered chests. Don't recite internal storage records. For an invitation to organize our chests, inspect_chests with category 'food', item '' and include_containers true. Then call finish_storage_turn with action 'propose_food' to offer to combine matching partial food stacks. Only the tool makes the proposal confirmable. For an explicit instruction to consolidate food stacks, use that same read and finish_storage_turn with 'submit_food'. Don't submit work for a question or a broad invitation. For unrelated requests or another skill (crafting, building, assigning a chest), call finish_storage_turn with 'defer'. Never claim work was accepted or completed; the game reports what actually happens."""

proc sharedStorageDefinition*(): JsonNode =
  ## Describe the scoped read tool without accepting model-selected coordinates.
  %*{"type":"function","name":SharedStorageTool,
    "description":"Count items in ordinary chests in nearby loaded chunks without moving anything. For planning a food merge only, ask for food chest details.",
    "parameters":{"type":"object","additionalProperties":false,"properties":{
      "item":{"type":"string","description":"Exact item ID, 'pickaxes' to count all vanilla pickaxe types together, or an empty string for all items."},
      "category":{"type":"string","enum":["all","food"],"description":"Use all for any stock question, even about food. Use food only for planning a merge."},
      "include_containers":{"type":"boolean","description":"Include chest labels, allocations and free slots."}},"required":["item","category","include_containers"]}}

proc finishStorageDefinition*(): JsonNode =
  ## End the planner exchange with an explicit action; the policy retains authority.
  %*{"type":"function","name":FinishStorageTool,
    "description":"End this turn with one actionable recommendation. Call alone, after any needed reads. A proposal needs player approval; a submitted job still needs game validation.",
    "parameters":{"type":"object","additionalProperties":false,"properties":{
      "action":{"type":"string","enum":["propose_food","submit_food","defer"],
        "description":"Propose food consolidation, submit it for an explicit instruction, or defer to another existing skill."}},"required":["action"]}}

proc stockQuestionItem*(message: string): string =
  ## Unambiguous quantity questions can ask the game for that item directly.
  let text = message.toLowerAscii.strip.strip(chars = {'?'}, leading = false).strip
  const ending = " do we have"
  if not text.endsWith(ending): return
  for start in ["how much ", "how many "]:
    if text.startsWith(start) and text.len > start.len + ending.len:
      let noun = text[start.len ..< text.len - ending.len].splitWhitespace.join("_")
      if noun.len notin 1..96: return
      for c in noun:
        if c notin {'a'..'z', '0'..'9', '_'}: return
      return noun

proc stockAnswer*(receipt: JsonNode): string =
  ## Format a named stock count without a model or observation diagnostics.
  if not receipt{"ok"}.getBool: return
  let item = receipt{"item"}.getStr
  if item == "": return
  let count = receipt{"known_counts",item}
  let complete = receipt{"complete"}.getBool
  if count == nil or count.kind != JInt or (count.getInt == 0 and not complete):
    return "I couldn't get a count from the chests."
  let prefix = if complete: "We have " else: "I found "
  prefix & $count.getInt & " " & item.replace('_',' ') & "."

proc storageIdentity*(node: JsonNode): string =
  ## Only canonical UUID strings can identify a registered chest block entity.
  let id = node{"storageId"}.getStr
  if id.len != 36: return ""
  for i,c in id:
    if i in [8,13,18,23]:
      if c != '-': return ""
    elif c notin {'0'..'9','a'..'f'}: return ""
  id

proc foodLocations*(observation: JsonNode): JsonNode =
  ## Bind the offered job to locations actually observed, not model-supplied scope.
  result = newJArray()
  let containers = observation{"containers"}
  if not observation{"ok"}.getBool or containers == nil or containers.kind != JArray: return
  var seen: HashSet[string]
  for container in containers:
    if container{"storage_category"}.getStr != "food" or not container{"observed"}.getBool: continue
    # The current executor can revalidate exact slots only in a single chest.
    if container{"other_half"} != nil: continue
    let id = storageIdentity(container)
    if id == "": continue
    let position = container{"position"}
    if position == nil or position.kind != JObject: continue
    if position{"x"} == nil or position{"y"} == nil or position{"z"} == nil: continue
    if position["x"].kind != JInt or position["y"].kind != JInt or position["z"].kind != JInt: continue
    let key = $position["x"] & "," & $position["y"] & "," & $position["z"]
    if seen.containsOrIncl(key): continue
    result.add %*{"x": position["x"], "y": position["y"], "z": position["z"], "storageId": id}
    if result.len == 16: break

proc storageOutcome*(text: string, locations: JsonNode): JsonNode =
  ## Validate the final action and attach only host-generated scope.
  let answer = parseBoundedJson(text.strip, 4096, 4, 32)
  if answer.kind != JObject: raise newException(ValueError, "storage planner did not return an action")
  let action = answer{"action"}.getStr
  case action
  of "propose_food", "submit_food":
    if answer.len == 1 and locations != nil and locations.len >= 2:
      return %*{"action": action, "locations": locations}
    if answer.len != 1: raise newException(ValueError, "unexpected storage planner fields")
    %*{"action":"reply","text":"I couldn't find two food chests I could combine. No items were moved."}

  of "defer":
    if answer.len != 1: raise newException(ValueError, "unexpected storage planner fields")
    %*{"action": action}
  else:
    raise newException(ValueError, "unknown storage planner action")
