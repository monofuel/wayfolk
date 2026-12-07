do
  local probes=nativeCaneShoreProbes()
  assert(#probes==2 and probes[1].block=='water' and probes[2].block=='frosted_ice')
  assert(probes[1].radius==0 and probes[2].radius==0)
  assert(nativeCaneShoreBlocker(true,false):find('water I could check'))
  assert(nativeCaneShoreBlocker(false,false):find('cannot survey loaded'))
  local seen={}
  local first={x=1,y=63,z=0}
  local second={x=2,y=63,z=0}
  local page=nativeCaneShorePage({first,second,truncated=true,complete=true},seen)
  assert(not page.done and page.complete and page.after=='2,63,0' and #page.shores==2)
  local far={x=37,y=63,z=0}
  local wrapped=nativeCaneShorePage({far,first,truncated=true,complete=false},seen)
  assert(wrapped.done and not wrapped.complete and wrapped.after=='37,63,0' and #wrapped.shores==1)
end

do
  local water={x=10,y=63,z=0}
  local protected={x=9,y=64,z=0,supported=true,protected=true}
  local plan,enough=nativeAddCaneShore(nil,water,{protected},2)
  assert(not enough and #plan.cells==0 and plan.water==nil)
  local root={x=11,y=64,z=0,supported=true}
  plan,enough=nativeAddCaneShore(plan,water,{root},2)
  assert(not enough and #plan.cells==1 and plan.water.x==10)
  plan,enough=nativeAddCaneShore(plan,water,{root,root},2)
  assert(not enough and #plan.cells==1)
  local ice={x=14,y=63,z=0}
  plan,enough=nativeAddCaneShore(plan,ice,{{x=13,y=64,z=0,supported=true}},2)
  assert(enough and plan.state=='planned' and plan.exactRoots and plan.water.x==10)
  assert(plan.cells[1].x==11 and plan.cells[2].x==13)
  assert(nativeCanePlannedCount(plan,nil).count==2 and nativeCanePlannedCount(plan,1).count==1)
  assert(nativeCanePlannedCount(plan,3).issue:find('does not contain enough'))
  assert(nativeCanePlannedCount({cells={}},nil).issue:find('no root cells'))
  assert(nativeCaneObservationNear(root,{x=11,y=64,z=0},1.27))
  assert(not nativeCaneObservationNear(root,{x=-1,y=64,z=0},1.27))
end
