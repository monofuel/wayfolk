do
  assert(nativeFarmGrowthBudget(2,8,3,4)==6)
  local grain=nativeFarmStockOutputs(5,11,3,10)
  assert(#grain==2 and grain[1].item=='wheat' and grain[1].count==2
    and grain[2].item=='wheat_seeds' and grain[2].count==1)
  assert(#nativeFarmStockOutputs(0,8,0,0)==0)
  assert(nativeWheatState({block='wheat',age=7,maxAge=7})=='wheatMature')
  assert(nativeWheatState({block='wheat',age=3,maxAge=7})=='wheatGrowing')
  assert(nativeWheatState({block='wheat'})=='wheatUnknown' and nativeWheatState({block='snow'})=='wheatEmpty')
  assert(nativeFarmWheatStorageFloor(0,2,2,0,2)==0)
  assert(nativeFarmWheatStorageFloor(2,4,2,0,2)==2)
  assert(nativeFarmWheatStorageFloor(0,2,2,1,2)==1)
  assert(nativeFarmWheatStorageFloor(1,7,2,0,7)==5)
  assert(nativeFarmWheatStorageFloor(nil,7,2,0,7)==7)
  assert(nativeFarmWheatStorageFloor(0,2,0,0,2)==2)
end
