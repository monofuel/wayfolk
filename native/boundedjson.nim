import std/json, jsony

proc checkJsonBounds(text: string, maxBytes, maxDepth, maxNodes: int) =
  if text.len > maxBytes:
    raise newException(ValueError, "JSON exceeds size limit")
  var depth, nodes: int
  var quoted, escaped: bool
  for ch in text:
    if quoted:
      if escaped: escaped = false
      elif ch == '\\': escaped = true
      elif ch == '"': quoted = false
    elif ch == '"': quoted = true
    elif ch in {'{', '['}:
      inc depth
      inc nodes
      if depth > maxDepth: raise newException(ValueError, "JSON exceeds depth limit")
    elif ch in {'}', ']'}: dec depth
    elif ch == ',': inc nodes
    if nodes > maxNodes: raise newException(ValueError, "JSON exceeds node limit")

proc parseBoundedJson*(text: string, maxBytes, maxDepth, maxNodes: int): JsonNode =
  checkJsonBounds(text, maxBytes, maxDepth, maxNodes)
  parseJson(text)

proc decodeBoundedJson*[T](text: string, kind: typedesc[T], maxBytes, maxDepth, maxNodes: int): T =
  ## Decode typed application messages with the same resource limits as
  ## dynamic Lua and developer payloads.
  checkJsonBounds(text, maxBytes, maxDepth, maxNodes)
  fromJson(text, kind)
