## Ordinary private route: a communal survey anchor is not a guessed named site.
import std/[os, strutils], bridge, policy, fixture_action
var wb = newSeq[byte](WorldBufferSize)
var ab = newSeq[byte](ActionBufferSize)
let w = cast[Buffer](wb[0].addr)
let a = cast[Buffer](ab[0].addr)
var ticks: int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks; w.write(HeaderTick, ticks); policy.tick(w, a)
proc lua(code: string): string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result = evalLua("Probe", code)
  doAssert not result.startsWith("error:"), result
proc runCase(name, text, target, setup: string, accepted = true, exact = false) =
  ## Check a pasture destination against the chosen observed location case.
  policy.start(""); addFolk("Probe", 7); step()
  discard lua("decide=function() return true end; say=function(s) memory.set('speech',s) end; survival.poll=function() end; " &
    "recallLocation=function() return nil,'unknown' end; memory.set('house',{x0=4,x1=10,z0=-2,z1=4,floorY=63}); " &
    "pasture.plan=function() return false,'test site survey reached' end; " &
    "memory.set('unrelated',{id=34,retryClock=999999,raw=2}); " & setup)
  heardPrivate("Probe",42,"Alice",text,"11111111-1111-1111-1111-111111111111")
  step()
  let key=lua("local c=memory.get('pending_chats'); return c[#c].key")
  deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task")); step()
  deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"build_pasture",payload:fixtureArguments("{\"items\":[],\"name\":\"" & name & "\"}"))); step()
  for i in 0..<12: step()
  if accepted:
    doAssert lua("local r=(memory.get('requests') or {})[1]; return r~=nil and r.kind=='pasture' and " &
      "r.status=='blocked' and r.error=='test site survey reached' and r.recipient=='11111111-1111-1111-1111-111111111111' and " &
      "r.actor=='11111111-1111-1111-1111-111111111111' and r.source.key=='" & key & "' and " &
      "r.target.x==" & target.split(',')[0] & " and r.target.y==" & target.split(',')[1] &
      " and r.target.z==" & target.split(',')[2] & " and r.exact==" & $exact) == "true", name
  else:
    doAssert lua("return #(memory.get('requests') or {})==0 and #(memory.get('clarifications') or {})==1") == "true", name
  doAssert lua("local r=memory.get('unrelated'); return r.id==34 and r.retryClock==999999 and r.raw==2 and memory.get('__transfer')==nil") == "true"
  policy.shutdown()
  echo "PASS pasture location ", name, " accepted=", accepted, " exact=", exact
w.write(HeaderFolkCount,1'i32); w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0); w.write(folkSlot(0)+FolkOnGround,1'u8)
runCase("near our base", "Please build a pasture near our base for cows, sheep and chickens.", "7,64,1", "")
if paramCount()==0 or paramStr(1)!="baseline":
  for name in ["around the shared village", "beside our home", "at the communal settlement", "base"]:
    runCase(name, "Build a pasture " & name & " for cows, sheep and chickens.", "7,64,1", "")
  runCase("summer meadow", "Build a pasture near summer meadow.", "", "", false)
  runCase("Alice's base", "Build a pasture near Alice's base.", "", "", false)
  runCase("old base", "Build a pasture near the old base.", "", "", false)
  runCase("near our base", "Build a pasture near our base.", "", "memory.set('house',nil)", false)
  runCase("near our base", "Build a pasture near our base.", "", "recallLocation=function() return nil,'ambiguous' end", false)
  runCase("near our base", "Build a pasture near our base.", "", "recallLocation=function() return nil,'unavailable' end", false)
  runCase("near our base", "Build a pasture near our base.", "20,65,30", "recallLocation=function() return {x=20,y=65,z=30,key='taught_base'} end")
  runCase("near our base", "Build a pasture at 8, 64, 10 near our base.", "8,64,10", "", true, true)
