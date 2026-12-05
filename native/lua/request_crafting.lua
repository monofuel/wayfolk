-- Yielding: collect only the recipe observations requested by the shared planner.
function crafting.chain(plan,available,candidates,item,depth,visiting,search,fieldStone,alternatives,needed)
  search=search or {remaining=crafting.maxPlanBranches}
  local observations={}
  while true do
    local gather=fieldStone or not not (gatherCobblestone and bestTool("pickaxe") and memory.get("house"))
    local steps,remainingStock,remaining,itemQuery,probes=nativeCraftChain(plan,available,candidates,item,
      gather,crafting.maxCandidates,observations,depth or 0,visiting,search.remaining,alternatives,needed)
    if not itemQuery then
      search.remaining=remaining
      return steps,remainingStock
    end
    observations[#observations+1]={item=itemQuery,candidates=probes,observed=lookupRecipe(itemQuery,probes)}
  end
end

-- Yielding: chooses a satisfiable plan for `needed` more of one output, or
-- records why it cannot be crafted now.
local function planCraft(request,output,needed,supplies,attempt,ops)
  local saveRequest,reserveCraftInputs=ops.save,ops.reserve
  local notices,bridgeNotice=ops.notices,ops.bridgeNotice
  if not supplies then
    local why
    supplies,why=storage.loadedIngredients()
    if not supplies then output.blocked=why;return nil end
  end
  for _,source in pairs(attempt and attempt.unavailable or {}) do nativeExcludeIngredientSource(supplies,source) end
  local function retryFromOrigin(why)
    local restored,reason=goalSkills.reachRecipeOrigin(attempt.origin,'recipe')
    if restored then return planCraft(request,output,needed,supplies,attempt,ops) end
    output.blocked=reason or why
    return nil
  end
  local preparation=nativeRecipePreparation(output)
  if preparation=="resumeFieldSmelting" then
    local ok,why,reconsider=goalSkills.fieldMetalInputs(request,output,supplies,saveRequest,attempt and attempt.unavailable)
    if ok then return planCraft(request,output,needed,nil,attempt,ops) end
    if reconsider then return retryFromOrigin(why) end
    output.blocked=why
    return nil
  end
  local field=output.recipeQuarry
  if preparation=="resumeQuarry" then
    local ok,why=goalSkills.acquireResource(request,output,nil,nil,saveRequest,'recipeQuarry',attempt and attempt.unavailable)
    if not ok then output.blocked=why;return nil end
  end
  local available=crafting.requestBudget(request,output,supplies)
  if not available then
    output.blocked="carried ingredient metadata is unavailable"
    output.notice="I couldn't check my carried ingredients"
    return nil
  end
  local fieldStone=request.kind=='craft' and (field~=nil or not memory.get('house'))
  local candidates=goalSkills.metalCandidates(available,crafting.candidates(available,fieldStone),request.kind=='craft')
  for i=#candidates,crafting.maxCandidates+1,-1 do candidates[i]=nil end
  local observation,why=lookupRecipe(output.item,candidates)
  if not observation then
    output.blocked=why or "recipe data is unavailable"
    output.notice=bridgeNotice
    return nil
  end
  if #candidates>0 and observation.remainders_reported~=true then
    output.blocked="the bridge did not report recipe candidates and crafting remainders"
    output.notice=bridgeNotice
    return nil
  end
  local plan,unsupported,permanent=crafting.choose(observation,needed,available,output.item,#candidates>0,output.recipe)
  local recipeStep=nativeRequestRecipeStep(output,plan)
  if recipeStep=="observeTable" then recipeStep=nativeRequestRecipeStep(output,plan,not not findCraftingTable()) end
  if recipeStep=="returnFromAcquisition" or recipeStep=="resumeAcquisition" then
    if recipeStep=="returnFromAcquisition" then
      output.metalAcquisition.returning=true
      saveRequest(request)
    end
    local ok,why=goalSkills.acquireResource(request,output,nil,nil,saveRequest,nil,attempt and attempt.unavailable)
    if not ok then output.blocked=why;output.preparationBlocker=why;return nil end
    return planCraft(request,output,needed,nil,attempt,ops)
  end
  if recipeStep=="unavailableRecipe" then
    if permanent then output.unsupported=unsupported else output.blocked=unsupported end
  elseif recipeStep=="uncertainIngredients" then
    output.blocked="recipe ingredient compatibility is unavailable"
    output.notice="I couldn't confirm which materials the recipe accepts"
  elseif recipeStep=="prepareTable" then
    plan.item=output.item
    local ok,why=goalSkills.prepareRequestStation(request,output,plan,supplies,available,saveRequest,nil,nil,attempt and attempt.unavailable)
    if ok then return planCraft(request,output,needed,nil,attempt,ops) end
    output.blocked=why or "need a crafting table"
    output.notice=notices[output.blocked] or output.blocked
    return nil
  elseif recipeStep=="prepareIngredients" then
    local search={remaining=crafting.maxPlanBranches}
    local chain=crafting.chain(plan,available,candidates,output.item,nil,nil,search,fieldStone,observation,needed)
    if not chain and search.remaining<=0 then
      output.blocked="prerequisite planning limit reached"
      output.notice="I couldn't finish checking the available recipes"
      return nil
    end
    if not chain and request.kind=="craft" then
      local ready,why,reconsider=goalSkills.prepareMetalInputs(request,output,plan,supplies,saveRequest,attempt and attempt.unavailable)
      if ready then return planCraft(request,output,needed,nil,attempt,ops) end
      if reconsider then return retryFromOrigin(why) end
    end
    if not chain and request.kind=="craft" and not output.preparationBlocker then
      local ok,why=goalSkills.craftTimber(request,output,saveRequest,needed,available)
      if ok then return planCraft(request,output,needed,nil,attempt,ops) end
      output.preparationBlocker=why
    end
    if chain and #chain>1 then
      for index=1,#chain-1 do
        local step=chain[index]
        -- Intermediates can yield to eating/defense before the final recipe.
        -- Keep its other planned ingredients held throughout the whole chain.
        local future=goalSkills.futureInputs(chain,index)
        local ok,why,reconsider
        if step.gather then
          reserveCraftInputs(request,output,{},future)
          if fieldStone then
            ok,why=goalSkills.acquireResource(request,output,step.item,step.gather,saveRequest,
              'recipeQuarry',attempt and attempt.unavailable)
          else
            ok,why=gatherCobblestone(countItem("^cobblestone$")+step.gather)
          end
        else
          local target=countItem("^"..step.item.."$")+step.batches*step.output_count
          local function reserve(remaining) reserveCraftInputs(request,output,remaining,future) end
          if request.kind=="craft" then
            ok,why,reconsider=goalSkills.makeRequestRecipe(request,output,step.item,target,step,supplies,
              reserve,saveRequest,nil,nil,attempt and attempt.unavailable)
          else ok,why=crafting.make(step.item,target,step,supplies,reserve,request.id) end
        end
        if reconsider then return retryFromOrigin(why) end
        if not ok then output.blocked=why; output.notice=notices[why]; return nil end
      end
      return planCraft(request,output,needed,supplies,attempt,ops)
    end
    output.missing=plan.missing
    output.blocked=output.metalPreparation and output.metalPreparation.field and output.preparationBlocker or "missing ingredients"
  else
    return plan,available,supplies
  end
end
crafting.planRequest=planCraft
