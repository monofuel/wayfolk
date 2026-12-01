## Contradictory casual routing must not discard an explicit memory command.
import std/strutils, bridge, policy, decide

var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step() =
  inc ticks
  w.write(HeaderTick,ticks)
  policy.tick(w,a)
proc lua(code:string):string =
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
proc hear(message:string):string =
  heard(42,"Alice",message,"11111111-1111-1111-1111-111111111111")
  step()
  result=lua("memory.get('pending_chats')[1].key")
proc casual(key:string) =
  deliverDecision(Decision(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"chat"))
  step()

w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("")
addFolk("Probe",7)
step()
discard lua("update=function() end; decide=function(k,i,o,s) lastOptions=o; return true end; reply=function(h,m,s,r,access) lastAccess=access; lastMessage=m; replies=(replies or 0)+1 end")

for command in ["[Isolated mining rehearsal] Remember that this is our mine entrance.",
    "Please note that the north workshop holds spare tools.",
    "Save the fact that our workshop is at 12 64 10."]:
  let key=hear(command)
  let before=lua("replies or 0")
  casual(key)
  doAssert lua("memory.get('pending_chats')[1].stage")=="action"
  doAssert lua("lastOptions.remember_fact~=nil and lastOptions.mine_ore==nil and lastOptions.craft_items==nil and lastOptions.build_farm==nil")=="true"
  doAssert lua("replies or 0")==before,"a casual promise escaped before memory access"
  # Use the shared normal action dispatcher; this doesn't fake a saved fact.
  deliverDecision(Decision(folk:"Probe",key:key,choice:"remember_fact"))
  step()
  doAssert lua("lastAccess")=="remember"
  doAssert lua("#(memory.get('requests') or {})")=="0"
  doAssert lua("#memory.get('pending_chats')")=="0"

for ordinary in ["Do you remember that we discussed the mine?", "I remember that old workshop.",
    "Don't remember that detail.", "She said remember that location.",
    "What does 'remember that' mean?", "The sign says \"remember that the mine is dangerous\".",
    "Commit this entrance to memory."]:
  let key=hear(ordinary)
  casual(key)
  doAssert lua("#memory.get('pending_chats')")=="0",ordinary
  doAssert lua("lastAccess")=="nil",ordinary
  doAssert lua("lastMessage")==ordinary
policy.shutdown()
