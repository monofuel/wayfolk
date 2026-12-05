do
  local west=nativeSnowPlacementProbe(-2.5,64,0.5,0,64,0)
  assert(west.x==0.99 and west.y==64.2 and west.z==0.5)
  assert(nativeSnowRayContinues(west,{x=1,z=0}) and not nativeSnowRayContinues(west,{x=0,z=0}))
  local east=nativeSnowPlacementProbe(2.5,64,0.5,0,64,0)
  assert(east.x==.01 and nativeSnowRayContinues(east,{x=-1,z=0}))
  local south=nativeSnowPlacementProbe(0.5,64,3.5,0,64,0)
  assert(south.z==.01 and nativeSnowRayContinues(south,{x=0,z=-1}))
  assert(not nativeSnowRayContinues(south,{x=0,z=1}) and not nativeSnowRayContinues(south,nil))
end
