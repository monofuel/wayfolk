## Normal heard -> route -> action validation preserves named-site references
## and retries contradictory arguments without making the human repeat a task.
import std/strutils, bridge, policy, fixture_action
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  w.write(HeaderTick,ticks)
  policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
proc hear(message:string):string =
  ## Deliver an addressed player message and return the resulting pending conversation key.
  heard(42,"Alice",message,"11111111-1111-1111-1111-111111111111")
  step()
  result=lua("local c=memory.get('pending_chats');return c[#c].key")
  deliverFixtureAction(FixtureAction(folk:"Probe",key:result.replace("intent:","chat_route:"),choice:"task"))
  step()
proc act(key,choice,details:string) =
  ## Inject only the selected model action and let the policy validate the actual site.
  deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:choice,payload:fixtureArguments(details)))
  step()

w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,71.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
w.write(HeaderPlayerCount,1'i32)
w.write(playerSlot(0)+PlayerEntityId,42'i32)
w.write(playerSlot(0)+PlayerPosX,11.5)
w.write(playerSlot(0)+PlayerPosY,69.0)
w.write(playerSlot(0)+PlayerPosZ,13.5)
setNames(1,"minecraft:air\nminecraft:raw_iron\nminecraft:chest\nminecraft:oak_planks")
policy.start("")
addFolk("Probe",7)
step()
discard lua("""
update=function() end; decide=function() return true end
say=function(t) lastSpeech=t end
recallLocation=function(q)
 if q=='mine entrance' then return {key='mine_entrance_location',x=-37.86,y=69,z=9.59} end
 if q=='workshop' then return {key='workshop',x=1,y=71,z=10} end
 return nil,'unknown'
end
""")

let mine=hear("Please mine four raw iron at our remembered mine entrance.")
act(mine,"mine_ore","""{"items":[{"item":"raw_iron","count":4}],"name":"1,71,10"}""")
doAssert lua("#(memory.get('requests') or {})")=="0"
doAssert lua("#(memory.get('clarifications') or {})")=="0","fabricated name was incorrectly made into a human question"
doAssert lua("memory.get('pending_chats')[1].key")==mine
# A real remembered but unmentioned building is also an invalid substitution.
act(mine,"mine_ore","""{"items":[{"item":"raw_iron","count":4}],"name":"workshop"}""")
doAssert lua("#(memory.get('requests') or {})")=="0"
act(mine,"mine_ore","""{"items":[{"item":"raw_iron","count":4}],"name":"mine entrance"}""")
doAssert lua("local r=memory.get('requests');return #r==1 and r[1].kind=='mine_ore' and r[1].count==4 and r[1].target.x==-37.86 and r[1].source.key=='"&mine&"'")=="true"

# Busy follow-up keeps the earlier queued work and the HERE observation even
# after the speaker walks away; unrelated model name fields cannot relocate it.
let here=hear("Please build a storage building here.")
w.write(playerSlot(0)+PlayerPosX,99.0)
act(here,"build_storage","""{"items":[],"name":"1,71,10"}""")
doAssert lua("local r=memory.get('requests');return #r==2 and r[2].kind=='storage_building' and r[2].target.x==11.5 and r[1].count==4")=="true"
let coordinates=hear("Build a house at 5,69,8.")
act(coordinates,"build_house","""{"items":[],"name":"unmentioned coordinate label"}""")
doAssert lua("local r=memory.get('requests');return #r==3 and r[3].target.x==5 and r[3].target.y==69 and r[3].target.z==8")=="true"

# A genuinely named unknown place asks for clarification. The next answer
# continues that request once; an invalid argument must retain both messages.
let unknown=hear("Mine four raw iron at the east adit.")
act(unknown,"mine_ore","""{"items":[{"item":"raw_iron","count":4}],"name":"east adit"}""")
doAssert lua("#memory.get('requests')")=="3"
doAssert lua("memory.get('clarifications')[1].key")==unknown
let followup=hear("Use the remembered mine entrance for that same request.")
act(followup,"mine_ore","""{"items":[{"item":"raw_iron","count":4}],"name":"1,71,10"}""")
doAssert lua("memory.get('pending_chats')[1].followUp.key")==unknown
doAssert lua("#memory.get('requests')")=="3"
act(followup,"mine_ore","""{"items":[{"item":"raw_iron","count":4}],"name":"mine entrance"}""")
doAssert lua("local r=memory.get('requests');return #r==4 and r[4].target.x==-37.86 and r[4].source.continues.key=='"&unknown&"' and r[4].count==4")=="true"
doAssert lua("#memory.get('pending_chats')")=="0"

# Fractional coordinates followed by ordinary sentence punctuation are a
# target, not a remembered-place name. Preserve full precision and variations.
let decimal=hear("The taught mine entrance is at -37.860667414165 69 9.5985907756771. Please mine the original four raw iron there.")
act(decimal,"mine_ore","""{"items":[{"item":"raw_iron","count":4}],"name":"-37.860667414165 69 9.5985907756771"}""")
doAssert lua("local r=memory.get('requests')[5];return r and r.target.x==-37.860667414165 and r.target.z==9.5985907756771 and r.locationSource=='explicit coordinates'")=="true"
let parenthesized=hear("Mine four raw iron at (-4.5,69,8.25).")
act(parenthesized,"mine_ore","""{"items":[{"item":"raw_iron","count":4}],"name":"unused label"}""")
doAssert lua("local r=memory.get('requests')[6];return r and r.target.x==-4.5 and r.target.z==8.25")=="true"
let labeled=hear("Mine four raw iron at X=-4.5 Y=69 Z=8.25.")
act(labeled,"mine_ore","""{"items":[{"item":"raw_iron","count":4}],"name":"unused label"}""")
doAssert lua("local r=memory.get('requests')[7];return r and r.target.x==-4.5 and r.target.z==8.25")=="true"

# Malformed/partial numbers must stay errors. Mining cannot ignore them and
# fall back to the otherwise known default mine entrance.
for invalid in ["Mine four raw iron at 1e999 69 8.25.",
    "Mine four raw iron at X=1e999 Y=69 Z=8.25.",
    "Mine four raw iron at -4.5 69 8.25.6.",
    "Mine four raw iron at -4.5 999 8.25."]:
  let key=hear(invalid)
  doAssert lua("memory.get('pending_chats')[1].targetError~=nil")=="true",invalid
  act(key,"mine_ore","""{"items":[{"item":"raw_iron","count":4}],"name":""}""")
  doAssert lua("#memory.get('requests')")=="7",invalid
  doAssert lua("local c=memory.get('clarifications');return c[#c].question:lower():find('coordinate',1,true)~=nil")=="true",invalid
policy.shutdown()
