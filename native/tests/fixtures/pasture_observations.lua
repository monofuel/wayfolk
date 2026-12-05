do
  local site={x=10,y=64,z=10}
  local probe=nativePastureProbe(site,1)
  assert(probe.x==2.5 and probe.y==64 and probe.z==10.5)
  assert(nativePastureProbe(site,8).z==26.5 and nativePastureProbe(site,9)==nil)
  assert(nativePastureSurveyAligned(probe,{x=2.6,y=64,z=10.5,onGround=true}))
  assert(not nativePastureSurveyAligned(probe,{x=2.6,y=64,z=10.5,onGround=false}))
  assert(not nativePastureSurveyAligned(probe,{x=2.6,y=64.3,z=10.5,onGround=true}))
  local actor={x=10.5,y=64,z=2.5}
  assert(nativePastureFollowStep(site,actor,{x=10.5,y=64,z=5},10.5,5,'airlock')=='animalArrived')
  assert(nativePastureFollowStep(site,actor,{x=10.5,y=64,z=-8},10.5,5,'airlock')=='waitForAnimal')
  assert(nativePastureFollowStep(site,actor,{x=10.5,y=64,z=3},10.5,5,'airlock')=='walkWithAnimal')
  assert(nativePastureFollowStep(site,actor,{x=10.5,y=64,z=3},10.5,2.5)=='animalArrived')
  assert(not nativePastureAnimalProtected({named=false}) and nativePastureAnimalProtected({baby=true}))
  assert(nativePastureFeed('chicken')=='wheat_seeds' and nativePastureFeed('cow')=='wheat')
  local stock={{item='wheat',count=8,custom=false},{item='wheat_seeds',count=4,custom=false},
    {item='wheat_seeds',count=4,custom=true}}
  assert(not nativePastureFeedReady(stock))
  stock[3].custom=false
  assert(nativePastureFeedReady(stock))
end
