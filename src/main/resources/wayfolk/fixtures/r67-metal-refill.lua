function storage.fuelMetalBatch(furnace)
  local batch=assert(memory.get("metal_batch"))
  local deadline=tick+300*batch.remaining+200
  while tick<deadline do
    local seen,reason,fuel=storage.checkMetalFuel(furnace)
    if not seen then return false,reason end
    if not fuel or fuel.item==batch.fuel then
      local available,why=storage.smeltAvailable(batch.fuel)
      if available==nil then return false,why end
      storage.fetchSmeltInput({batch.fuel},math.max(0,batch.fuelRemaining-available),storage.category(batch.fuel))
      if batch.fuel:match("_planks$") then
        local ready,error=storage.prepareWoodFuel(batch.fuel,batch.fuelRemaining)
        if not ready then return false,error end
      end
      local _,error=storage.depositMetal("fuel",furnace,batch.fuel,batch.fuelRemaining,1)
      batch=memory.get("metal_batch")
      if error or batch.fuelRemaining>0 then return false,error or "cannot fuel the metal batch; input remains in the furnace" end
      return true
    end
    if (seen.burnTicks or 0)<=0 and (seen.storedFuelTicks or 0)<=0 then
      return false,"the furnace fuel slot contains unusable fuel; input remains in the furnace"
    end
    waitTicks(20)
    jobs.checkpoint({phase="waiting for the metal fuel slot",furnace=furnace})
  end
  return false,"the metal fuel slot remains occupied; the pending batch is preserved"
end

