## Route/action events exercise the ordinary compatibility validator and
## resulting private accepted requests. No real model or physical claims.
import std/[json, os, strutils], bridge, policy, fixture_action

const Actor = "11111111-1111-1111-1111-111111111111"
var wb = newSeq[byte](WorldBufferSize)
var ab = newSeq[byte](ActionBufferSize)
let w = cast[Buffer](wb[0].addr)
let a = cast[Buffer](ab[0].addr)
var ticks: int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  w.write(HeaderTick, ticks)
  policy.tick(w, a)
proc lua(code: string): string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result = evalLua("Probe", code)
  doAssert not result.startsWith("error:"), result
proc request(text, choice, details: string, contradictory = false): string =
  ## Reset the fixture queue and capture the resource request using its supplied location.
  discard lua("memory.set('pending_chats',nil);memory.set('requests',nil);memory.set('clarifications',nil)")
  heardPrivate("Probe", 42, "Alice", text, Actor)
  step()
  result = lua("return memory.get('pending_chats')[1].key")
  deliverFixtureAction(FixtureAction(folk:"Probe",key:result.replace("intent:","chat_route:"),choice:"task"))
  step()
  if not contradictory:
    doAssert lua("return offered['" & choice & "']~=nil") == "true", "supported action not offered: " & text
  else:
    doAssert lua("return offered.smelt_iron==nil") == "true", "actual extraction incorrectly offered supplied smelting: " & text
  deliverFixtureAction(FixtureAction(folk:"Probe",key:result,choice:choice,payload:fixtureArguments(details)))
  step()

w.write(HeaderFolkCount, 1'i32)
w.write(folkSlot(0)+FolkEntityId, 7'i32)
w.write(folkSlot(0)+FolkPosY, 64.0)
w.write(folkSlot(0)+FolkOnGround, 1'u8)
w.write(HeaderPlayerCount, 1'i32)
w.write(playerSlot(0)+PlayerEntityId, 42'i32)
w.write(playerSlot(0)+PlayerPosY, 64.0)
setNames(1,"minecraft:air\nminecraft:chest\nminecraft:torch\nminecraft:stone_pickaxe\nminecraft:raw_iron\nminecraft:iron_ingot\nminecraft:iron_pickaxe")
policy.start(if paramCount()>0: paramStr(1) else: "")
let group=if paramCount()>1: paramStr(2) else: "all"
doAssert group in ["all","purpose","clause"]
addFolk("Probe",7)
step()
discard lua("update=function() end;say=function() end;decide=function(k,i,options) offered=options;return true end")
if group in ["all","purpose"]:
 for (text, count, kit) in [
    ("[Isolated mine-return rehearsal] Please craft one chest and put it in shared storage.",1,false),
    ("Please craft a mining kit: one chest and four torches.",1,true),
    ("Make a chest for mining supplies.",1,false),
    ("Craft two chests for our iron mine.",2,false),
    ("Build a chest for digging supplies.",1,false),
    ("For mining supplies, please craft one chest.",1,false),
    ("Mining supplies: craft one chest.",1,false),
    ("For gathering ores, craft two chests.",2,false)]:
  var outputs = %*[{"item":"chest","count":count}]
  if kit: outputs.add %*{"item":"torch","count":4}
  let key=request(text,"craft_items",$(%*{"items":outputs,"name":""}))
  doAssert lua("local r=memory.get('requests') or {};return #r==1 and r[1].kind=='craft' and r[1].outputs[1].item=='chest' and r[1].outputs[1].count==" & $count & " and r[1].recipient=='" & Actor & "' and r[1].source.key=='" & key & "'") == "true", "craft context was substituted/rejected: " & text
  if kit: doAssert lua("local o=memory.get('requests')[1].outputs;return #o==2 and o[2].item=='torch' and o[2].count==4") == "true"
 for text in ["Smelt our stored raw iron for mining supplies.","Please smelt the ore from the old iron mine."]:
  discard request(text,"smelt_iron","""{"items":[],"name":""}""")
  doAssert lua("local r=memory.get('requests') or {};return #r==1 and r[1].kind=='smelt_iron'") == "true", text
 for text in ["would you kindly craft me an iron pickaxe? mine is almost used up",
    "Make one iron pickaxe; mine needs replacing.","Craft an iron pickaxe, mine's worn out."]:
  let key=request(text,"craft_items","""{"items":[{"item":"iron_pickaxe","count":1}],"name":""}""")
  doAssert lua("local r=memory.get('requests') or {};return #r==1 and r[1].kind=='craft' and r[1].outputs[1].item=='iron_pickaxe' and r[1].outputs[1].count==1 and r[1].source.key=='" & key & "' and r[1].recipient=='" & Actor & "'")=="true", "possessive mine rejected crafting: " & text
if group in ["all","clause"]:
 for text in ["Please mine iron and store it.","Dig iron ore so I can craft tools.",
    "Start mining iron then craft a chest.","Make a chest and mine iron.","At the furnace, mine iron.",
    "Make a chest and then please mine iron.","Make a chest, then go mining.",
    "Craft a chest; please gather iron ore."]:
  discard request(text,"smelt_iron","""{"items":[],"name":""}""", contradictory=true)
  doAssert lua("return #(memory.get('requests') or {})==0") == "true", "actual extraction became supplied smelting: " & text
  doAssert lua("local c=memory.get('pending_chats')[1];return c and c.validationError~=nil") == "true", text
 discard request("Please mine iron at the mine entrance.","craft_items","""{"items":[{"item":"chest","count":1}],"name":""}""", contradictory=true)
 doAssert lua("return #(memory.get('requests') or {})==0") == "true", "actual mining became unrelated crafting"
if group=="all":
 # A rejected typed answer is still the SAME unaccepted private input, not
 # permission to invent outputs or silently substitute a supplied smelt job.
 discard lua("recallLocation=function(query,actor,private) if query=='mine entrance' and actor=='" & Actor & "' and private then return {x=2.5,y=64,z=8.5} end end")
 let key=request("Mine four raw iron at the mine entrance and put what you collect in shared storage.","mine_ore","""{"items":[],"name":"mine entrance"}""")
 doAssert lua("#(memory.get('requests') or {})==0 and memory.get('pending_chats')[1].invalidAnswers==1")=="true"
 discard lua("memory.set('requests',{{id=9000,kind='craft',status='done',recipient='private-other',outputs={{item='torch',count=4,delivered=4}}}})")
 deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"mine_ore",payload:fixtureArguments("""{"items":[{"item":"raw_iron","count":4}],"name":"mine entrance"}""")))
 step()
 doAssert lua("local a=memory.get('requests');local r=a[2];return #a==2 and a[1].id==9000 and a[1].recipient=='private-other' and a[1].outputs[1].delivered==4 and r and r.kind=='mine_ore' and r.item=='raw_iron' and r.count==4 and r.target.x==2.5 and r.target.y==64 and r.target.z==8.5 and r.recipient=='" & Actor & "' and r.source.key=='" & key & "' and #(memory.get('pending_chats') or {})==0")=="true","typed repair lost the original quantity, private input, location or other receipt"
echo "Normal private decision dispatch preserves crafting purposes/compound labels and rejects mine-to-smelt substitution."
const OldRejection="the human asked to mine or dig resources from the world; smelt_iron only processes raw iron already supplied and crafting does not mine ore. If no offered action mines it, use unsupported_request"
discard lua("memory.set('mode','stay');memory.set('job',nil);memory.set('requests',{{id=777,kind='craft',status='done',outputs={{item='chest',count=1,delivered=1}}}})")
discard lua("memory.set('pending_chats',{{key='intent:262',messageKey='original-message',text='would you kindly craft me an iron pickaxe? mine is almost used up',sender='Alice',actor='"&Actor&"',recipient='"&Actor&"',stage='action',suspended=true,invalidAnswers=3,failureNotice=true,waitingNotice=true,at=1,receivedAt=1,validationError="&OldRejection.escape&"},{key='intent:240',text='old unresolved request',sender='Alice',actor='"&Actor&"',recipient='"&Actor&"',stage='action',suspended=true,invalidAnswers=3,failureNotice=true,at=1,validationError='missing typed items'}})")
doAssert setPolicy("Probe",readFile("native/lua/policy.lua") & "\ndecide=function(k) resumed_key=k;return true end\nsay=function() end\n")==""
step()
doAssert lua("local c=memory.get('pending_chats');return c[1].key=='intent:262' and c[1].messageKey=='original-message' and c[1].actor=='"&Actor&"' and not c[1].suspended and c[2].key=='intent:240' and c[2].suspended and c[2].invalidAnswers==3 and resumed_key=='intent:262' and memory.get('requests')[1].id==777 and memory.get('requests')[1].outputs[1].delivered==1")=="true", "validator repair changed unrelated inputs or replayed accepted work"
policy.shutdown()
