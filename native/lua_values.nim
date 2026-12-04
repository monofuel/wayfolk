## Dynamic values owned by Lua scripts and exchanged with the game adapters.

import
  std/[json, math, sets, tables],
  lua53

proc absIndex*(L: PState, idx: cint): cint =
  ## Resolve relative stack positions before operations push or pop values.
  if idx < 0: L.gettop() + idx + 1 else: idx

proc toJsonValue(L: PState, idx: cint, depth: int, nodes: var int,
    visiting: var HashSet[pointer]): JsonNode =
  ## Copy one dynamic Lua value while enforcing recursion, size and cycle limits.
  let idx = L.absIndex(idx)
  inc nodes
  if nodes > 4096 or depth > 16:
    raise newException(ValueError, "memory exceeds depth or node limit")
  case L.kind(idx)
  of TBOOLEAN: newJBool(L.toBool(idx))
  of TNUMBER:
    let n = L.toNumber(idx)
    if classify(n) in {fcNan, fcInf, fcNegInf}:
      raise newException(ValueError, "memory numbers must be finite")
    if n == floor(n) and abs(n) < 1e15: newJInt(n.int) else: newJFloat(n)
  of TSTRING: newJString(L.toString(idx))
  of TTABLE:
    let identity = L.toPointer(idx)
    if identity in visiting:
      raise newException(ValueError, "memory cannot contain cycles")
    visiting.incl identity
    defer: visiting.excl identity
    var arr: Table[int, JsonNode]
    var obj = newJObject()
    L.pushnil()
    while L.next(idx) != 0:
      let v = L.toJsonValue(-1, depth + 1, nodes, visiting)
      if L.kind(-2) == TNUMBER:
        let key = L.toInt(-2)
        if key notin 1'i64 .. 4096'i64:
          raise newException(ValueError, "memory array keys must be consecutive positive integers")
        arr[key.int] = v
      elif L.kind(-2) == TSTRING:
        obj[L.toString(-2)] = v
      else:
        raise newException(ValueError, "memory keys must be strings or array indices")
      L.pop()
    if obj.len == 0 and arr.len > 0:
      var j = newJArray()
      for i in 1 .. arr.len:
        if i notin arr:
          raise newException(ValueError, "memory array contains holes")
        j.add arr[i]
      j
    else:
      if arr.len > 0:
        raise newException(ValueError, "memory cannot mix array and object keys")
      obj
  of TNIL: newJNull()
  else: raise newException(ValueError, "memory contains an unsupported value")

proc toJson*(L: PState, idx: cint): JsonNode =
  ## Translate a script-defined table while restoring the Lua stack on errors.
  var nodes: int
  var visiting: HashSet[pointer]
  let top = L.gettop()
  try:
    result = L.toJsonValue(idx, 2, nodes, visiting)
  finally:
    L.settop(top)
