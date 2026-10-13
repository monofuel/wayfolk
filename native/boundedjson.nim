import
  std/json

proc parseBoundedJson*(text: string, maxBytes, maxDepth, maxNodes: int): JsonNode =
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
  parseJson(text)
