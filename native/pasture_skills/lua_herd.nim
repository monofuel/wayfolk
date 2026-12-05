## Decode herd observations while Lua retains the actor's actual walk and gate effects.

import
  std/[options, tables],
  ../[lua53, lua_fields],
  ./herd

proc pose(L: PState, index: cint): PasturePose =
  PasturePose(x: L.numberField(index, "x"), y: L.numberField(index, "y"), z: L.numberField(index, "z"))

proc luaPastureProbe(L: PState): cint {.cdecl.} =
  L.pushRecord(pastureProbe(L.pose(1), L.toInt(2).int))
  1

proc luaPastureSurveyAligned(L: PState): cint {.cdecl.} =
  L.pushbool(pastureSurveyAligned(L.pose(1), L.pose(2), L.boolField(2, "onGround")))
  1

proc luaPastureFollowStep(L: PState): cint {.cdecl.} =
  L.pushRecord(pastureFollowStep(L.pose(1), L.pose(2), L.pose(3),
    PasturePose(x: L.toNumber(4), z: L.toNumber(5)), L.toString(6)))
  1

proc luaPastureAnimalProtected(L: PState): cint {.cdecl.} =
  L.pushbool(pastureAnimalProtected(L.boolField(1, "named"), L.boolField(1, "leashed"),
    L.boolField(1, "passenger"), L.boolField(1, "baby"), L.boolField(1, "inLove")))
  1

proc luaPastureFeed(L: PState): cint {.cdecl.} =
  L.pushstring(pastureFeed(L.toString(1)))
  1

proc luaPastureFeedReady(L: PState): cint {.cdecl.} =
  var stock: Table[string, int]
  if L.kind(1) == TTABLE:
    var index = 1
    while L.geti(1, index) == TTABLE:
      if L.provenFalse(-1, "custom"):
        let item = L.textField(-1, "item")
        stock.mgetOrPut(item, 0) += L.intField(-1, "count").get(0)
      L.pop()
      inc index
    L.pop()
  L.pushbool(pastureFeedReady(stock))
  1

proc registerPastureHerd*(L: PState) =
  L.register("nativePastureProbe", luaPastureProbe)
  L.register("nativePastureSurveyAligned", luaPastureSurveyAligned)
  L.register("nativePastureFollowStep", luaPastureFollowStep)
  L.register("nativePastureAnimalProtected", luaPastureAnimalProtected)
  L.register("nativePastureFeed", luaPastureFeed)
  L.register("nativePastureFeedReady", luaPastureFeedReady)
