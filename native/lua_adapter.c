#include "vendor/lua/lua.h"
#include "vendor/lua/lauxlib.h"
#include "vendor/lua/lualib.h"
#include "vendor/lua/lstate.h"
#include "vendor/lua/ldo.h"
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <time.h>

#define WF_MEMORY_LIMIT (16 * 1024 * 1024)
typedef struct {
  size_t used;
  int remaining;
  int budget;
  int64_t deadline;
  int64_t started;
  char error[512];
} WfLua;

static int64_t now_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

static void *allocate(void *ud, void *p, size_t old, size_t size) {
  WfLua *s = ud;
  if (!p) old = 0;
  if (!size) {
    free(p);
    s->used -= old;
    return NULL;
  }
  if (size > WF_MEMORY_LIMIT || s->used - old > WF_MEMORY_LIMIT - size)
    return NULL;
  void *next = realloc(p, size);
  if (next) s->used = s->used - old + size;
  return next;
}

static WfLua *context(lua_State *L) {
  void *ud;
  lua_getallocf(L, &ud);
  return ud;
}

lua_State *wf_lua_newstate(void) {
  WfLua *s = calloc(1, sizeof(*s));
  if (!s) return NULL;
  lua_State *L = lua_newstate(allocate, s);
  if (!L) free(s);
  return L;
}

void wf_lua_close(lua_State *L) {
  WfLua *s = context(L);
  lua_close(L);
  free(s);
}

static void deadline_check(lua_State *L, WfLua *s) {
  int64_t now = now_ns();
  if (s->budget && now >= s->deadline)
    luaL_error(L, "Lua instruction budget or deadline exceeded (deadline, %d ms)",
               (int)((now - s->started) / 1000000));
}

static void budget_hook(lua_State *L, lua_Debug *ar) {
  WfLua *s = context(L);
  if (!s->budget) return;
  s->remaining -= 1000;
  if (s->remaining <= 0)
    luaL_error(L, "Lua instruction budget or deadline exceeded (instructions)");
  deadline_check(L, s);
}

void wf_lua_budget(lua_State *L, int instructions, int milliseconds) {
  WfLua *s = context(L);
  s->budget = instructions > 0;
  s->remaining = instructions;
  s->started = now_ns();
  s->deadline = s->started + (int64_t)milliseconds * 1000000;
  lua_sethook(L, budget_hook, LUA_MASKCOUNT, 1000);
}

void wf_lua_hook_thread(lua_State *L) {
  if (lua_gethook(L) != budget_hook) lua_sethook(L, budget_hook, LUA_MASKCOUNT, 1000);
}

const char *wf_lua_error(lua_State *L) { return context(L)->error; }
void wf_lua_callback_error(lua_State *L, const char *s) {
  snprintf(context(L)->error, sizeof(context(L)->error), "%s", s);
}

typedef int (*Callback)(lua_State *, lua_CFunction);
static int callback(lua_State *L) {
  lua_CFunction fn = (lua_CFunction)lua_touserdata(L, lua_upvalueindex(1));
  Callback dispatch = (Callback)lua_touserdata(L, lua_upvalueindex(2));
  int count = dispatch(L, fn);
  if (count < 0) return luaL_error(L, "%s", context(L)->error);
  return count;
}

static int sandbox_setmetatable(lua_State *L) {
  luaL_checktype(L, 1, LUA_TTABLE);
  int type = lua_type(L, 2);
  luaL_argcheck(L, type == LUA_TNIL || type == LUA_TTABLE, 2, "nil or table expected");
  if (type == LUA_TTABLE) {
    lua_pushliteral(L, "__gc");
    lua_rawget(L, 2);
    if (!lua_isnil(L, -1)) return luaL_error(L, "Lua finalizers are disabled in the sandbox");
    lua_pop(L, 1);
  }
  if (luaL_getmetafield(L, 1, "__metatable")) return luaL_error(L, "cannot change a protected metatable");
  lua_settop(L, 2);
  lua_setmetatable(L, 1);
  return 1;
}

typedef struct {
  int op, index;
  int64_t number;
  const void *pointer;
  size_t size;
  intptr_t result;
} Operation;

static void operate(lua_State *L, void *ud) {
  Operation *a = ud;
  WfLua *s = context(L);
  deadline_check(L, s);
  switch (a->op) {
  case 0: luaL_openlibs(L); break;
  case 1: a->result = (intptr_t)lua_pushlstring(L, a->pointer, a->size); break;
  case 2: lua_createtable(L, a->index, a->number); break;
  case 3: lua_setfield(L, a->index, a->pointer); break;
  case 4: a->result = lua_getfield(L, a->index, a->pointer); break;
  case 5: lua_seti(L, a->index, a->number); break;
  case 6: lua_setglobal(L, a->pointer); break;
  case 7: a->result = lua_getglobal(L, a->pointer); break;
  case 8: a->result = lua_next(L, a->index); break;
  case 9: a->result = lua_geti(L, a->index, a->number); break;
  case 10: a->result = (intptr_t)luaL_tolstring(L, a->index, NULL); break;
  case 11:
    lua_pushlightuserdata(L, (void *)a->pointer);
    lua_pushlightuserdata(L, (void *)(intptr_t)a->number);
    lua_pushcclosure(L, callback, 2);
    break;
  case 12: lua_pushnil(L); break;
  case 13: lua_pushnumber(L, *(const double *)a->pointer); break;
  case 14: lua_pushinteger(L, a->number); break;
  case 15: lua_pushboolean(L, a->number); break;
  case 16: lua_pushvalue(L, a->index); break;
  case 17: a->result = (intptr_t)lua_tolstring(L, a->index, NULL); break;
  case 18: lua_pushcfunction(L, sandbox_setmetatable); lua_setglobal(L, "setmetatable"); break;
  case 19: {
    /* Remote plans run in a separate VM. Open only base, without protected
       calls that could catch an expired instruction budget. */
    const char *denied[] = {
      "dofile", "loadfile", "load", "collectgarbage", "print",
      "pcall", "xpcall", "getmetatable", "setmetatable", NULL
    };
    luaL_requiref(L, "_G", luaopen_base, 1);
    lua_pop(L, 1);
    for (const char **name = denied; *name; ++name) {
      lua_pushnil(L);
      lua_setglobal(L, *name);
    }
    break;
  }
  }
}

int wf_lua_op(lua_State *L, int op, int index, int64_t number,
              const void *pointer, size_t size, intptr_t *result) {
  int top = lua_gettop(L);
  Operation a = {op, index, number, pointer, size, 0};
  if (!lua_checkstack(L, 64)) {
    wf_lua_callback_error(L, "Lua stack memory limit exceeded");
    return LUA_ERRMEM;
  }
  int status = luaD_pcall(L, operate, &a, savestack(L, L->top), 0);
  if (status) {
    const char *error = lua_type(L, -1) == LUA_TSTRING ? lua_tostring(L, -1) : NULL;
    wf_lua_callback_error(L, error ? error : "Lua operation failed (memory limit or invalid value)");
    lua_settop(L, top);
  }
  *result = a.result;
  return status;
}
