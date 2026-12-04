import
  std/[json, options, sequtils, sets, strutils, tables],
  chattools, boundedjson, jsony

type
  Observation* = ref object
    request*: ToolRequest
    queryKind*: string
    context*: JsonNode
    queries*, answers*, locations*: seq[JsonNode]
    cursor*, waiting*: int
    itemValidation*: bool
    includeLayout: bool

  LoadedChestSnapshot = object
    ok: bool
    complete: Option[bool]
    observed_containers: Option[int]
    items: Option[OrderedTable[string, int64]]

const Categories = ["wood","stone","food","tools","metals","inbox"]
const StorageReads = ["inspect_storage","inspect_shared_storage",ChestReadTool]
const PickaxeIds = ["wooden_pickaxe","stone_pickaxe","iron_pickaxe","golden_pickaxe","diamond_pickaxe","netherite_pickaxe"]

const ChestSides = [("east",1,0),("west",-1,0),("south",0,1),("north",0,-1)]

proc field(node: JsonNode, key: string): JsonNode =
  ## Read optional remembered data without converting absence into zero.
  if node!=nil and node.kind==JObject and node.hasKey(key): node[key]
  else: newJNull()

proc storageIdentity(node: JsonNode): string =
  ## Validate the identity format in older saved custody observations.
  let id=node{"storageId"}.getStr
  if id.len!=36: return ""
  for i,c in id:
    if i in [8,13,18,23]:
      if c!='-': return ""
    elif c notin {'0'..'9','a'..'f'}: return ""
  id

proc positionKey(node: JsonNode): string =
  for axis in ["x","y","z"]:
    if node.field(axis).kind!=JInt: return ""
  $node["x"].getInt & "," & $node["y"].getInt & "," & $node["z"].getInt


proc observedChest(answer: JsonNode): bool =
  answer.field("ok").getBool and answer.field("block").getStr in ["chest","trapped_chest"] and
    answer.field("items").kind==JArray

proc addLocation(observation: Observation, location: JsonNode) =
  ## Schedule one bounded block read and retain its source metadata.
  for axis in ["x","y","z"]:
    if location.field(axis).kind!=JInt: raise newException(ValueError,"remembered location has no integer " & axis)
  let query = %*{"x":location["x"].getInt,"y":location["y"].getInt,"z":location["z"].getInt}
  if query["x"].getInt notin -30_000_000..30_000_000 or query["z"].getInt notin -30_000_000..30_000_000 or
      query["y"].getInt notin -64..319:
    raise newException(ValueError,"remembered location is outside the Minecraft world")
  observation.queries.add query
  observation.answers.add newJNull()
  observation.locations.add location

proc addStorageLocation(observation: Observation, location, recordedSigns: JsonNode) =
  if observation.queries.len>=32: raise newException(ValueError,"too many remembered storage anchors")
  observation.addLocation(location)
  let chest=observation.queries[^1]
  let id=storageIdentity(location)
  if id!="": chest["storageId"]= %id
  let sign=recordedSigns.field(positionKey(chest))
  if ["x","y","z"].allIt(sign.field(it).kind==JInt) and sign["y"]==chest["y"]:
    for (side,dx,dz) in ChestSides:
      if sign["x"].getBiggestInt==chest["x"].getInt+dx and sign["z"].getBiggestInt==chest["z"].getInt+dz:
        chest["labelSide"]= %side
        break

proc beginObservation*(request: ToolRequest, memory, inventory, position: JsonNode, tick: int64): Observation =
  ## Build a read plan from remembered anchors and the current game snapshot.
  let arguments=parseBoundedJson(request.arguments,4096,8,128)
  if arguments.kind!=JObject: raise newException(ValueError,"tool arguments must be an object")
  for key in arguments.keys:
    if not ((request.name in StorageReads and key in ["category","item"]) or
        (request.name=="lookup_recipe" and key in ["item","include_layout"])):
      raise newException(ValueError,"unsupported read tool argument: " & key)
  result=Observation(request:request,queryKind:"inspect",context: %*{"ok":true,"observed_at_tick":tick,"minecraft_version":"1.20.1"})
  case request.name
  of "lookup_recipe":
    if arguments.hasKey("include_layout") and arguments["include_layout"].kind!=JBool:
      raise newException(ValueError,"include_layout must be a boolean")
    # Existing direct callers retain their complete recipe observation.
    result.includeLayout=not arguments.hasKey("include_layout") or arguments["include_layout"].getBool
    if arguments.field("item").kind!=JString: raise newException(ValueError,"recipe lookup requires an exact item string")
    var item=arguments["item"].getStr
    if item.startsWith("minecraft:"): item=item[10..^1]
    if item.len notin 1..128 or item.anyIt(it notin {'a'..'z','0'..'9','_'}):
      raise newException(ValueError,"item must be an exact vanilla Minecraft item identifier")
    result.queryKind="recipe"
    result.queries.add %*{"item":item}
    result.answers.add newJNull()
  of "inspect_storage","inspect_shared_storage",ChestReadTool:
    result.queryKind="inspectSharedStorage"
    if (arguments.hasKey("category") and arguments["category"].kind!=JString) or arguments.field("item").kind!=JString:
      raise newException(ValueError,"storage requires an exact item string and an optional category string")
    let category=arguments.field("category").getStr("all")
    if category!="all" and category notin Categories: raise newException(ValueError,"unknown storage category")
    var item=arguments.field("item").getStr("").strip.toLowerAscii
    if item.startsWith("minecraft:"): item=item[10..^1]
    item=item.replace(" ","_")
    if item=="sugarcane": item="sugar_cane"
    let groupRead=request.name in [ChestReadTool,"inspect_shared_storage"]
    if groupRead and item=="pickaxe": item="pickaxes"
    if item.len>128 or (item!="" and item.anyIt(it notin {'a'..'z','0'..'9','_'})):
      raise newException(ValueError,"item must be an exact Minecraft item identifier")
    result.context["item"]= %item
    if request.name==ChestReadTool:
      if category!="all": raise newException(ValueError,"inspect_chests counts all loaded chests; omit category")
      result.queryKind="inspectLoadedChests"
      result.queries.add %*{"item":item}
      result.answers.add newJNull()
      if item notin ["","pickaxes","seeds"]:
        result.itemValidation=true
        result.queries.add %*{"item":item}
        result.answers.add newJNull()
      return
    var seen=initHashSet[string]()
    let registry=memory.field("storage")
    let shared=memory.field("shared_storage")
    let recordedSigns=memory.field("storage_signs")
    for current in Categories:
      if category!="all" and current!=category: continue
      let locations=registry.field(current)
      if locations.kind==JArray:
        for location in locations:
          let key=positionKey(location)
          if key notin seen:
            seen.incl key
            let tagged=location.copy()
            tagged["category"]= %current
            let dropOff=memory.field("drop_off")
            if dropOff.field("state").getStr=="complete" and
                ["x","y","z"].allIt(dropOff.field(it).kind==JInt and dropOff[it]==tagged.field(it)):
              tagged["purpose"]= %"Drop Off"
            result.addStorageLocation(tagged,recordedSigns)
    if shared.kind==JArray:
      for location in shared:
        let key=positionKey(location)
        if key notin seen:
          seen.incl key
          let tagged=location.copy()
          tagged["category"]= %"shared"
          result.addStorageLocation(tagged,recordedSigns)
    # The selected category limits visits, not authorization of a joined half.
    # A coordinate-only neighbor (or any conflicting identity) isn't authorization.
    var authorized=initTable[string,string]()
    var conflicts=initHashSet[string]()
    proc addIdentity(location: JsonNode) =
      let key=positionKey(location)
      let id=storageIdentity(location)
      if key=="" or id=="": return
      if authorized.hasKey(key) and authorized[key]!=id: conflicts.incl key
      else: authorized[key]=id
    for current in Categories:
      let locations=registry.field(current)
      if locations.kind==JArray:
        for location in locations: addIdentity(location)
    if shared.kind==JArray:
      for location in shared: addIdentity(location)
    for query in result.queries:
      if query.hasKey("storageId") and positionKey(query) in conflicts: query.delete("storageId")
      let x=query["x"].getInt
      let y=query["y"].getInt
      let z=query["z"].getInt
      let allowed=newJObject()
      for (side,dx,dz) in ChestSides:
        let key = $(x+dx) & "," & $y & "," & $(z+dz)
        if key in authorized and key notin conflicts: allowed[side]= %authorized[key]
      if allowed.len>0: query["sharedPeerIds"]=allowed
    if result.queries.len==0: result.context= %*{"ok":false,"complete":false,"error":"no shared storage locations are remembered"}
    elif item!="" and not (groupRead and item=="pickaxes"):
      # Reuse the live recipe query's registry check, including non-craftable
      # items. A syntactically valid unknown name must never become zero stock.
      result.itemValidation=true
      result.queries.add %*{"item":item}
      result.answers.add newJNull()
  of "inspect_farm":
    var farms:seq[JsonNode]
    if memory.field("farm").kind==JObject: farms.add memory["farm"]
    let extras=memory.field("farm_plots")
    if extras.kind==JArray:
      if extras.len>2: raise newException(ValueError,"too many remembered farm plots")
      for plot in extras: farms.add plot
    result.context["wheat_remembered"]= %(farms.len>0)
    result.context["wheat_plots"]= %farms.len
    for farm in farms:
      let x0=farm["x0"].getInt; let x1=farm["x1"].getInt
      let z0=farm["z0"].getInt; let z1=farm["z1"].getInt
      if x1<x0 or z1<z0 or x1-x0>=8 or z1-z0>=8: raise newException(ValueError,"farm exceeds the bounded observation area")
      for x in x0..x1:
        for z in z0..z1: result.addLocation(%*{"x":x,"y":farm["floorY"].getInt+1,"z":z})
    let patch=memory.field("sugar_cane_patch").field("cells")
    result.context["cane_remembered"]= %(patch.kind==JArray and patch.len>0)
    if patch.kind==JArray:
      if patch.len>16: raise newException(ValueError,"cane patch exceeds the bounded observation area")
      for root in patch:
        for height in 0..2:
          let location=root.copy()
          location["y"]= %(root["y"].getInt+height)
          location["crop"]= %"sugar_cane"
          location["height"]= %height
          result.addLocation(location)
    if result.queries.len==0:
      result.context= %*{"ok":false,"complete":false,"error":"no farm or cane patch is remembered"}
  of "inspect_villagers":
    result.queryKind="villagers"
    result.queries.add newJObject()
    result.answers.add newJNull()
  of "inspect_self":
    let job=memory.field("__job")
    let name=memory.field("display_name")
    let mode=memory.field("mode").getStr
    let playerMovement=mode in ["stay","come","follow"]
    result.context["name"]=if name.kind==JString:name else: %request.folk
    result.context["identity"]= %request.folk
    result.context["position"]=position
    result.context["inventory"]=inventory
    let survival=memory.field("survival_state")
    if survival.kind==JObject:
      result.context["survival"]=survival.copy()
      let observed=survival.field("at").getBiggestInt
      result.context["survival"]["fresh"]= %(observed<=tick and tick-observed<=60)
    result.context["survival_blocker"]=memory.field("survival_blocker").copy()
    let blocker=result.context["survival_blocker"]
    if blocker.kind==JObject:
      let observed=blocker.field("at").getBiggestInt
      blocker["fresh"]= %(observed<=tick and tick-observed<=600)
    result.context["mode"]=if playerMovement: %mode
      elif job.kind==JObject:
        (if job.field("phase").getStr=="resting": %"waiting" else: %"working")
      else: memory.field("mode")
    result.context["work_paused"]= %(playerMovement and job.kind==JObject and
      not (mode in ["come","follow"] and job.field("kind").getStr=="approach_player"))
    result.context["job"]=if job.field("kind").kind==JString: job["kind"] else: memory.field("job")
    result.context["phase"]=job.field("phase")
    result.context["chore"]=memory.field("active_chore")
    result.context["last_chore"]=memory.field("last_chore")
    result.context["upkeep_status"]=if mode=="stay": %"waiting as requested"
      elif mode=="come": %"going to the requesting player"
      elif mode=="follow": %"following the requesting player"
      elif memory.field("active_chore").kind==JString:
        % ("running " & memory["active_chore"].getStr & "; " & job.field("phase").getStr)
      elif job.field("kind").getStr=="homestead" and job.field("phase").getStr!="resting":
        % ("checking base supplies; " & job.field("phase").getStr)
      else: memory.field("homestead_status")
    result.context["last_chore_result"]=memory.field("homestead_status")
    result.context["navigation_blocker"]=if memory.field("movement_blocker").kind!=JNull:
        memory.field("movement_blocker") else: memory.field("navigation_blocker")
    var visible=newJArray()
    let requests=memory.field("requests")
    if requests.kind==JArray:
      for queued in requests:
        let recipient=queued.field("recipient").getStr
        if recipient=="" or recipient==request.recipient: visible.add queued.copy()
    result.context["requests"]=visible
    var pending=newJArray()
    let chats=memory.field("pending_chats")
    if chats.kind==JArray:
      for chat in chats:
        let recipient=chat.field("recipient").getStr
        if (recipient=="" or recipient==request.recipient) and pending.len<8:
          let received=if chat.field("receivedAt").kind==JInt:chat["receivedAt"].getBiggestInt else:chat.field("at").getBiggestInt
          pending.add %*{"key":chat.field("key"),"sender":chat.field("sender"),
            "phase":(if chat.field("suspended").getBool:
                (if chat.field("providerFailures").getInt>=3:"model request failed; retained without starting work" else:"request not understood; retained without starting work")
              elif chat.field("stage").getStr=="action":"selecting the requested action" elif chat.field("stage").getStr=="arguments":"checking the requested quantities or name" else:"interpreting the message"),
            "waiting_ticks":max(0'i64,tick-received),"accepted":false,"automatic_retry":not chat.field("suspended").getBool}
    result.context["pending_interpretations"]=pending
    if pending.len>0 and job.kind!=JObject and memory.field("mode").getStr=="idle":
      var retrying=false
      for chat in pending:
        if chat["automatic_retry"].getBool: retrying=true
      result.context["mode"]= %(if retrying:"thinking" else:"waiting for clarification")
    var skills=newJArray()
    let library=memory.field("craft_skills")
    if library.kind==JArray:
      for skill in library:
        if skill.field("scope").getStr=="shared" or
            (request.recipient!="" and skill.field("owner").getStr==request.recipient):
          skills.add %*{"name":skill.field("name"),"outputs":skill.field("outputs"),
            "successful_runs":skill.field("successes"),"scope":skill.field("scope"),"source":skill.field("source")}
    result.context["crafting_routines"]=skills
    result.context["transfer_pending"]= %(memory.field("__transfer").kind==JObject)
    result.context["waiting_for_transfer_recovery"]= %(memory.field("__transfer").field("error").kind==JString)
  of "inspect_settlement":
    let settlement=memory.field("settlement")
    var buildings=newJArray()
    let remembered=settlement.field("buildings")
    if remembered.kind==JObject:
      for id,building in remembered:
        # A built shell uses the plan's explicit material, else its planks. An
        # adopted existing building's plan is not evidence of its blocks: null.
        let plan=if building.field("state").getStr in ["shell","complete"]: building.field("plan") else: newJNull()
        let shell=if plan.field("material").kind==JString: plan["material"]
          elif plan.field("planks").kind==JString: plan["planks"] else: newJNull()
        buildings.add %*{"id":id,"purpose":building.field("purpose"),"state":building.field("state"),
          "shell_material":shell,"entrance":building.field("entrance")}
    result.context["buildings"]=buildings
    # Newest human request receipts visible on this channel: a requested material is
    # not a built one, and placed chests are not registry buildings.
    var requested=newJArray()
    var placed=newJArray()
    let requests=memory.field("requests")
    if requests.kind==JArray:
      for i in countdown(requests.len-1,0):
        let order=requests[i]
        let recipient=order.field("recipient").getStr
        if recipient!="" and recipient!=request.recipient: continue
        let kind=order.field("kind").getStr
        let text=order.field("source").field("text").getStr
        let source=if text.len>160: %(text[^160..^1]) else: %text
        if kind in ["house_building","storage_building","farm_building"] and requested.len<8:
          let id=order.field("buildingId")
          let registered=if id.kind==JString: remembered.field(id.getStr).field("state") else: newJNull()
          requested.add %*{"request_id":order.field("id"),"kind":kind,"building_id":id,
            "requested_material":order.field("material"),"status":order.field("status"),
            "finished":order.field("status").getStr=="done","registered_state":registered,
            "blocker":order.field("error"),"requested_text":source}
        elif kind=="place_chests" and placed.len<8:
          let cells=order.field("chestPlan").field("cells")
          var blocks=newJNull()
          if cells.kind==JArray:
            blocks=newJArray()
            for cell in cells:
              if cell.field("placed").getBool:
                blocks.add %*{"x":cell.field("x"),"y":cell.field("y"),"z":cell.field("z")}
          let count=order.field("count").getInt
          # Completion requires each pair observed as one 54-slot container
          # (27 for an odd final chest) and checked access.
          var slots=newJNull()
          if order.field("status").getStr=="done" and count>0:
            slots=newJArray()
            for i in countup(1,count,2): slots.add %(if i==count:27 else:54)
          placed.add %*{"request_id":order.field("id"),"status":order.field("status"),
            "requested_chests":order.field("count"),"placed_chest_blocks":blocks,
            "verified_container_slots":slots,"blocker":order.field("error"),"requested_text":source}
    result.context["requested_buildings"]=requested
    result.context["requested_chest_placements"]=placed
    var roads=newJArray()
    let rememberedRoads=settlement.field("roads")
    if rememberedRoads.kind==JObject:
      for id,road in rememberedRoads:
        roads.add %*{"id":id,"destination":road.field("destination"),"state":road.field("state"),"width":road.field("width")}
    result.context["roads"]=roads
    result.context["storage"]=memory.field("storage")
    result.context["shared_storage"]=memory.field("shared_storage")
    result.context["drop_off"]=memory.field("drop_off")
    result.context["farm"]=memory.field("farm")
  else: raise newException(ValueError,"unknown read tool")

proc wordForms(word: string): seq[string] =
  ## Possible singular and plural stems of one ID word. Both "axes" -> "axe"
  ## and "torches" -> "torch" are kept, because English plurals cannot be
  ## undone without knowing which stem is a real word.
  result.add word
  if word.len>3 and word.endsWith("ies"): result.add word[0..^4] & "y"
  if word.len>3 and word.endsWith("es"): result.add word[0..^3]
  if word.len>2 and word.endsWith("s") and not word.endsWith("ss"): result.add word[0..^2]

proc nameMatches(wanted, item: string): bool =
  ## True when every word of a requested name shares a singular or plural
  ## stem with some word of a registered item ID, so "axes" matches iron_axe
  ## and "seed" matches wheat_seeds.
  var itemForms: seq[seq[string]]
  for word in item.split('_'):
    if word.len>0: itemForms.add word.wordForms
  var words=0
  for word in wanted.toLowerAscii.split({'_', ' '}):
    if word.len==0: continue
    inc words
    let forms=word.wordForms
    if not itemForms.anyIt(it.anyIt(it in forms)): return false
  result=words>0

proc finishObservation*(observation: Observation, tick: int64): JsonNode =
  ## Distinguish verified quantities from incomplete observations.
  result=observation.context.copy()
  result["observed_at_tick"]= %tick
  if not result.field("ok").getBool or observation.queries.len==0: return
  if observation.request.name=="inspect_villagers":
    let seen=observation.answers[0]
    if seen.field("ok").getBool and seen.field("villagers").kind==JArray and
        seen.field("truncated").kind==JBool and seen.field("offers_known").kind==JBool:
      result=seen.copy()
      result["observed_at_tick"]= %tick
      result["complete"]= %(not seen["truncated"].getBool)
    else:
      result= %*{"ok":false,"complete":false,"villagers":nil,"offers_known":false,
        "offers":nil,"error":"villager observations are unavailable"}
    return
  if observation.request.name=="lookup_recipe":
    result=observation.answers[0].copy()
    if result.kind!=JObject or not result.field("ok").getBool:
      return %*{"ok":false,"complete":false,"error":"recipe data is unavailable"}
    result["observed_at_tick"]= %tick
    result["layout_requested"]= %observation.includeLayout
    result["ingredient_counts_per_operation"]= %true
    if result.field("recipes").kind!=JArray: raise newException(ValueError,"invalid recipe observation")
    for recipe in result["recipes"]:
      if recipe.field("slots").kind!=JArray: raise newException(ValueError,"recipe ingredients are unavailable")
      var ingredients=newJArray()
      var pattern=newJArray()
      for slot in recipe["slots"]:
        if slot.kind==JNull: pattern.add newJNull(); continue
        var index= -1
        for i in 0..<ingredients.len:
          if ingredients[i]["constraint"]==slot["constraint"]: index=i; break
        if index<0:
          index=ingredients.len
          let ingredient=slot.copy()
          ingredient["count"]= %0
          ingredients.add ingredient
        ingredients[index]["count"]= %(ingredients[index]["count"].getInt+1)
        pattern.add %index
      recipe["ingredients"]=ingredients
      if recipe.hasKey("width"): recipe["pattern"]=pattern
      let width=recipe.field("width").getInt
      let height=recipe.field("height").getInt
      if recipe.field("ingredients_complete").getBool and width>0 and height>0 and width*height==pattern.len:
        var used=initHashSet[char]()
        for ingredient in ingredients:
          var name=ingredient["constraint"].field("item").getStr
          let examples=ingredient.field("example_items")
          if name=="" and examples.kind==JArray and examples.len>0: name=examples[0].getStr
          let kind=name.split(':')[^1].split('_')[^1]
          var symbol=if kind.len>0:kind[0].toUpperAscii else:'?'
          if symbol notin {'A'..'Z'} or symbol in used:
            symbol='?'
            for candidate in 'A'..'Z':
              if candidate notin used: symbol=candidate; break
          used.incl symbol
          ingredient["symbol"]= %($symbol)
        let rows=newJArray()
        let symbols=newJArray()
        for row in 0..<height:
          let cells=newJArray()
          var text=""
          for column in 0..<width:
            let slot=recipe["slots"][row*width+column]
            cells.add(if slot.kind==JNull:newJNull() else:slot["constraint"].copy())
            text.add(if slot.kind==JNull:"." else:ingredients[pattern[row*width+column].getInt]["symbol"].getStr)
          rows.add cells
          symbols.add %text
        recipe["layout_rows"]=rows
        if '?' notin used: recipe["layout_symbols"]=symbols
      recipe.delete("slots")
      if not observation.includeLayout:
        for key in ["width","height","pattern","layout_rows","layout_symbols"]: recipe.delete(key)
        for ingredient in ingredients: ingredient.delete("symbol")
    return
  var complete=true
  if observation.request.name in StorageReads:
    let wanted=result["item"].getStr
    let pickaxeGroup=observation.request.name in [ChestReadTool,"inspect_shared_storage"] and wanted=="pickaxes"
    var registered=true
    if observation.itemValidation:
      let checked=observation.answers[^1]
      if not checked.field("ok").getBool or checked.field("registered_item").kind!=JBool:
        return %*{"ok":false,"complete":false,"item":wanted,"counts":nil,"error":"item registry validation is unavailable"}
      registered=checked["registered_item"].getBool
    if observation.queryKind=="inspectLoadedChests":
      let snapshot = try: fromJson($observation.answers[0],LoadedChestSnapshot)
        except CatchableError: LoadedChestSnapshot()
      if not snapshot.ok or snapshot.items.isNone or snapshot.observed_containers.get(-1)<0 or
          snapshot.complete.isNone:
        return %*{"ok":false,"complete":false,"error":"the server did not return the loaded chest inventories"}
      let items = snapshot.items.get()
      for _,qty in items:
        if qty<0:
          return %*{"ok":false,"complete":false,"error":"the server returned an invalid chest quantity"}
      if not registered:
        return %*{"ok":false,"complete":false,"invalid_query":true,"error":"ask for a specific item or pickaxes"}
      let checked=snapshot.observed_containers.get()
      let complete=snapshot.complete.get()
      var totals: OrderedTable[string,int64]
      if checked>0 or complete:
        if pickaxeGroup:
          var count=0.int64
          var breakdown: OrderedTable[string,int64]
          for id,qty in items:
            if qty>0:
              if qty>int64.high-count:
                return %*{"ok":false,"complete":false,"error":"the server returned an invalid chest quantity"}
              count+=qty
              breakdown[id]=qty
          totals["pickaxes"]=count
          result["item_breakdown"]=parseJson(toJson(breakdown))
        elif wanted=="seeds":
          for id,count in items:
            if id.endsWith("_seeds") and count>0: totals[id]=count
        elif wanted!="": totals[wanted]=items.getOrDefault(wanted)
        else: totals=items
      result["observed_containers"]= %checked
      result["complete"]= %complete
      let counts = parseJson(toJson(totals))
      result["known_counts"]=counts
      result["counts"]=if complete:counts else:newJNull()
      result["known_counts_scope"]= %"all loaded server chests"
      return
    # Unregistered names still read every container, so stacks whose real
    # registry IDs contain the requested words can be offered as candidates.
    var totals=newJObject()
    var matches=newJObject()
    var containers=newJArray()
    var observedCount,unobservedCount=0
    var unobservedByCategory=newJObject()
    var answersByPosition=initTable[string,JsonNode]()
    for i in 0..<observation.locations.len:
      if observedChest(observation.answers[i]):
        answersByPosition[positionKey(observation.queries[i])]=observation.answers[i]
    var changedConnections=initHashSet[string]()
    for key,answer in answersByPosition:
      let peer=positionKey(answer.field("chestPeer"))
      if answersByPosition.hasKey(peer) and positionKey(answersByPosition[peer].field("chestPeer"))!=key:
        changedConnections.incl key
        changedConnections.incl peer
    var countedInventories=initHashSet[string]()
    for i in 0..<observation.locations.len:
      let answer=observation.answers[i]
      let location=observation.locations[i]
      let query=observation.queries[i]
      var container= %*{"position":{"x":query["x"],"y":query["y"],"z":query["z"]},"storage_category":location.field("category"),
        "purpose":location.field("purpose"),"label":location.field("label")}
      let key=positionKey(query)
      let chestObserved=observedChest(answer)
      if query.hasKey("labelSide"):
        let label=answer.field("chestLabel")
        let known=chestObserved and answer.field("chestLabelObserved").getBool and label.kind in {JNull,JString}
        container["label_observed"]= %known
        container["label"]=if known:label else:newJNull()
      if not chestObserved or key in changedConnections:
        complete=false
        inc unobservedCount
        let category=location.field("category").getStr("unknown")
        unobservedByCategory[category]= %(unobservedByCategory.field(category).getInt+1)
        container["observed"]= %false
        container["contents"]= %"unknown"
        container["reason"]=if key in changedConnections:
            %"the chest connection changed while it was being checked"
          elif answer.field("status").getStr=="unloaded":
            %"the remembered chest or its registered other half is in an unloaded chunk"
          elif answer.field("status").getStr=="unshared_peer":
            %"the other half of this chest is not registered as shared"
          elif answer.field("status").getStr=="changed_peer":
            %"the other half of this chest no longer matches its registered identity or connection"
          elif answer.field("status").getStr=="unverified_registration":
            %"the remembered chest must be explicitly re-registered to verify its identity"
          elif answer.field("status").getStr=="changed_registration":
            %"the chest no longer matches its registered identity; re-register it if it is still shared"
          elif answer.field("status").getStr=="protected":
            %"the chest is locked or its loot has not been opened"
          elif answer.field("status").getStr=="unsupported_dimension":
            %"these storage registrations do not identify a dimension outside the Overworld"
          elif not answer.field("ok").getBool and "observation range" in answer.field("error").getStr:
            %"not observed: more than 24 blocks from the bot or in an unloaded chunk. This is not a pathfinding or reachability result."
          elif answer.field("ok").getBool and answer.field("block").getStr notin ["chest","trapped_chest"]:
            % ("no chest was observed at this remembered position; the block there is " & answer.field("block").getStr("unknown"))
          else: %"the game did not return this container's contents"
      else:
        let peer=positionKey(answer.field("chestPeer"))
        let inventoryKey=if peer=="": key else: min(key,peer)
        let counted=inventoryKey notin countedInventories
        if counted:
          countedInventories.incl inventoryKey
          inc observedCount
        if peer!="":
          container["other_half"]=answer["chestPeer"]
          container["included_in_totals"]= %counted
        container["observed"]= %true
        container["block"]=answer["block"]
        let id=storageIdentity(query)
        if id!="" and id==storageIdentity(answer): container["storageId"]= %id
        container["used_slots"]= %answer["items"].len
        container["total_slots"]=answer.field("containerSlots")
        if answer.field("containerSlots").kind==JInt:
          container["free_slots"]= %(answer["containerSlots"].getInt-answer["items"].len)
        var items=newJObject()
        for stack in answer["items"]:
          let item=stack["item"].getStr
          let count=stack["count"].getInt
          if count notin 1..64: raise newException(ValueError,"invalid observed stack quantity")
          if not registered:
            if wanted.nameMatches(item):
              items[item]= %(items.field(item).getInt+count)
              if counted: matches[item]= %(matches.field(item).getInt+count)
          elif wanted=="" or item==wanted or (pickaxeGroup and item in PickaxeIds):
            let key=if pickaxeGroup: wanted else: item
            items[key]= %(items.field(key).getInt+count)
            if counted: totals[key]= %(totals.field(key).getInt+count)
        if registered and wanted!="" and not items.hasKey(wanted): items[wanted]= %0
        container["items"]=items
      containers.add container
    result["complete"]= %complete
    result["observed_containers"]= %observedCount
    result["unobserved_containers"]= %unobservedCount
    result["unobserved_by_storage_category"]=unobservedByCategory
    result["storage_category_note"]= %"storage_category is the organizational role of a chest, not its block material; every container here is a chest unless block says otherwise."
    result["containers"]=containers
    if not registered:
      result["ok"]= %false
      result["invalid_query"]= %true
      result["error"]= %"unknown Minecraft item identifier"
      result["counts"]=newJNull()
      result["matching_observed_items"]=matches
      result["matching_scope"]= %("registered IDs of stacks observed in readable shared chests whose names contain '" &
        wanted & "'. Not a registry or tag search: other matching items may exist elsewhere" &
        (if complete: "." else: ", and unobserved chests are unknown."))
      result["recovery"]= %("Retry " & observation.request.name & " with one exact registry ID, or report each matching ID and count separately. Never merge them into one total or treat a missing match as zero.")
      return
    result["known_counts"]=totals
    result["known_counts_scope"]= %(if complete: "all remembered shared chests" else: "observed chests only; unobserved chests are unknown")
    if observedCount>0 and wanted!="" and not totals.hasKey(wanted): totals[wanted]= %0
    result["counts"]=if complete:totals.copy() else:newJNull()
  else:
    var planted,mature,unknown=0
    var ages=newJObject()
    var caneRoots,caneUpper,caneHarvestable,caneUnknown=0
    for i,answer in observation.answers:
      if observation.locations[i].field("crop").getStr=="sugar_cane":
        if observation.locations[i]["height"].getInt!=0: continue
        var readable=true
        for level in 0..2:
          if not observation.answers[i+level].field("ok").getBool: readable=false
        if not readable: inc caneUnknown; continue
        if answer.field("block").getStr=="sugar_cane":
          inc caneRoots
          if observation.answers[i+1].field("block").getStr=="sugar_cane":
            inc caneHarvestable
            inc caneUpper
            if observation.answers[i+2].field("block").getStr=="sugar_cane": inc caneUpper
        continue
      if not answer.field("ok").getBool:
        complete=false; inc unknown
      elif answer.field("block").getStr=="wheat":
        inc planted
        if answer.field("age").kind!=JInt or answer.field("maxAge").kind!=JInt:
          complete=false; inc unknown
        else:
          let age=answer["age"].getInt
          if age==answer["maxAge"].getInt: inc mature
          ages[$age]= %(ages.field($age).getInt+1)
    result["complete"]= %complete
    result["planted_wheat"]=if complete: %planted else: newJNull()
    result["mature_wheat"]=if complete: %mature else: newJNull()
    result["known_planted_wheat"]= %planted
    result["known_mature_wheat"]= %mature
    result["unknown_cells"]= %unknown
    result["age_histogram"]=ages
    if not result.field("wheat_remembered").getBool:
      result["planted_wheat"]=newJNull()
      result["mature_wheat"]=newJNull()
    let caneComplete=caneUnknown==0 and result.field("cane_remembered").getBool
    result["sugar_cane"]= %*{"complete":caneComplete,"unknown_stalks":caneUnknown,
      "known_planted_roots":caneRoots,"known_upper_blocks":caneUpper,
      "planted_roots":(if caneComplete: %caneRoots else:newJNull()),
      "upper_blocks":(if caneComplete: %caneUpper else:newJNull()),
      "harvestable_stalks":(if caneComplete: %caneHarvestable else:newJNull())}
