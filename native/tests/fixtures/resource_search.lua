do
  local feet={x=0,y=64,z=0,onGround=true}
  local options={{x=-2,y=64,z=0},{x=2,y=64,z=0},{x=6,y=60,z=0},{x=97,y=60,z=0}}
  local localRange={range=40,depth=24,tries=2}
  local legs=nativeResourceLegs(options,feet,feet,{},'ore',96,96,localRange)
  assert(#legs.points==2 and legs.points[1].y==60 and legs.points[2].x==2 and not legs.needsDescent)
  legs=nativeResourceLegs(options,feet,feet,{mineDomain={x=50,y=64,z=0}},'ore',96,96,localRange)
  assert(#legs.points==0)
  legs=nativeResourceLegs({options[1],options[2]},feet,feet,{flatHops=2},'ore',96,96,localRange)
  assert(legs.needsDescent)
  legs=nativeResourceLegs({options[1],options[2]},feet,feet,{flatHops=2,followLevel=true},'ore',96,96,localRange)
  assert(not legs.needsDescent and legs.points[1].x==2)
  legs=nativeResourceLegs({options[3],{x=1,y=59,z=0}},feet,feet,{},'wood',96,96,localRange)
  assert(#legs.points==1 and legs.points[1].y==60)
  local search={flatHops=2,workHops=3,visited={options[1],options[2]},blocked={},followLevel=true}
  local actual={x=6.5,y=60,z=0.5,onGround=true}
  local arrived,changed=nativeRecordResourceLeg(search,options[3],feet,actual,true,2)
  assert(arrived and changed and search.workHops==4 and search.flatHops==0 and search.visited[3].x==6.5)
  arrived,changed=nativeRecordResourceLeg(search,options[3],feet,actual,true,2)
  assert(arrived and not changed and #search.visited==3 and search.workHops==4)
  arrived,changed=nativeRecordResourceLeg(search,options[3],feet,{x=6.5,y=60,z=0.5,onGround=false},true,2)
  assert(not arrived and changed and search.blocked[1]==options[3])
  arrived,changed=nativeRecordResourceLeg(search,options[3],feet,{x=6.9,y=60,z=0.5,onGround=true},true,2)
  assert(not arrived and changed and #search.blocked==2)
  arrived,changed=nativeRecordResourceLeg(search,options[3],feet,{x=6.5,y=60,onGround=true},true,2)
  assert(not arrived and not changed and #search.blocked==2 and #search.visited==3)
  
  local pending=nativePlanResourceBacktrack(search)
  assert(pending==search.backtrack and pending.index==2 and pending.point==search.visited[2])
  -- The two positions become independent tables after durable serialization.
  pending.point={x=2,y=64,z=0}
  assert(not nativeCommitResourceBacktrack(search,pending,{x=2,y=64,onGround=true},true))
  assert(not nativeCommitResourceBacktrack(search,pending,{x=3,y=64,z=0,onGround=true},true))
  assert(not nativeCommitResourceBacktrack(search,pending,{x=2,y=64,z=0,onGround=false},true))
  assert(not nativeCommitResourceBacktrack(search,{index=2,point=pending.point},{x=2,y=64,z=0,onGround=true},true))
  assert(not search.backtracked['2'] and search.backtrack==pending and search.workHops==4)
  assert(nativeCommitResourceBacktrack(search,pending,{x=2.1,y=64,z=.1,onGround=true},true))
  assert(search.backtracked['2'] and search.backtrack==nil and #search.visited==3 and search.workHops==4)
  assert(not nativeCommitResourceBacktrack(search,pending,{x=2,y=64,z=0,onGround=true},true))
  assert(nativePlanResourceBacktrack(search).index==1)
  local exhausted={visited=options,backtracked={['1']=true,['2']=true,['3']=true}}
  assert(nativePlanResourceBacktrack(exhausted)==nil and exhausted.backtrack==nil)
  local home={x=5.4467523447506,y=-59,z=7.5396333454268}
  local stopped={x=5.2463309933372,y=-59,z=7.7533944153975,onGround=true}
  assert(nativeGroundedResourcePoint(home,stopped,.3))
  stopped.y=-59.3
  assert(not nativeGroundedResourcePoint(home,stopped,.3))
end
