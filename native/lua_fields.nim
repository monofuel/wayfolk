## Read typed fields at an observed Lua table boundary.

import
  std/options,
  lua53

proc textField*(L: PState, idx: cint, name: cstring): string =
  ## Read a string field from a Lua observation.
  discard L.getfield(idx, name)
  if L.kind(-1) == TSTRING: result = L.toString(-1)
  L.pop()

proc optionalTextField*(L: PState, idx: cint, name: cstring): Option[string] =
  ## Distinguish an omitted note from an explicitly recorded string.
  if L.getfield(idx, name) == TSTRING: result = some(L.toString(-1))
  L.pop()

proc intField*(L: PState, idx: cint, name: cstring): Option[int] =
  ## Retain missing numeric observations as unknown.
  discard L.getfield(idx, name)
  if L.kind(-1) == TNUMBER: result = some(L.toInt(-1).int)
  L.pop()

proc numberField*(L: PState, idx: cint, name: cstring): float =
  ## Read an actor coordinate, including its fractional position.
  discard L.getfield(idx, name)
  result = L.toNumber(-1)
  L.pop()

proc boolField*(L: PState, idx: cint, name: cstring): bool =
  ## Only the actual Lua boolean true confirms a fact.
  discard L.getfield(idx, name)
  result = L.kind(-1) == TBOOLEAN and L.toBool(-1)
  L.pop()

proc provenFalse*(L: PState, idx: cint, name: cstring): bool =
  ## Treat only an explicit false as a failed observation.
  discard L.getfield(idx, name)
  result = L.kind(-1) == TBOOLEAN and not L.toBool(-1)
  L.pop()

