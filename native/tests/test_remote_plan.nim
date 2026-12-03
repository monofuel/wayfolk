import std/[json, unittest]
import remoteplan

suite "Wayfolk remote Lua":
  test "functions and a loop compose validated skills":
    let plan = planRemote("""
      local function visit(x)
        walk_to(x, 64, 5)
      end
      for x = 1, 2 do visit(x) end
      gather_wood("spruce", 8, "wood")
      say("Wood delivered.")
    """)
    check plan == parseJson("""[
      {"skill":"walk_to","x":1.0,"y":64.0,"z":5.0},
      {"skill":"walk_to","x":2.0,"y":64.0,"z":5.0},
      {"skill":"gather_wood","item":"spruce_log","count":8},
      {"skill":"say","text":"Wood delivered."}
    ]""")

  test "the controller has neither host capabilities nor policy globals":
    for name in ["debug", "os", "io", "load", "loadfile", "require", "package",
        "coroutine", "pcall", "xpcall", "memory", "me", "mineAt"]:
      discard planRemote("assert(" & name & " == nil); gather_wood('oak', 1, 'wood')")

  test "budget and invalid later calls reject the whole script":
    for source in ["while true do end",
        "assert = function() end; for i=1,9 do walk_to(i,2,3) end",
        "walk_to(1,2,3); gather_wood('oak',0,'wood')",
        "gather_wood('spruce',8,'personal')",
        "walk_to(0/0,64,0)", "say('/op player')", "error({})", ""]:
      expect ValueError: discard planRemote(source)
