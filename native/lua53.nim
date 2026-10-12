## Minimal Lua 5.3 binding. The Lua sources in vendor/lua are compiled
## straight into this library.

import std/macros

macro compileLua(): untyped =
  result = newStmtList()
  for name in ["lapi", "lauxlib", "lbaselib", "lbitlib", "lcode", "lcorolib",
      "lctype", "ldblib", "ldebug", "ldo", "ldump", "lfunc", "lgc", "linit",
      "liolib", "llex", "lmathlib", "lmem", "loadlib", "lobject", "lopcodes",
      "loslib", "lparser", "lstate", "lstring", "lstrlib", "ltable",
      "ltablib", "ltm", "lundump", "lutf8lib", "lvm", "lzio"]:
    let file = newLit("vendor/lua/" & name & ".c")
    result.add quote do:
      {.compile(`file`, "-std=gnu99 -DLUA_USE_LINUX -DLUA_COMPAT_5_2 -w").}

compileLua()

when defined(linux):
  {.passL: "-lm".}

type
  PState* = pointer
  CFunction* = proc (L: PState): cint {.cdecl.}
  Hook* = proc (L: PState, ar: pointer) {.cdecl.}
  Number* = float64
  Integer* = int64

const
  OK* = 0
  TNIL* = 0
  TBOOLEAN* = 1
  TNUMBER* = 3
  TSTRING* = 4
  TTABLE* = 5
  TFUNCTION* = 6
  MASKCOUNT* = 1 shl 3

{.push cdecl.}
proc newstate*(): PState {.importc: "luaL_newstate".}
proc openlibs*(L: PState) {.importc: "luaL_openlibs".}
proc close*(L: PState) {.importc: "lua_close".}
proc loadbufferx(L: PState, buff: cstring, size: csize_t, name, mode: cstring): cint {.importc: "luaL_loadbufferx".}
proc pcallk(L: PState, nargs, nresults, errfunc: cint, ctx: int, k: pointer): cint {.importc: "lua_pcallk".}
proc error*(L: PState): cint {.importc: "lua_error".}
proc sethook*(L: PState, fn: Hook, mask, count: cint) {.importc: "lua_sethook".}
proc gettop*(L: PState): cint {.importc: "lua_gettop".}
proc settop*(L: PState, idx: cint) {.importc: "lua_settop".}
proc luaType(L: PState, idx: cint): cint {.importc: "lua_type".}
proc pushnil*(L: PState) {.importc: "lua_pushnil".}
proc pushnumber*(L: PState, n: Number) {.importc: "lua_pushnumber".}
proc pushinteger*(L: PState, n: Integer) {.importc: "lua_pushinteger".}
proc pushlstring(L: PState, s: cstring, len: csize_t): cstring {.importc: "lua_pushlstring".}
proc pushboolean*(L: PState, b: cint) {.importc: "lua_pushboolean".}
proc pushcclosure*(L: PState, fn: CFunction, n: cint) {.importc: "lua_pushcclosure".}
proc tonumberx(L: PState, idx: cint, isnum: ptr cint): Number {.importc: "lua_tonumberx".}
proc tointegerx(L: PState, idx: cint, isnum: ptr cint): Integer {.importc: "lua_tointegerx".}
proc toboolean(L: PState, idx: cint): cint {.importc: "lua_toboolean".}
proc tolstring(L: PState, idx: cint, len: ptr csize_t): cstring {.importc: "lua_tolstring".}
proc createtable*(L: PState, narr, nrec: cint) {.importc: "lua_createtable".}
proc setfield*(L: PState, idx: cint, k: cstring) {.importc: "lua_setfield".}
proc getfield*(L: PState, idx: cint, k: cstring): cint {.importc: "lua_getfield".}
proc seti*(L: PState, idx: cint, n: Integer) {.importc: "lua_seti".}
proc setglobal*(L: PState, name: cstring) {.importc: "lua_setglobal".}
proc getglobal*(L: PState, name: cstring): cint {.importc: "lua_getglobal".}
proc next*(L: PState, idx: cint): cint {.importc: "lua_next".}
proc tothread*(L: PState, idx: cint): PState {.importc: "lua_tothread".}
proc pushvalue*(L: PState, idx: cint) {.importc: "lua_pushvalue".}
proc geti*(L: PState, idx: cint, n: Integer): cint {.importc: "lua_geti".}
proc luaLTolstring(L: PState, idx: cint, len: ptr csize_t): cstring {.importc: "luaL_tolstring".}
{.pop.}

proc pop*(L: PState, n = 1) {.inline.} =
  L.settop(cint(-n - 1))

proc kind*(L: PState, idx: cint): cint {.inline.} =
  L.luaType(idx)

proc pushstring*(L: PState, s: string) {.inline.} =
  discard L.pushlstring(s.cstring, s.len.csize_t)

proc pushcstring*(L: PState, s: cstring) {.inline.} =
  discard L.pushlstring(s, s.len.csize_t)

proc pushbool*(L: PState, b: bool) {.inline.} =
  L.pushboolean(cint(b))

proc toNumber*(L: PState, idx: cint, default = 0.0): Number =
  var ok: cint
  result = L.tonumberx(idx, ok.addr)
  if ok == 0:
    result = default

proc toInt*(L: PState, idx: cint, default = 0'i64): Integer =
  var ok: cint
  result = L.tointegerx(idx, ok.addr)
  if ok == 0:
    result = default

proc toBool*(L: PState, idx: cint): bool {.inline.} =
  L.toboolean(idx) != 0

proc toString*(L: PState, idx: cint): string =
  var len: csize_t
  let s = L.tolstring(idx, len.addr)
  if s != nil:
    result = newString(len)
    if len > 0:
      copyMem(result[0].addr, s, len)

proc load*(L: PState, code, name: string): string =
  ## Compiles and runs a chunk. Returns "" or the error message.
  if L.loadbufferx(code.cstring, code.len.csize_t, name.cstring, "t") != OK or
      L.pcallk(0, 0, 0, 0, nil) != OK:
    result = L.toString(-1)
    L.pop()

proc eval*(L: PState, code: string): string =
  ## Runs a snippet and returns its first result as text (Lua `tostring`),
  ## trying it as an expression first. Errors come back as "error: ...".
  var status = L.loadbufferx(cstring("return " & code), csize_t(code.len + 7), "eval", "t")
  if status != OK:
    L.pop()
    status = L.loadbufferx(code.cstring, code.len.csize_t, "eval", "t")
  if status == OK:
    status = L.pcallk(0, 1, 0, 0, nil)
  if status != OK:
    result = "error: " & L.toString(-1)
    L.pop()
    return
  var len: csize_t
  let s = L.luaLTolstring(-1, len.addr)
  result = newString(len)
  if len > 0:
    copyMem(result[0].addr, s, len)
  L.pop(2)

proc call*(L: PState, nargs: int): string =
  ## Calls the function below `nargs` arguments. Returns "" or the error.
  if L.pcallk(cint(nargs), 0, 0, 0, nil) != OK:
    result = L.toString(-1)
    L.pop()

proc register*(L: PState, name: string, fn: CFunction) =
  L.pushcclosure(fn, 0)
  L.setglobal(name.cstring)

proc setFn*(L: PState, name: string, fn: CFunction) =
  ## Sets t[name] = fn for the table on top of the stack.
  L.pushcclosure(fn, 0)
  L.setfield(-2, name.cstring)

proc openSandbox*(L: PState) =
  ## Standard libraries minus everything that reaches the host: files,
  ## processes, module loading, debug access and loading new code.
  L.openlibs()
  for name in ["os", "io", "package", "debug", "dofile", "loadfile", "load",
      "loadstring", "require", "collectgarbage", "print"]:
    L.pushnil()
    L.setglobal(name.cstring)
