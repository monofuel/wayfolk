do
  local expected='Loaded logs: 77; target: 64; loaded planks: 32; stored torches: 32; loaded fuel: 8'
    ..'; stored cobble: not needed for furnace setup; loaded seeds: 8; seed reserve target: 8'
    ..'; pending quarry pickup: nil; food reserve met: wheat=true, cane=false; mature wheat: 2; empty farm cells: 0'
    ..'; cane upper blocks: nil; farm size: 4x3; farm extension in progress: false; labels done: true'
    ..'; axe: true; hoe: false; tools: an axe'
    ..'; carried supplies: oak_log:4,wheat:1; drop-off sortable items: 0; drop-off retained items: 1'
    ..'; ordinary smelting input: nil; pending metal batch: false; pending charcoal batch: false; fuel floor shortfall: 0'
    ..'; owed saplings: 0; blocked replant debt: 1 (no sapling); building upkeep due: workshop; buildings: workshop'
  local state=nativeUpkeepFacts({
    logs=77,logTarget=64,planks=32,torches=32,fuel=8,seeds=8,seedTarget=8,wheatMet=true,
    matureWheat=2,emptyWheat=0,farmWidth=4,farmDepth=3,labelsDone=true,hasAxe=true,toolSummary='an axe',
    carried={{item='wheat',count=1},{item='oak_log',count=4}},sortable=0,retained=1,
    blockedStumps=1,blockedReason='no sapling',upkeepDue='workshop',buildings='workshop',
  })
  assert(state==expected,state)
  local cooldown=nativeChoreAdmission({maintain_buildings=true},{maintain_buildings={state=expected,tick=99}},
    {stockFacts=state,tick=100})
  assert(cooldown.cooling and cooldown.choice=='wait')
  local unobserved=nativeUpkeepFacts({needsFurnace=true})
  assert(unobserved:find('stored cobble: nil',1,true) and unobserved:find('wheat farm not fully observed',1,true))
end
