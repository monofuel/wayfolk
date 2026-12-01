import
  std/[json, strutils],
  bridge, policy

var
  worldBytes=newSeq[byte](WorldBufferSize)
  actionBytes=newSeq[byte](ActionBufferSize)
  ticks:int64
let
  world=cast[Buffer](worldBytes[0].addr)
  actions=cast[Buffer](actionBytes[0].addr)

proc step() =
  ## Advance the actual protected policy update against an owned snapshot.
  inc ticks
  world.write(HeaderTick,ticks)
  policy.tick(world,actions)

proc lua(code:string):string =
  ## Run a bounded fixture operation and retain actual callback failures.
  result=policy.evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result

proc drain() =
  ## Settle test inventory queries without creating any real-world actions.
  while pendingQueries()>0:
    let request=takeQuery()
    queryResult(request.id,request.folk,"""{"ok":true,"items":[]}""")
  step()

world.write(HeaderFolkCount,1'i32)
world.write(folkSlot(0)+FolkEntityId,7'i32)
world.write(folkSlot(0)+FolkPosY,71.0)
world.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("")
policy.addFolk("Probe",7)
step()
discard lua("update=function() end")
drain()

# A full real native query queue must not abort the rest of the update.
discard lua("survival.pending=nil; survival.nextPoll=0; memory.set('test_updates',0); for i=1,64 do query.inventory() end; update=function() survival.poll(); memory.set('test_updates',memory.get('test_updates')+1) end")
doAssert pendingQueries()==64
step()
doAssert lua("memory.get('test_updates')")=="1","queue pressure froze normal update"
doAssert pendingQueries()==64,"poll overfilled the shared query queue"
doAssert lua("survival.nextPoll>tick")=="true","failed polling has no backoff"
discard lua("update=function() end")
drain()

# Entity IDs use the full positive int32 range, independently of coordinates.
discard lua("query.attackEntity(31000000)")
doAssert pendingQueries()==1
let attack=takeQuery()
doAssert attack.kind=="attackEntity" and parseJson(attack.name)["id"].getInt==31_000_000
queryResult(attack.id,"Probe","""{"ok":false,"error":"isolated absent target"}""")
step()
for invalid in ["0","-1","1.5","2147483648"]:
  doAssert policy.evalLua("Probe","query.attackEntity(" & invalid & ")").startsWith("error:")
doAssert pendingQueries()==0

# Synthetic unit observations isolate retry selection; these are not gameplay
# evidence. The separate normal-conversation GameTests verify physical behavior.
discard lua("""
local originalRefresh,originalGoTo=survival.refresh,goTo
local view={ok=true,at=tick,health=8,maxHealth=20,food=20,hostiles={
  {id=41,type='zombie',target=me.id,distance=8,visible=false,x=8,y=71,z=0},
  {id=42,type='zombie',target=me.id,distance=9,visible=false,x=9,y=71,z=0}}}
memory.set('mode','idle'); memory.set('__job',nil)
survival.view=view
survival.refresh=function() return view end
local attempts=0
goTo=function() attempts=attempts+1; return false end
survival.guard()
assert(survival.threat(view).id==42,'blocked first mob was immediately selected again')
survival.guard()
assert(survival.threat(view)==nil,'two blocked mobs alternated past the cooldown')
assert(attempts==6,'blocked retreats did not make their bounded three alternatives')
tick=tick+200; view.at=tick
assert(survival.threat(view)==nil,'unchanged sealed targets restarted retreat after the short cooldown')
view.hostiles[1].x=12
assert(survival.threat(view).id==41,'a moved hidden target was not reconsidered')
view.hostiles[1].x=8
view.hostiles[1].visible=true; view.hostiles[1].distance=5
assert(survival.threat(view).id==41,'a newly visible target was suppressed by the hidden-target record')
view.hostiles[1].visible=false; view.hostiles[1].distance=8
view.health=7
assert(survival.threat(view).id==41,'fresh damage was ignored during backoff')
view.health=8; view.hostiles[1].visible=true; view.hostiles[1].distance=2
assert(survival.threat(view).id==41,'imminent visible melee was ignored during backoff')
view.hostiles={{id=43,type='zombie',target=me.id,distance=8,visible=false,x=8,y=71,z=0}}
attempts=0
goTo=function() attempts=attempts+1; return true end
survival.guard()
assert(attempts==1,'successful retreat kept fleeing a hidden targeting mob')
assert(survival.threat(view)==nil,'successful hidden-target retreat did not back off')
for i,mode in ipairs({'come','follow','stay'}) do
  memory.set('mode',mode)
  view.hostiles={{id=50+i,type='zombie',target=me.id,distance=8,visible=false,x=8,y=71,z=0}}
  attempts=0
  survival.guard()
  assert(attempts==1,'requested movement disabled local self-preservation: '..mode)
  assert(memory.get('mode')==mode,'self-preservation replaced the requested movement mode')
end
survival.refresh,goTo=originalRefresh,originalGoTo
survival.view=nil
""")
discard lua("""
memory.set('requests',{{id=1,kind='craft',status='blocked',outputs={
  {item='golden_carrot',count=1,delivered=0,ingredientReserve={carrot=1}},
  {item='rabbit_stew',count=1,delivered=0,ingredientReserve={carrot=2,baked_potato=1}}
}}})
assert(storage.requestedOutstanding('carrot')==0,'ingredient accounting changed ordinary output reservations')
assert(storage.requestedOutstanding('carrot',true)==3,'one output replaced another output ingredient receipt')
local r=memory.get('requests'); r[1].outputs[1].delivered=1; memory.set('requests',r)
assert(storage.requestedOutstanding('carrot',true)==2,'delivered output kept holding recipe inputs')
r=memory.get('requests'); r[1].outputs[2].unsupported='fixture unavailable recipe'; memory.set('requests',r)
assert(storage.requestedOutstanding('carrot',true)==0,'unsupported output held ingredients forever')
r=memory.get('requests'); r[1].outputs[2].unsupported=nil; r[1].status='cancelled'; memory.set('requests',r)
assert(storage.requestedOutstanding('carrot',true)==0,'cancelled work held ingredients forever')
""")
policy.shutdown()
