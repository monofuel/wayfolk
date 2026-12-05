do
  local road={id='branch',block='oak_slab',route='0,63,0;1,64,0',
    shoulder='0,63,1;1,64,1',offset={x=1,z=1}}
  local steps=nativePlanRoadSteps(road,{branch=road})
  assert(not steps.replan and steps.steps[1]=='0,63,0' and steps.steps[2]=='0,63,1')
  local existing={id='older',block='oak_slab',route='0,63,0'}
  local network={older=existing,branch=road}
  assert(nativePlanRoadSteps(road,network).replan)
  existing.steps={['0,63,0']=true}
  steps=nativePlanRoadSteps(road,network)
  assert(not steps.replan and steps.steps[1]=='0,63,0' and steps.steps[2]=='0,63,1')
  local protected=nativeProtectedRoadSteps('branch',network)
  assert(protected['0,63,0'] and not protected['0,63,1'])

  road.steps=protected
  local cells=nativeRoadWalkCells(road)
  assert(#cells==8 and cells[1].surface.double and cells[4].x==1 and cells[4].z==1)
  assert(cells[6].x==2 and cells[6].z==0 and cells[6].surface==nil)
  local step=cells[1].surface
  assert(nativeRoadWalkingHeight(step,{block='oak_slab',slabType='double'})==64)
  assert(nativeRoadWalkingHeight(step,{block='oak_slab',slabType='bottom'})==nil)
  local bottom=cells[3].surface
  assert(nativeRoadWalkingHeight(bottom,{block='oak_slab',slabType='bottom'})==63.5)
  assert(nativeRoadWalkingHeight(bottom,{block='oak_slab',slabType='bottom',waterlogged=true})==nil)
  assert(nativeRoadWalkingHeight(bottom,{block='stone'})==nil)
  assert(nativeRoadWalkingHeight(bottom,nil)==nil)
  assert(nativeRoadWalkingHeight({block='dirt_path',y=63},{block='dirt_path'})==64)
end
