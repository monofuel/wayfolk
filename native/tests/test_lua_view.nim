## Native test verifying all Lua `me.*` combat & safety snapshot fields are exposed accurately.

import
  std/[json],
  jsony,
  ../[bridge, lua53],
  ../bot/types,
  ../observations/entities,
  ../policy/[actors, game_view, query_answers, query_answer_lua]

proc assertMeBool(L: PState, field: string, expected: bool) =
  doAssert L.getglobal("me") == TTABLE, "global 'me' must be a table"
  let k = L.getfield(-1, field.cstring)
  doAssert k == TBOOLEAN, "me." & field & " must be boolean (not nil), got type " & $k
  let actual = L.toBool(-1)
  L.pop(2)
  doAssert actual == expected, "me." & field & " expected " & $expected & " got " & $actual

proc assertMeInt(L: PState, field: string, expected: int) =
  doAssert L.getglobal("me") == TTABLE, "global 'me' must be a table"
  let k = L.getfield(-1, field.cstring)
  doAssert k == TNUMBER, "me." & field & " must be number, got type " & $k
  let actual = L.toInt(-1).int
  L.pop(2)
  doAssert actual == expected, "me." & field & " expected " & $expected & " got " & $actual

proc main() =
  var raw = newSeq[byte](WorldBufferSize)
  world = cast[Buffer](addr raw[0])
  let slot = folkSlot(0)
  world.write[:float64](slot + FolkPosX, 12.5)
  world.write[:float64](slot + FolkPosY, 64.0)
  world.write[:float64](slot + FolkPosZ, -30.5)
  world.write[:float32](slot + FolkHealth, 17.5'f32)
  world.write[:uint8](slot + FolkOnGround, 1'u8)
  world.write[:uint8](slot + FolkHorizontalCollision, 0'u8)
  # Set all combat & survival threat flags: present(1) | creeper(2) | swelling(4) | ranged(8) |
  # canSleep(16) | hasShieldOffhand(32) | shieldBlocking(64) | nonOverworld(128) = 255
  world.write[:uint8](slot + FolkThreatFlags, 255'u8)
  world.write[:float32](slot + FolkThreatDist, 4.5'f32)
  world.write[:uint8](slot + FolkThreatCount, 3'u8)
  world.write[:int32](slot + FolkContainerCount, -1'i32)

  var L = newstate()
  doAssert L != nil
  defer: L.close()
  L.openlibs()

  cur = Folk(
    name: "TestFolk",
    entityId: 42,
    slot: slot,
    memory: %*{"display_name": "Racha"},
    lastView: ActorView(
      x: 12.5, y: 64.0, z: -30.5,
      health: 17.5'f32,
      onGround: true,
      inWater: true,
      headInWater: false,
      inLava: true,
      nearLava: true,
      inFire: true,
      inPit: true,
      nearStructure: true,
      hasShieldOffhand: true,
      shieldBlocking: true,
      threatCount: 3,
      drops: @[
        DropInfo(x: 13.0, y: 64.0, z: -30.0, item: "diamond", count: 4),
        DropInfo(x: 14.0, y: 64.0, z: -29.0, item: "cobblestone", count: 12)
      ]
    )
  )

  pushWorld(L, 0, 123)

  # Verify every combat, shield, threat, safety, and salvage field on `me`.
  assertMeBool(L, "hasShieldOffhand", true)
  assertMeBool(L, "shieldBlocking", true)
  assertMeBool(L, "threatPresent", true)
  assertMeBool(L, "threatCreeper", true)
  assertMeBool(L, "threatSwelling", true)
  assertMeBool(L, "threatCreeperSwelling", true)
  assertMeBool(L, "threatRanged", true)
  assertMeInt(L, "threatCount", 3)
  assertMeBool(L, "canSleepNow", true)
  assertMeBool(L, "nonOverworld", true)
  assertMeBool(L, "nearStructure", true)
  assertMeBool(L, "inFire", true)
  assertMeBool(L, "inWater", true)
  assertMeBool(L, "headInWater", false)
  assertMeBool(L, "inLava", true)
  assertMeBool(L, "nearLava", true)
  assertMeBool(L, "inPit", true)
  assertMeBool(L, "hasValuableDrop", true)
  assertMeInt(L, "dropCount", 2)

  # Flip flags off and confirm false values propagate cleanly (never stale or nil).
  world.write[:uint8](slot + FolkThreatFlags, 0'u8)
  cur.lastView.nearStructure = false
  cur.lastView.inFire = false
  cur.lastView.inWater = false
  cur.lastView.inLava = false
  cur.lastView.inPit = false
  cur.lastView.threatCount = 0
  cur.lastView.drops = @[]
  pushWorld(L, 0, 124)

  assertMeBool(L, "hasShieldOffhand", false)
  assertMeBool(L, "shieldBlocking", false)
  assertMeBool(L, "threatPresent", false)
  assertMeBool(L, "threatCreeperSwelling", false)
  assertMeBool(L, "threatRanged", false)
  assertMeBool(L, "nearStructure", false)
  assertMeBool(L, "inFire", false)
  assertMeBool(L, "hasValuableDrop", false)
  assertMeInt(L, "dropCount", 0)

  # Verify typed SurvivalRead preserves timeOfDay, dayCount, canSleepNow, onFire, poisoned, withered into Lua on_query!
  let sampleSurvival = """{"ok":true,"health":18.0,"food":19,"onFire":true,"fireResistant":false,"poisoned":true,"withered":true,"canSleepNow":true,"isSleeping":false,"isNight":true,"timeOfDay":12050,"dayCount":3,"underRoof":true}"""
  let parsed = fromJson(sampleSurvival, SurvivalRead)
  pushWorldReply(L, WorldReply(kind: wrSurvival, survival: parsed))
  doAssert L.kind(-1) == TTABLE
  doAssert L.getfield(-1, "timeOfDay") == TNUMBER and L.toInt(-1) == 12050; L.pop()
  doAssert L.getfield(-1, "dayCount") == TNUMBER and L.toInt(-1) == 3; L.pop()
  doAssert L.getfield(-1, "canSleepNow") == TBOOLEAN and L.toBool(-1) == true; L.pop()
  doAssert L.getfield(-1, "isSleeping") == TBOOLEAN and L.toBool(-1) == false; L.pop()
  doAssert L.getfield(-1, "onFire") == TBOOLEAN and L.toBool(-1) == true; L.pop()
  doAssert L.getfield(-1, "poisoned") == TBOOLEAN and L.toBool(-1) == true; L.pop()
  doAssert L.getfield(-1, "withered") == TBOOLEAN and L.toBool(-1) == true; L.pop()
  doAssert L.getfield(-1, "underRoof") == TBOOLEAN and L.toBool(-1) == true; L.pop()
  L.pop()

  echo "PASS lua me.* and survival reply combat & safety field exposure"

main()
