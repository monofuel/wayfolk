## Minimal Lua 5.3 binding. The Lua sources in vendor/lua are compiled
## straight into this library.

import
  std/[json, macros, math]

{.compile: "lua_adapter.c".}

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
  LuaError* = object of ValueError

var callbackGuard*: proc(fn: CFunction) {.raises: [CatchableError].}

proc adapterOp(L: PState, op, index: cint, number: int64, p: pointer,
    size: csize_t, output: ptr int): cint {.cdecl, importc: "wf_lua_op".}

proc adapterError(L: PState): cstring {.cdecl, importc: "wf_lua_error".}
proc callbackError(L: PState, message: cstring) {.cdecl, importc: "wf_lua_callback_error".}
proc budget*(L: PState, instructions = 200_000, milliseconds = 50) {.cdecl, importc: "wf_lua_budget".}
proc hookThread*(L: PState) {.cdecl, importc: "wf_lua_hook_thread".}

proc operation(L: PState, op: cint, index = 0.cint, number = 0'i64,
    p: pointer = nil, size = 0.csize_t): int =
  ## Run a protected native Lua operation and propagate its failure into Nim.
  if L.adapterOp(op, index, number, p, size, result.addr) != 0:
    raise newException(LuaError, $L.adapterError())

proc dispatch(L: PState, fn: CFunction): cint {.cdecl.} =
  ## Enforce the active callback boundary and report errors through the C adapter.
  try:
    if callbackGuard != nil:
      callbackGuard(fn)
    result = fn(L)
  except Exception as e:
    L.callbackError(e.msg.cstring)
    result = -1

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

proc newstate*(): PState {.importc: "wf_lua_newstate".}
proc close*(L: PState) {.importc: "wf_lua_close".}
proc loadbufferx(L: PState, buff: cstring, size: csize_t, name, mode: cstring): cint {.importc: "luaL_loadbufferx".}
proc pcallk(L: PState, nargs, nresults, errfunc: cint, ctx: int, k: pointer): cint {.importc: "lua_pcallk".}
proc error*(L: PState): cint {.importc: "lua_error".}
proc sethook*(L: PState, fn: Hook, mask, count: cint) {.importc: "lua_sethook".}
proc gettop*(L: PState): cint {.importc: "lua_gettop".}
proc settop*(L: PState, idx: cint) {.importc: "lua_settop".}
proc luaType(L: PState, idx: cint): cint {.importc: "lua_type".}
proc luaIsInteger*(L: PState, idx: cint): cint {.importc: "lua_isinteger".}
proc rawEqual*(L: PState, first, second: cint): cint {.importc: "lua_rawequal".}
proc rawLen*(L: PState, idx: cint): csize_t {.importc: "lua_rawlen".}
  ## Return the length of a known Lua array without invoking its metamethods.
proc tonumberx(L: PState, idx: cint, isnum: ptr cint): Number {.importc: "lua_tonumberx".}
proc tointegerx(L: PState, idx: cint, isnum: ptr cint): Integer {.importc: "lua_tointegerx".}
proc toboolean(L: PState, idx: cint): cint {.importc: "lua_toboolean".}
proc tolstring(L: PState, idx: cint, len: ptr csize_t): cstring {.importc: "lua_tolstring".}
proc tothread*(L: PState, idx: cint): PState {.importc: "lua_tothread".}
proc toPointer*(L: PState, idx: cint): pointer {.importc: "lua_topointer".}
{.pop.}

proc openlibs*(L: PState) =
  ## Open the Lua libraries before applying the policy sandbox restrictions.
  discard L.operation(0)

proc openPlanBase*(L: PState) =
  ## Open the restricted standard library set for an external skill program.
  discard L.operation(19)

proc pushnil*(L: PState) =
  ## Put Lua's absent value on the top of the stack.
  discard L.operation(12)

proc pushnumber*(L: PState, n: Number) =
  ## Push a floating-point Lua number without converting it to an integer.
  discard L.operation(13, p = n.unsafeAddr)

proc pushinteger*(L: PState, n: Integer) =
  ## Push a Lua integer so exact Minecraft counts retain their type.
  discard L.operation(14, number = n)

proc pushboolean*(L: PState, b: cint) =
  ## Push a Lua boolean from the native C representation.
  discard L.operation(15, number = b)

proc pushvalue*(L: PState, idx: cint) =
  ## Duplicate the existing stack value without reading or re-encoding it.
  discard L.operation(16, idx)

proc createtable*(L: PState, narr, nrec: cint) =
  ## Allocate a Lua table with capacity hints for array and object fields.
  discard L.operation(2, narr, nrec)

proc setfield*(L: PState, idx: cint, k: cstring) =
  ## Move the value at the top of the stack into a named table field.
  discard L.operation(3, idx, p = k)

proc getfield*(L: PState, idx: cint, k: cstring): cint =
  ## Push the named field and return its Lua type, including nil for an absent field.
  L.operation(4, idx, p = k).cint

proc seti*(L: PState, idx: cint, n: Integer) =
  ## Move the value at the top of the stack into a numeric table key.
  discard L.operation(5, idx, n)

proc setglobal*(L: PState, name: cstring) =
  ## Store the top value in the sandbox's global environment.
  discard L.operation(6, p = name)

proc getglobal*(L: PState, name: cstring): cint =
  ## Push the sandbox global and return its Lua type.
  L.operation(7, p = name).cint

proc next*(L: PState, idx: cint): cint =
  ## Advance Lua table iteration using the current key at the top of the stack.
  L.operation(8, idx).cint

proc geti*(L: PState, idx: cint, n: Integer): cint =
  ## Push a numeric table entry and report its Lua type.
  L.operation(9, idx, n).cint

proc pushCallback(L: PState, fn: CFunction) =
  ## Wrap a Nim callback in the protected Lua dispatch boundary.
  discard L.operation(11, number = cast[int64](dispatch), p = cast[pointer](fn))

proc pop*(L: PState, n = 1) {.inline.} =
  ## Discard the requested number of values from the Lua stack.
  L.settop(cint(-n - 1))

proc kind*(L: PState, idx: cint): cint {.inline.} =
  ## Return the actual Lua type without coercing the stack value.
  L.luaType(idx)

proc pushstring*(L: PState, s: string) {.inline.} =
  ## Push the exact string bytes, including any internal zero bytes.
  discard L.operation(1, p = s.cstring, size = s.len.csize_t)

proc pushcstring*(L: PState, s: cstring) {.inline.} =
  ## Push text from a NUL-terminated native string buffer.
  discard L.operation(1, p = s, size = s.len.csize_t)

proc pushbool*(L: PState, b: bool) {.inline.} =
  ## Convert a Nim boolean to the expected C value before pushing it.
  L.pushboolean(cint(b))

proc pushJson*(L: PState, node: JsonNode) =
  ## Expose a dynamic JSON payload as Lua values without executing any source.
  case node.kind
  of JNull: L.pushnil()
  of JBool: L.pushbool(node.getBool)
  of JInt: L.pushinteger(node.getBiggestInt)
  of JFloat: L.pushnumber(node.getFloat)
  of JString: L.pushstring(node.getStr)
  of JArray:
    L.createtable(cint(node.len), 0)
    for i, value in node.elems:
      L.pushJson(value)
      L.seti(-2, i + 1)
  of JObject:
    L.createtable(0, cint(node.len))
    for key, value in node.pairs:
      L.pushJson(value)
      L.setfield(-2, key.cstring)

proc toNumber*(L: PState, idx: cint, default = 0.0): Number =
  ## Read a finite number, using the default only for an absent stack value.
  if L.kind(idx) <= TNIL:
    return default
  var ok: cint
  result = L.tonumberx(idx, ok.addr)
  if ok == 0 or classify(result) in {fcNan, fcInf, fcNegInf}:
    raise newException(LuaError, "expected a finite number")

proc coordinateNumber*(L: PState, idx: cint): Number =
  ## Read a finite coordinate within Minecraft's supported horizontal range.
  result = L.toNumber(idx)
  if abs(result) > 30_000_000:
    raise newException(LuaError, "number exceeds Minecraft coordinate bounds")

proc toInt*(L: PState, idx: cint, default = 0'i64): Integer =
  ## Require an exact integer in the supported coordinate range or use the absent-value default.
  if L.kind(idx) <= TNIL:
    return default
  var ok: cint
  result = L.tointegerx(idx, ok.addr)
  if ok == 0 or result notin -30_000_000'i64 .. 30_000_000'i64:
    raise newException(LuaError, "expected an integer within Minecraft coordinate bounds")

proc toWholeNumber*(L: PState, idx: cint): Integer =
  ## Read an exact required integer quantity without applying a world-coordinate range.
  if L.kind(idx) != TNUMBER: raise newException(LuaError, "expected an integer quantity")
  var ok: cint
  result = L.tointegerx(idx, ok.addr)
  if ok == 0: raise newException(LuaError, "expected an integer quantity")

proc toBool*(L: PState, idx: cint): bool {.inline.} =
  ## Apply Lua truthiness to the value at the specified stack position.
  L.toboolean(idx) != 0

proc toString*(L: PState, idx: cint, maxBytes = int.high): string =
  ## Copy at most maxBytes bytes before Lua can relocate or discard the value.
  var len: csize_t
  let s = cast[cstring](L.operation(17, idx))
  if s != nil:
    discard L.tolstring(idx, len.addr)
  if s != nil:
    let count = min(len, maxBytes.csize_t)
    result = newString(count)
    if count > 0:
      copyMem(result[0].addr, s, count)

proc compile*(L: PState, code, name: string): string =
  ## Compiles a text chunk and leaves its function on the stack without
  ## running it. Returns "" or the error message, with nothing pushed.
  if code.len > 262_144:
    return "Lua source exceeds 256 KiB limit"
  if L.loadbufferx(code.cstring, code.len.csize_t, name.cstring, "t") != OK:
    result = L.toString(-1)
    L.pop()

proc load*(L: PState, code, name: string): string =
  ## Compiles and runs a chunk. Returns "" or the error message.
  result = L.compile(code, name)
  if result == "" and L.pcallk(0, 0, 0, 0, nil) != OK:
    result = L.toString(-1)
    L.pop()

proc luaGetMetatable(L: PState, idx: cint): cint {.cdecl, importc: "lua_getmetatable".}

proc eval*(L: PState, code: string, formatTable: proc(L: PState, idx: cint): string = nil): string =
  ## Runs a snippet and returns its first result as text (using `formatTable` for
  ## plain tables without a metatable when supplied, otherwise Lua `tostring`),
  ## trying it as an expression first.
  if code.len > 262_144:
    return "error: Lua source exceeds 256 KiB limit"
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
  try:
    var useTableFormatter = false
    if L.kind(-1) == TTABLE and formatTable != nil:
      if L.luaGetMetatable(-1) != 0:
        L.pop()
      else:
        useTableFormatter = true
    if useTableFormatter:
      result = formatTable(L, -1)
      L.pop()
    else:
      discard L.operation(10, -1)
      result = L.toString(-1)
      L.pop(2)
  except CatchableError as e:
    result = "error: " & e.msg
    L.pop()

proc call*(L: PState, nargs: int, nresults = 0, maxError = int.high): string =
  ## Calls the function below `nargs` arguments. Returns "" or the error.
  if L.pcallk(cint(nargs), cint(nresults), 0, 0, nil) != OK:
    result = L.toString(-1, maxError)
    if result == "": result = "Lua execution failed"
    L.pop()

proc register*(L: PState, name: string, fn: CFunction) =
  ## Expose a protected Nim callback as a named sandbox global.
  L.pushCallback(fn)
  L.setglobal(name.cstring)

proc setFn*(L: PState, name: string, fn: CFunction) =
  ## Sets t[name] = fn for the table on top of the stack.
  L.pushCallback(fn)
  L.setfield(-2, name.cstring)

proc openSandbox*(L: PState) =
  ## Standard libraries minus everything that reaches the host: files,
  ## processes, module loading, debug access and loading new code.
  L.openlibs()
  discard L.operation(18)
  for name in ["os", "io", "package", "debug", "dofile", "loadfile", "load",
      "loadstring", "require", "collectgarbage", "print"]:
    L.pushnil()
    L.setglobal(name.cstring)
