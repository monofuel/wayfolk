## Read and write typed values at the Lua table boundary.

import
  std/[options, tables],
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

proc pushRecord*(L: PState, value: auto) =
  ## Present typed fields through the Lua adapter without an intermediate JSON tree.
  mixin pushLuaValue
  when compiles(L.pushLuaValue(value)):
    L.pushLuaValue(value)
  elif value is string or value is enum:
    L.pushstring($value)
  elif value is bool:
    L.pushbool(value)
  elif value is SomeInteger:
    L.pushinteger(value.int64)
  elif value is SomeFloat:
    L.pushnumber(value.float64)
  elif value is Option:
    if value.isSome: L.pushRecord(value.get())
    else: L.pushnil()
  elif value is ref:
    if value == nil: L.pushnil()
    else: L.pushRecord(value[])
  elif value is seq:
    L.createtable(value.len.cint, 0)
    for index, entry in value:
      L.pushRecord(entry)
      L.seti(-2, index + 1)
  elif value is Table or value is OrderedTable:
    L.createtable(0, value.len.cint)
    for key, entry in tables.pairs(value):
      L.pushRecord(entry)
      L.setfield(-2, key.cstring)
  elif value is object:
    L.createtable(0, 0)
    for key, field in value.fieldPairs:
      when field is Option:
        if field.isSome:
          L.pushRecord(field.get())
          L.setfield(-2, key.cstring)
      else:
        L.pushRecord(field)
        L.setfield(-2, key.cstring)
