## Typed arguments for direct LLM game actions (shared by companion, autopilot, and remote).

import
  std/[json, options, sequtils, strformat, strutils, tables, unicode],
  jsony,
  wire_fields

type
  RequestedItem* = object
    item*: string
    count*: int

  StructureSpec* = object
    shape*: string
    width*, height*, depth*: int

  PaletteEntry* = object
    symbol*, item*: string

  DesignSpec* = object
    palette*: seq[PaletteEntry]
    layers*: seq[string]

  ActionArguments* = object
    items*: seq[RequestedItem]
    malformed*: int
    name*: string
    destination*: Option[string]
    project*: Option[string]
    structure*: Option[StructureSpec]
    design*: Option[DesignSpec]
    code*: Option[string]
    building*: Option[string]
    count*: Option[int]
    x*, y*, z*: Option[int]

  GameAction* = object
    choice*: string
    arguments*: ActionArguments

  ActionReceipt* = object
    ok*: bool
    policy_reply*, error*: Option[string]
    queued_request_ids*: Option[seq[int]]
    complete*: Option[bool]

  OptionalName = distinct string

  DesignInput = object
    palette: seq[PaletteEntry]
    layers: seq[seq[string]]

  ActionInput = object
    action: string
    name: OptionalName
    destination: OptionalName
    project: OptionalName
    building: OptionalName
    code: OptionalName
    count: Option[int]
    x, y, z: Option[int]
    items: seq[RequestedItem]
    structure: Option[StructureSpec]
    design: Option[DesignInput]

const
  MaxRequestedCount* = 64
  MaxProjectLength* = 320

proc dumpHook*(wire: var string, receipt: ActionReceipt) =
  ## Omit absent fields from action receipts.
  wire.dumpPresent(receipt)

proc shortItemId*(item: string, maximum = 64): bool =
  ## Validate the short form of a Minecraft item identifier.
  item.len in 1..maximum and item.allCharsInSet({'a'..'z', '0'..'9', '_'})

proc parseHook(input: string, offset: var int, name: var OptionalName) =
  ## Decode an optional string argument cleanly.
  eatSpace(input, offset)
  if offset >= input.len or input[offset] != '"':
    raise newException(ValueError, "optional string argument must be a string")
  var text: string
  parseHook(input, offset, text)
  name = OptionalName(text)

proc renameHook(value: var ActionInput, key: var string) =
  ## Reject unknown fields instead of silently dropping them.
  if key notin ["action", "items", "name", "destination", "project", "building", "code", "count", "x", "y", "z", "structure", "design"]:
    raise newException(ValueError, "unknown action argument: " & key & " (valid fields: action, name, count, x, y, z, items, destination, project, building, structure, design)")

proc cleanJsonObjectText(raw: string): string =
  ## Strip outer markdown fences, prose wrappers, comments and trailing commas outside strings.
  var s = raw.strip()
  if s.startsWith("```"):
    let nl = s.find('\n')
    s = if nl >= 0: s[nl + 1 .. ^1] else: s[3 .. ^1]
    if s.strip().endsWith("```"):
      s = s.strip()
      s = s[0 ..< s.len - 3]
    s = s.strip()
  if not s.startsWith("{") and not s.startsWith("\""):
    let firstBrace = s.find('{')
    let lastBrace = s.rfind('}')
    if firstBrace >= 0 and lastBrace > firstBrace:
      s = s[firstBrace .. lastBrace]
  result = newStringOfCap(s.len)
  var inStr = false
  var esc = false
  var i = 0
  while i < s.len:
    let ch = s[i]
    if inStr:
      if esc:
        result.add ch
        esc = false
      elif ch == '\\':
        result.add ch
        esc = true
      elif ch == '\n':
        result.add "\\n"
      elif ch == '\t':
        result.add "\\t"
      elif ch == '\r':
        discard
      else:
        if ch == '"': inStr = false
        result.add ch
      inc i
    else:
      if ch == '"':
        inStr = true
        result.add ch
        inc i
      elif ch == '/' and i + 1 < s.len and s[i + 1] == '/':
        while i < s.len and s[i] != '\n': inc i
      elif ch == ',':
        var j = i + 1
        while j < s.len and s[j] in {' ', '\t', '\r', '\n'}: inc j
        if j < s.len and s[j] in {'}', ']'}:
          inc i
          continue
        result.add ch
        inc i
      else:
        result.add ch
        inc i

  if result.startsWith("{"):
    var depth = 0
    var sIn = false
    var sEsc = false
    for k, c in result:
      if sIn:
        if sEsc: sEsc = false
        elif c == '\\': sEsc = true
        elif c == '"': sIn = false
      else:
        if c == '"': sIn = true
        elif c == '{': inc depth
        elif c == '}':
          dec depth
          if depth == 0:
            result.setLen(k + 1)
            break

proc normalizeBuildDesignJson*(encoded: string): string =
  ## Normalize LLM build_design arguments before strict Jsony decoding:
  ## - parses stringified JSON `design` objects (common on local Qwen4),
  ## - accepts object-map `palette` (`{"W":"oak_planks"}`) or `minecraft:` item prefixes,
  ## - accepts slash-delimited string layers (`["WWW/W.W/WWW"]`) alongside nested row arrays.
  var doc: JsonNode
  var cleanedTop = false
  try:
    doc = parseJson(encoded)
  except CatchableError:
    try:
      doc = parseJson(cleanJsonObjectText(encoded))
      cleanedTop = true
    except CatchableError:
      return encoded
  if doc == nil or doc.kind != JObject:
    return encoded
  # #214: fold common LLM argument aliases into the canonical fields.
  var changed = false
  let act = doc.getOrDefault("action").getStr().strip().toLowerAscii()
  let nameMissing = not doc.hasKey("name") or
    (doc["name"].kind == JString and doc["name"].getStr().strip().len == 0)
  if act in ["place_sign", "label_chest"]:
    for alias in ["label", "text", "message"]:
      if doc.hasKey(alias) and doc[alias].kind == JString and nameMissing:
        doc["name"] = doc[alias]
        doc.delete(alias)
        changed = true
  elif act in ["place_block", "smelt_item", "craft_item", "drop_item", "use_held", "stockpile_resources"]:
    if not doc.hasKey("items"):
      for alias in ["item", "block", "resource"]:
        if doc.hasKey(alias) and doc[alias].kind == JString and nameMissing:
          doc["name"] = doc[alias]
          doc.delete(alias)
          changed = true
  # #281: flatten an array-formatted project list into one "; "-joined string.
  if doc.hasKey("project") and doc["project"].kind == JArray:
    var parts: seq[string] = @[]
    for item in doc["project"]:
      if item.kind == JString:
        let cleaned = item.getStr().strip()
        if cleaned.len > 0:
          parts.add(cleaned)
    doc["project"] = %parts.join("; ")
    changed = true
  if not doc.hasKey("design"):
    return (if changed or cleanedTop: $doc else: encoded)
  var design = doc["design"]
  if design.kind == JString:
    let raw = cleanJsonObjectText(design.getStr())
    if raw.len == 0:
      raise newException(ValueError, "design JSON string is empty; pass a design object with palette and layers.")
    try:
      design = parseJson(raw)
      if design.kind == JString:
        let inner = cleanJsonObjectText(design.getStr())
        if inner.len > 0:
          design = parseJson(inner)
    except CatchableError:
      raise newException(ValueError, "design JSON string could not be parsed; pass a valid design object with palette and layers.")
    if design.kind != JObject:
      raise newException(ValueError, "design must decode to a JSON object with palette and layers.")
    doc["design"] = design
  if design.kind == JObject:
    if design.hasKey("palette"):
      let pal = design["palette"]
      if pal.kind == JObject:
        var arr = newJArray()
        for k, v in pal.pairs:
          var item = v.getStr().strip().toLowerAscii()
          if item.startsWith("minecraft:"): item = item[10..^1]
          arr.add(%*{"symbol": k.strip(), "item": item})
        design["palette"] = arr
      elif pal.kind == JArray:
        for entry in pal:
          if entry.kind == JObject:
            if entry.hasKey("symbol") and entry["symbol"].kind == JString:
              entry["symbol"] = %entry["symbol"].getStr().strip()
            if entry.hasKey("item") and entry["item"].kind == JString:
              var item = entry["item"].getStr().strip().toLowerAscii()
              if item.startsWith("minecraft:"): item = item[10..^1]
              entry["item"] = %item
    if design.hasKey("layers") and design["layers"].kind == JArray:
      var normLayers = newJArray()
      for layer in design["layers"]:
        if layer.kind == JString:
          var rows = newJArray()
          for row in layer.getStr().split('/'):
            rows.add(%row)
          normLayers.add(rows)
        elif layer.kind == JArray:
          # #281: a 3D cell-array layer holds row arrays; join all-string rows.
          var rows = newJArray()
          for row in layer:
            if row.kind == JArray:
              var allStrings = true
              for elem in row:
                if elem.kind != JString:
                  allStrings = false
                  break
              if allStrings:
                var joined = ""
                for elem in row:
                  joined.add(elem.getStr())
                rows.add(%joined)
              else:
                rows.add(row)
            else:
              rows.add(row)
          normLayers.add(rows)
        else:
          normLayers.add(layer)
      design["layers"] = normLayers
  $doc

proc unofferedActionError(action: string, offered: OrderedTable[string, string]): string =
  ## Build a helpful error when an action is not in the offered set.
  var names: seq[string] = @[]
  for key in offered.keys:
    names.add(key)
  var hint = ""
  if action == "build_design":
    let suggestion = if "walk_to" in offered: "like walk_to" else: "from the offered list above"
    hint = " build_design is NOT available this turn (on cooldown or gated)—do NOT call build_design; pick an offered action " & suggestion & " instead."
  result = "the selected game action was not offered (" & action &
    "); choose one of: " & names.join(", ") & hint

proc validateAction*(encoded: string, offered: OrderedTable[string, string], itemSlots: int,
    idle = false): GameAction =
  ## Decode and validate a game action tool call before executing it.
  let normalized = normalizeBuildDesignJson(encoded)
  let input = fromJson(normalized, ActionInput)
  if input.action.len == 0 or input.action notin offered:
    raise newException(ValueError, unofferedActionError(input.action, offered))
  let strippedName = string(input.name).strip()
  let maxNameLen = if input.action in ["place_sign", "start_project"]: 120 else: 64
  if strippedName.len > maxNameLen:
    raise newException(ValueError, &"name exceeds {maxNameLen} characters")
  let destination = string(input.destination).strip()
  if destination.len > 160:
    raise newException(ValueError, "destination exceeds 160 characters")
  let building = string(input.building).strip().toLowerAscii()
  let code = string(input.code)
  if code.len > 16_384:
    raise newException(ValueError, "Lua code exceeds 16 KiB limit")
  if idle and input.items.len > 0:
    raise newException(ValueError, "Unsupported idle action argument: idle actions use name and count (not items).")
  if input.items.len > itemSlots:
    raise newException(ValueError, "too many requested items")
  var decodedDesign: Option[DesignSpec]
  if input.action == "build_design":
    if input.design.isNone or not strippedName.shortItemId:
      raise newException(ValueError, "supply a short lowercase design name, palette and layers")
    let design = input.design.get()
    let filteredPalette = design.palette.filterIt(not (
      it.symbol == "." and it.item.strip().toLowerAscii() in ["air", "minecraft:air", "cave_air", ""]))
    if filteredPalette.len notin 1..12 or design.layers.len notin 1..10:
      raise newException(ValueError,
        "a design needs 1 to 12 palette entries and 1 to 10 layers (got " &
        $filteredPalette.len & " palette entries and " & $design.layers.len & " layers)")
    var seen: set[char]
    for entry in filteredPalette:
      if entry.symbol.len != 1 or entry.symbol[0] notin {'A'..'Z'} or entry.symbol[0] in seen or not entry.item.shortItemId:
        var reason = ""
        if entry.symbol.len != 1:
          reason = "symbol '" & entry.symbol & "' must be exactly one character"
        elif entry.symbol[0] notin {'A'..'Z'}:
          reason = "symbol '" & entry.symbol & "' is not an uppercase letter"
        elif entry.symbol[0] in seen:
          reason = "symbol '" & entry.symbol & "' duplicates an earlier palette entry"
        else:
          reason = "item '" & entry.item & "' is not an exact short item ID"
        raise newException(ValueError,
          "palette entries need unique uppercase symbols and exact item IDs (" & reason & ")")
      seen.incl entry.symbol[0]
    var used: set[char]
    var encodedLayers: seq[string]
    for y, rows in design.layers:
      if rows.len notin 1..11:
        raise newException(ValueError, &"Layer {y + 1} needs 1 to 11 Z rows (got {rows.len}).")
      var cleanRows: seq[string]
      for z, row in rows:
        if row.len notin 1..11:
          raise newException(ValueError, &"Layer {y + 1}, row {z + 1} needs 1 to 11 characters (got {row.len}).")
        let cleanRow = row.replace(' ', '.')
        for x, symbol in cleanRow:
          if symbol notin seen + {'.'}:
            raise newException(ValueError, &"Undefined symbol '{symbol}' in layer {y + 1}, row {z + 1}, column {x + 1}. Use a declared palette symbol or '.' for air.")
          if symbol != '.': used.incl symbol
        cleanRows.add cleanRow
      encodedLayers.add cleanRows.join("/")
    if used == {}:
      raise newException(ValueError, "the design must place at least one block")
    decodedDesign = some(DesignSpec(
      palette: filteredPalette.filterIt(it.symbol[0] in used), layers: encodedLayers))
  elif input.design.isSome:
    raise newException(ValueError, "design is only supported for build_design")
  let coordinateCount = ord(input.x.isSome) + ord(input.y.isSome) + ord(input.z.isSome)
  if input.action == "build_design" and coordinateCount notin [0, 3]:
    raise newException(ValueError, "Supply all three build coordinates (lowest X, floor Y, lowest Z), or omit all three to let the builder choose.")
  var cleanCount = input.count
  if cleanCount.isSome and cleanCount.get() == 0:
    cleanCount = some(1)
  var dropItem = ""
  if input.action == "place_block":
    if coordinateCount != 3:
      raise newException(ValueError, "place_block requires exact target coordinates x, y, z.")
    var blockItem = strippedName.toLowerAscii()
    if blockItem.len == 0 and input.items.len > 0:
      blockItem = input.items[0].item.strip().toLowerAscii()
    if blockItem.startsWith("minecraft:"): blockItem = blockItem[10..^1]
    if not blockItem.shortItemId or blockItem in ["air", "cave_air", "void_air", "water", "lava",
        "bedrock", "tnt", "fire", "soul_fire", "end_crystal", "respawn_anchor"]:
      raise newException(ValueError, "place_block requires a safe placeable Minecraft block item ID in name.")
  elif input.action == "break_block":
    if coordinateCount != 3:
      raise newException(ValueError, "break_block requires exact target coordinates x, y, z.")
  elif input.action == "use_held":
    if coordinateCount != 3:
      raise newException(ValueError, "use_held requires exact target coordinates x, y, z.")
    var useItem = strippedName.toLowerAscii()
    if useItem.len == 0 and input.items.len > 0:
      useItem = input.items[0].item.strip().toLowerAscii()
    if useItem.startsWith("minecraft:"): useItem = useItem[10..^1]
    if useItem.len == 0: useItem = "hand"
    if not useItem.shortItemId or useItem in ["flint_and_steel", "lava_bucket", "fire_charge",
        "tnt", "tnt_minecart", "end_crystal", "respawn_anchor", "water_bucket",
        "powder_snow_bucket", "pufferfish_bucket", "splash_potion", "lingering_potion",
        "ender_pearl", "chorus_fruit"]:
      raise newException(ValueError, "use_held refused hazardous or invalid item; use a safe item like bone_meal or omit name to interact bare-handed.")
  elif input.action == "drop_item":
    dropItem = strippedName.toLowerAscii()
    if dropItem.len == 0 and input.items.len > 0:
      dropItem = input.items[0].item.strip().toLowerAscii()
    if dropItem.startsWith("minecraft:"): dropItem = dropItem[10..^1]
    if not dropItem.shortItemId:
      raise newException(ValueError, "drop_item requires an exact Minecraft item ID in name.")
  var cleanX = input.x
  var cleanY = input.y
  var cleanZ = input.z
  if idle:
    if coordinateCount > 0 and input.action notin ["walk_to", "build_design", "sail_boat", "place_block", "break_block", "use_held",
        "build_road", "place_sign", "build_farm", "build_building"]:
      # #287: stray x/y/z from the shared game_action schema are ignored for
      # non-coordinate idle actions instead of rejecting the whole call.
      cleanX = none(int); cleanY = none(int); cleanZ = none(int)
    if input.action == "walk_to" and coordinateCount != 3:
      raise newException(ValueError, "Walk_to needs all three coordinates of a supported foot cell.")
    if input.action == "sail_boat" and coordinateCount > 0 and (input.x.isNone or input.z.isNone):
      raise newException(ValueError, "Sail_boat needs destination X and Z.")
    if input.action == "build_road" and coordinateCount > 0 and (input.x.isNone or input.z.isNone):
      raise newException(ValueError, "Build_road needs destination X and Z.")
    let maxIdleCount = if input.action == "drop_item" and dropItem in
        ["wheat_seeds", "beetroot_seeds", "pumpkin_seeds", "melon_seeds", "rotten_flesh",
         "poisonous_potato", "spider_eye", "string"]: 64 else: 16
    if input.items.len > 0:
      raise newException(ValueError, "Unsupported idle action argument: idle actions use name and count (not items).")
    if cleanCount.get(1) notin 1..maxIdleCount:
      raise newException(ValueError, "Unsupported idle action argument: " & input.action & " count must be between 1 and " & $maxIdleCount & ".")
    if code != "" or destination != "" or input.structure.isSome:
      var badFields: seq[string]
      if code != "": badFields.add "code"
      if destination != "": badFields.add "destination"
      if input.structure.isSome: badFields.add "structure"
      raise newException(ValueError, "Unsupported idle action argument: omit " & badFields.join(", ") & " for idle actions.")
  var cleanName = strippedName
  if input.action in ["place_block", "drop_item", "use_held", "craft_item", "smelt_item", "mine_resource"]:
    cleanName = cleanName.toLowerAscii()
    if cleanName.startsWith("minecraft:"): cleanName = cleanName[10..^1]
    if input.action == "use_held" and cleanName.len == 0: cleanName = "hand"
  result = GameAction(
    choice: input.action,
    arguments: ActionArguments(
      name: cleanName,
      structure: input.structure,
      design: decodedDesign,
      count: cleanCount,
      x: cleanX, y: cleanY, z: cleanZ
    )
  )
  if destination != "": result.arguments.destination = some(destination)
  var project = strutils.strip(string(input.project))
  if idle:
    # A note is advisory. Keep the action when the model formats it as a list.
    project = project.split({'\0'..'\32'}).filterIt(it.len > 0).join(" ")
    if project.runeLen > MaxProjectLength: project = project.runeSubStr(0, MaxProjectLength)
  elif project.len > MaxProjectLength or project.contains({'\0'..'\31'}):
    raise newException(ValueError, "project must be one short line")
  if project.len > 0: result.arguments.project = some(project)
  if building != "": result.arguments.building = some(building)
  if code != "": result.arguments.code = some(code)
  for entry in input.items:
    var item = entry.item.strip().toLowerAscii()
    if item.startsWith("minecraft:"): item = item[10..^1]
    let qty = if entry.count == 0: 1 else: entry.count
    if not item.shortItemId or qty notin 1..MaxRequestedCount:
      raise newException(ValueError, "invalid item or quantity")
    result.arguments.items.add RequestedItem(item: item, count: qty)

proc validateIdleAction*(tool, encoded: string, offered: OrderedTable[string, string],
    itemSlots: int): GameAction =
  ## Normalize the blueprint tool to the same survival action as player orders.
  if tool == "build_design":
    if "build_design" notin offered:
      raise newException(ValueError, unofferedActionError("build_design", offered))
    var args: JsonNode
    try:
      args = parseJson(encoded)
    except JsonParsingError as e:
      try:
        args = parseJson(cleanJsonObjectText(encoded))
      except CatchableError:
        raise newException(ValueError, "Malformed JSON in build_design arguments (" & e.msg & "); pass a single valid JSON object with name and design { palette, layers }.")
    if args.kind != JObject:
      raise newException(ValueError, "A build_design call needs an object with a name and design.")
    args["action"] = %"build_design"
    return validateAction($args, offered, itemSlots, idle = true)
  result = validateAction(encoded, offered, itemSlots, idle = true)
  if result.choice == "build_design":
    raise newException(ValueError, "Call the separate build_design tool with name and design { palette, layers }.")

proc unofferedToolMessage*(callName: string, idle: bool,
    agentActions: OrderedTable[string, string]): string =
  ## Explain why an unoffered tool call was rejected, steering idle callers to game_action.
  if not idle:
    return "this tool was not offered"
  if callName != "build_design" and callName in agentActions:
    return &"Use game_action with {{\"action\":\"{callName}\", ...}} ({callName} is an offered action inside game_action, not a separate tool)."
  if callName == "build_design" and "build_design" notin agentActions:
    return "build_design is currently on cooldown and not offered this turn. Call game_action with one of the offered actions instead."
  "This tool was not offered. Call game_action for a skill or build_design for a new blueprint when offered."
