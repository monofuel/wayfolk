import std/strutils, bridge, policy, fixture_action
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var tick:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc tick
  w.write(HeaderTick,tick)
  policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=policy.evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,71.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
w.write(HeaderPlayerCount,1'i32)
w.write(playerSlot(0)+PlayerEntityId,42'i32)
w.write(playerSlot(0)+PlayerPosX,11.5)
w.write(playerSlot(0)+PlayerPosY,71.0)
w.write(playerSlot(0)+PlayerPosZ,13.5)
setNames(1,"minecraft:air\nminecraft:cobblestone\nminecraft:oak_planks")
policy.start("")
policy.addFolk("Probe",7)
step()
discard lua("update=function() end; decide=function() return true end; say=function(t) said=t end")
doAssert lua("local s=settlement.buildSpec({text='make a storage building out of cobblestone?'}); return s.material=='cobblestone' and s.strict==false")=="true"
doAssert lua("local s=settlement.buildSpec({text='Build a stone house here'},{items={{item='stone',count=1}}}); return s.material=='stone' and s.strict")=="true"
doAssert lua("local s,e=settlement.buildSpec({text='build a storage building out of wool'}); return s==nil and e~=nil")=="true"
doAssert lua("local s,e=settlement.buildSpec({text='build a storage building out of cobblestone'},{items={{item='oak_planks',count=1}}}); return s==nil and e~=nil")=="true"
doAssert lua("local s=settlement.buildSpec({text='build a storage shed, we are out of space'},{items={{item='chest',count=4}}}); return s.material==nil and not s.strict")=="true"
doAssert lua("local r={locationSource='captured speaker position',target={x=1,y=2,z=3}}; local s=settlement.buildSpec({text='make a storage building out of cobblestone',target=r.locationSource=='explicit coordinates' and r.target or nil}); return not s.strict and s.material=='cobblestone'")=="true"
policy.heard(42,"Alice","Please build a storage building out of cobblestone here.","11111111-1111-1111-1111-111111111111")
step()
let key=lua("memory.get('pending_chats')[1].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"))
step()
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"build_storage",payload:fixtureArguments("""{"items":[{"item":"cobblestone","count":1}],"name":""}""")))
step()
doAssert lua("local r=memory.get('requests'); return #r==1 and r[1].kind=='storage_building' and r[1].material=='cobblestone' and r[1].siteStrict and r[1].target.x==11.5")=="true"
doAssert lua("local p=housePlan(1,1,5,5,70,'oak','east'); p.material='cobblestone'; for _,c in ipairs(houseCells(p)) do if c.item~='^cobblestone$' then return false end end; return p.planks=='oak_planks' and p.door=='oak_door'")=="true"
doAssert lua("""
  local plan=housePlan(-5,-7,-2,-3,64,'spruce','east')
  assert(plan.doorX==-2 and plan.doorZ==-5)
  plan.material='cobblestone'
  local cells=houseCells(plan)
  assert(#cells==80 and cells[1].floor==true and cells[21].floor==nil)
  local site={}
  for _,cell in ipairs(cells) do
    site[('%d,%d,%d'):format(cell.x,cell.y,cell.z)]=cell.floor and 'dirt' or 'cobblestone'
  end
  local low,high='-2,65,-5','-2,66,-5'
  assert(not site[low] and not site[high] and nativeMissingShellBlocks(plan,site)==0)
  local partial=nativePendingBuildingLayer({['-5,64,-7']='dirt'},cells)
  assert(partial.remaining==79 and #partial.indices==19 and partial.indices[1]==2)
  site[low],site[high]='spruce_door','spruce_door'
  assert(nativeHouseComplete(plan,site))
  site[high]=nil
  return not nativeHouseComplete(plan,site) and nativeHouseInside(plan,-4,-5)
""")=="true"
doAssert lua("""
  local site={}
  for x=-1,1 do for z=0,1 do site[x..',64,'..z]='dirt' end end
  site['0,66,0']='cobblestone'
  local path=nativeBuildingFloorPath(site,-1,0,1,0,64)
  assert(path and #path==4 and path[1].x==-1 and path[1].z==1 and path[4].x==1 and path[4].z==0)
  local here=nativeBuildingFloorPath(site,-1,0,-1,0,64)
  assert(here and #here==0)
  site['0,64,1']=nil
  return not nativeBuildingFloorPath(site,-1,0,1,0,64)
    and not nativeBuildingFloorPath(site,-1,0,2,0,64)
""")=="true"
doAssert lua("""
  local plan=housePlan(0,0,4,4,64,'oak','west')
  local site={}
  for x=-1,5 do for z=-1,5 do site[x..',64,'..z]='dirt' end end
  site['-1,64,0']='oak_slab'
  local reason,x,y,z=nativeSurveyBuilding(plan,site,{},{},{},{},false)
  assert(reason and x==-1 and y==64 and z==0)
  local seen={{x=x,y=y,z=z,slabType='bottom',waterlogged=true}}
  assert(nativeSurveyBuilding(plan,site,{},seen,{},{},false) == 'building needs level, supported natural ground')
  seen[1].waterlogged=false
  assert(not nativeSurveyBuilding(plan,site,{},seen,{},{},false))
  site['0,65,0']='oak_planks'
  assert(nativeSurveyBuilding(plan,site,{},seen,{},{},false):find('oak_planks',1,true))
  assert(not nativeSurveyBuilding(plan,site,{},seen,{},{},true))
  site['0,65,0']='gravel'
  return nativeSurveyBuilding(plan,site,{},seen,{},{},true):find('gravel',1,true) ~= nil
""")=="true"
doAssert lua("""
  local plan=housePlan(0,0,4,4,64,'oak','west')
  local site={}
  for x=-1,5 do for z=-1,5 do site[x..',64,'..z]='dirt' end end
  site['-1,64,0']='oak_slab'
  site['-1,65,0']='oak_planks'
  site['1,65,1']='spruce_wall_sign'
  local entry={state='building',furniture={}}
  local road={block='oak_planks',route='-1,65,0',shoulder='-1,65,1,birch_planks',
    retained='-1,65,2,stone',progress=2}
  local signs={kept={x=1,y=65,z=1},unknown={x=2,y=65}}
  local context=nativeBeginBuildingSurvey(plan,entry,{road},signs)
  assert(context.roads['-1,65,0']=='oak_planks' and context.roads['-1,65,1']=='birch_planks')
  assert(not context.roads['-1,65,2'] and context.expected['1,65,1']=='_wall_sign')
  local slab,why=nativeNextBuildingSurvey(plan,site,context)
  assert(not why and slab.x==-1 and slab.y==64 and slab.z==0)
  assert(nativeRecordBuildingFloor(context,site,slab,nil,'chunk was unloaded')=='chunk was unloaded')
  assert(site['-1,64,0']=='oak_slab' and not next(context.slabs))
  assert(nativeRecordBuildingFloor(context,site,slab,{block='oak_slab',slabType='bottom'}))
  assert(not nativeRecordBuildingFloor(context,site,slab,
    {block='birch_slab',slabType='bottom',waterlogged=false}))
  slab,why=nativeNextBuildingSurvey(plan,site,context)
  assert(not slab and not why and site['-1,64,0']=='birch_slab')
  site['-1,65,2']='stone'
  slab,why=nativeNextBuildingSurvey(plan,site,context)
  assert(not slab and why:find('existing block'))
  site['-1,65,2']=nil
  local fresh=nativeBeginBuildingSurvey(plan,{state='planned'},{road},signs)
  assert(not next(fresh.expected) and fresh.roads['-1,65,0']=='oak_planks')
  local pending=nativeNextBuildingSurvey(plan,site,fresh)
  assert(not nativeRecordBuildingFloor(fresh,site,pending,
    {block='birch_slab',slabType='bottom',waterlogged=true}))
  slab,why=nativeNextBuildingSurvey(plan,site,fresh)
  assert(not slab and why=='building needs level, supported natural ground')
  return true
""")=="true"
policy.shutdown()
