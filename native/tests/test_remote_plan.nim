import
  std/[json, options, tables, unittest],
  jsony, lua53, lua_values, remote_lua_wire, remote_runtime, remote_wire, remoteplan, storage_skills, structure_skills,
  observations/queries, remote_runtime/[lua_control, request_results]

proc nextRemote(code: string, history: JsonNode): JsonNode =
  ## Observe JSON only where the serialized round crosses the Lua adapter.
  fromJson(toJson(remoteplan.nextRemote(code, $history)), JsonNode)

proc remember(history, boundary, receipt: JsonNode) =
  ## Preserve the actual call and result at the continuation boundary.
  history.add %*{"call": boundary["call"], "receipt": receipt}

suite "Wayfolk remote Lua":
  test "controller decisions respect retained work and the original checkpoint":
    let awaiting = none(RemoteCheckpoint)
    let running = some(RemoteCheckpoint(id: "job", lease: "session", state: "running"))
    check remoteDecision(awaiting, RemoteWork(), "submit", "session", "job").start
    check not remoteDecision(awaiting, RemoteWork(pendingTransfer: true), "submit", "session", "job").start
    check not remoteDecision(running, RemoteWork(), "cancel", "other-session", "job").cancel
    check remoteDecision(running, RemoteWork(), "cancel", "session", "job").cancel
    check remoteDecision(running, RemoteWork(), "status", "session", "other-job").failure != ""
    check remoteCompletion(true, true, true, "", none(string)).state == "cancelled"
    check remoteCompletion(true, true, true, "", none(string)).blocked.isSome
    let target = RemotePosition(x: 10, y: 64, z: 10)
    check remoteWalkResult(target, target, true, true, none(string)).ok
    check not remoteWalkResult(target, RemotePosition(x: 10, y: 65, z: 10), true, true, none(string)).ok

  test "adaptive receipts precede legacy results across the existing host reply":
    let lua = newstate()
    require lua != nil
    defer: lua.close()
    lua.pushJson(%*{"id":"job","state":"running","history":[{"receipt":{"skill":"observe","ok":true}}],
      "results":[{"skill":"walk_to","ok":false,"reason":"path obstructed"}]})
    check parseJson(toJson(lua.readHostReply(-1))) == %*{"id":"job","state":"running","version":1,
      "results":[{"skill":"observe","ok":true},{"skill":"walk_to","ok":false,"reason":"path obstructed"}]}

  test "remote receipts distinguish fresh stock, unavailable stock and uncertain speech":
    let lua = newstate()
    require lua != nil
    defer: lua.close()
    lua.openlibs()
    lua.registerRemoteRuntime()
    require lua.compile("""
      local actor={x=2.5,y=64,z=3.1,onGround=true,health=18,look={x=3,y=64,z=4,face=1,block='chest'}}
      local empty=nativeRemoteObservation(actor,{items={}})
      assert(empty.ok and empty.inventoryKnown and #empty.inventory==0 and empty.onGround)
      assert(empty.position.x==2.5 and empty.health==18 and empty.look.face==1 and empty.look.block=='chest')
      local unavailable=nativeRemoteObservation(actor)
      assert(unavailable.ok and not unavailable.inventoryKnown and unavailable.inventory==nil)
      assert(not nativeRemoteObservation(actor,{items={true}}).inventoryKnown)
      local view=nativeRemoteObservation(actor,{items={
        {item='oak_log',slot=8,count=2,custom=true},{item='oak_log',slot=3,count=5,custom=false}}})
      assert(view.inventoryKnown and view.inventory[1].slot==8 and view.inventory[1].custom)
      assert(view.inventory[2].count==5 and view.inventory[2].custom==false)
      assert(nativeRemoteSpeechResult(nil).reason=='chat delivery was not confirmed')
      assert(nativeRemoteSpeechResult(false).reason=='chat is rate limited or unavailable')
      assert(nativeRemoteSpeechResult(true).ok and nativeRemoteSpeechResult(true).reason==nil)
      """, "remote observation and speech") == ""
    check lua.call(0, 0) == ""

  test "retained legacy and adaptive skills advance only after confirmed receipts":
    let lua = newstate()
    require lua != nil
    defer: lua.close()
    lua.openlibs()
    lua.registerRemoteRuntime()
    require lua.compile("""
      local original = {skill='walk_to',ok=true}
      local legacy = {steps={{skill='walk_to'},{skill='say'}}, results={original}, next=1, speaking=true}
      local first = nativeRemoteLeg(legacy)
      assert(first.kind=='legacy' and first.step.skill=='walk_to' and first.recorded==original)
      assert(nativeRecordRemoteLeg(legacy,first.recorded).clearRequest and legacy.next==2 and legacy.speaking==nil)
      assert(legacy.results[1]==original and nativeRemoteLeg(legacy).recorded==nil)
      assert(nativeRecordRemoteLeg(legacy,{skill='say',ok=false,reason='no delivery'}).stop)
      assert(legacy.blocked=='no delivery' and legacy.next==2)

      local batch = {code='return observe().ok', history={}, deadline=500, request=42}
      assert(nativeRemoteLeg(batch).kind=='interpret' and not nativeRemoteTimeToClean(batch,499))
      local call = {'observe'}
      batch.pending={call=call,step={skill='observe'}}
      assert(nativeRemoteLeg(batch).step.skill=='observe')
      local received = {skill='observe',ok=false,reason='temporarily unavailable'}
      local next = nativeRecordRemoteLeg(batch,received)
      assert(next.yieldAfter and next.clearRequest and not next.stop and batch.request==nil and batch.pending==nil)
      assert(#batch.history==1 and batch.history[1].call==call and batch.history[1].receipt==received)

      batch.request=42
      batch.pending={call={'gather_wood','oak',1},step={skill='gather_wood'}}
      local problem = nativeRecordRemoteLeg(batch,{skill='gather_wood',ok=false,reason='pickup pending'},false,true,false)
      assert(problem.stop and not problem.clearRequest and batch.request==42 and batch.blocked=='pickup pending')
      assert(#batch.history==2 and nativeRemoteTimeToClean(batch,500))
      batch.cancel=true
      assert(nativeRemoteLeg(batch).kind=='finished')
      batch.cleaning=true
      assert(not nativeRemoteTimeToClean(batch,501))
      """, "remote receipt checkpoint") == ""
    check lua.call(0, 0) == ""

  test "remote completion preserves partial effects and retained request custody":
    let lua = newstate()
    require lua != nil
    defer: lua.close()
    lua.openlibs()
    lua.registerRemoteRuntime()
    require lua.compile("""
      local step={skill='mine',item='raw_iron',count=3,destination='Workshop Chest'}
      local batch={request=71,keepRequest=true,event={recipient='owner'},next=1,results={},
        cancel=true,pending={step=step},steps={{skill='walk_to'}}}
      local request={id=71,status='working',stored={raw_iron=2}}
      assert(not nativeFinishRemoteBatch(batch,request,true,'nil',nil,nil,nil))
      local partial=batch.results[1]
      assert(batch.state=='cancelled' and batch.event==nil and batch.pending.step==step)
      assert(not partial.ok and partial.count==2 and partial.destination=='Workshop Chest')
      assert(batch.request==71 and batch.keepRequest and request.stored.raw_iron==2)
      request.stored.raw_iron=3
      assert(not nativeFinishRemoteBatch(batch,request,true,'nil',nil,nil,nil))
      assert(batch.results[1]==partial and partial.count==2)

      batch={request=71,event={},next=1,results={},steps={step}}
      assert(not nativeFinishRemoteBatch(batch,{id=72},false,'operation failed',nil,{},nil))
      assert(batch.results[1]==nil and batch.state=='blocked' and batch.blocked=='operation failed')
      assert(not nativeFinishRemoteBatch(batch,request,true,'nil',nil,nil,{}))
      assert(batch.results[1].count==3 and batch.blocked=='operation failed')
      batch.blocked=nil
      assert(nativeFinishRemoteBatch(batch,request,true,'nil',nil,nil,nil))
      assert(batch.state=='done' and batch.blocked==nil)
      """, "remote terminal request checkpoint") == ""
    check lua.call(0, 0) == ""

  test "remote intake keeps the exact craft item, count, destination and structure":
    let registry = {"shears": 1'i32, "chest": 2, "cobblestone": 3}.toTable()
    let craft = remoteCraftRequest("shears", 2, some("Tool Order"), registry).get()
    check craft.outputs == @[RemoteCraftOutput(item: "shears", count: 2)]
    check craft.destination == some("Tool Order")
    check remoteCraftRequest("double_chest", 1, none(string), registry).isNone
    check remoteCraftRequest("shears", 65, none(string), registry).isNone
    let spec = StructureSpec(shape: "pyramid", width: 5, height: 3, depth: 5)
    let structure = remoteStructureRequest(spec, "cobblestone", registry)
    check structure.request.get().structure == spec
    check structure.reason == ""
    check remoteStructureRequest(spec, "copper_pickaxe", registry).request.isNone
    check remoteStructureRequest(StructureSpec(shape: "wall", width: 3, depth: 3, height: 1),
      "cobblestone", registry).reason == "a wall needs a one-block thickness"

  test "remote request receipts keep the accepted quantity and destination across interruption":
    let lua = newstate()
    require lua != nil
    defer: lua.close()
    lua.openlibs()
    lua.registerRemoteRuntime()
    require lua.compile("""
      local mine={skill='mine',item='raw_iron',count=2,destination='Blue Crate'}
      local intake=nativeRemoteMiningRequest(mine,true,'explicit coordinates')
      assert(intake.kind=='mine_ore' and intake.unit=='items' and intake.family=='iron' and intake.count==2)
      assert(not intake.autoDiscover and intake.requestedDestination=='Blue Crate' and intake.locationSource=='explicit coordinates')
      assert(intake.minedBlocks==0 and next(intake.yield)==nil and next(intake.stored)==nil)
      assert(nativeRemoteMiningRequest(mine,false,nil).autoDiscover)
      assert(nativeRemoteMiningRequest({item='iron_ore',count=2},false,nil)==nil)
      local retry={status='blocked',error='bounded resource work segment ended',noProgress=0,retryAt=100}
      assert(nativeRemoteRetryWait(mine,retry,101,90)==10)
      assert(nativeRemoteRetryWait(mine,retry,100,90)==nil)
      assert(nativeRemoteRetryWait(mine,retry,101,100)==1)
      retry.noProgress=1
      assert(nativeRemoteRetryWait(mine,retry,101,90)==nil)
      local mined={status='done',yield={raw_iron=3},stored={raw_iron=1}}
      local partial=nativeRemoteRequestResult(mine,mined,'Ores & Metals',true)
      assert(partial.skill=='mine' and partial.item=='raw_iron' and partial.count==1)
      assert(not partial.ok and partial.destination=='Blue Crate' and partial.reason==nil)
      local incomplete=nativeRemoteRequestResult(mine,mined,'Ores & Metals',false)
      assert(not incomplete.ok and incomplete.reason=='the mined drops were not confirmed in storage')
      mined.stored.raw_iron=2
      assert(nativeRemoteRequestResult(mine,mined,'Ores & Metals',false).ok)
      assert(not nativeRemoteRequestResult(mine,mined,'Ores & Metals',true).ok)

      local craft={skill='craft',item='shears',count=2,destination='Tool Order'}
      local job={status='blocked',outputs={{delivered=1,unsupported='the table was removed'}}}
      local failed=nativeRemoteRequestResult(craft,job,'inbox',false)
      assert(not failed.ok and failed.count==1 and failed.reason=='the table was removed')
      assert(failed.destination=='Tool Order')
      local saved=nativeRemoteRequestResult(craft,job,'inbox',true)
      assert(saved.count==1 and saved.destination=='Tool Order' and not saved.ok and saved.reason==nil)
      job.status='done'
      job.outputs[1].delivered=2
      assert(nativeRemoteRequestResult(craft,job,'inbox',false).ok)
      assert(not nativeRemoteRequestResult(craft,nil,'inbox',true).ok)
      craft.destination=nil
      assert(nativeRemoteRequestResult(craft,job,nil,false).destination=='tools')

      local tree={skill='gather_wood',item='spruce_log',count=4}
      local timber=nativeRemoteRequestResult(tree,{status='done',wood={stored={spruce_log=4,oak_log=2}}},'wood',false)
      assert(timber.skill=='gather_wood' and timber.count==4 and timber.ok and timber.destination=='wood')

      local structure={skill='build_structure',shape='wall',material='cobblestone'}
      retry.error='some cobblestone is ready at the building site; more exposed stone is still needed'
      assert(nativeRemoteRetryWait(structure,retry,101,96)==4)
      assert(nativeRemoteRetryWait(mine,retry,101,96)==nil)
      local rows={status='blocked',error='no safe approach',structurePlan={placed=1,cells={{},{}}}}
      local wall=nativeRemoteRequestResult(structure,rows,nil,true)
      assert(wall.skill=='build_structure' and wall.shape=='wall' and wall.material=='cobblestone')
      assert(wall.placed==1 and wall.needed==2 and not wall.ok and wall.reason==nil)
      assert(nativeRemoteRequestResult(structure,rows,nil,false).reason=='no safe approach')
      rows.status,rows.error,rows.structurePlan.placed='done',nil,2
      assert(nativeRemoteRequestResult(structure,rows,nil,false).ok)
      """, "remote saved-request receipt") == ""
    check lua.call(0, 0) == ""

  test "runtime observations and skill receipts choose the next call":
    let program = """
      local before = observe()
      local logs = 0
      for _, stack in ipairs(before.inventory or {}) do
        if stack.item == "spruce_log" and stack.custom == false then
          logs = logs + stack.count
        end
      end
      if logs >= 8 then return true end
      local gathered = gather_wood("spruce", 8 - logs, "wood")
      if not gathered.ok then return false, gathered.reason end
      return walk_to(4, 64, 5).ok
    """
    let history = newJArray()
    let observation = nextRemote(program, history)
    check observation["call"] == %*["observe"]
    history.remember(observation, %*{"ok":true, "inventory":[
      {"item":"spruce_log","count":3,"custom":false},
      {"item":"spruce_log","count":20,"custom":true}]})
    let gather = nextRemote(program, history)
    check gather["step"] == %*{"skill":"gather_wood","item":"spruce_log","count":5,"destination":"wood"}
    history.remember(gather, %*{"ok":false, "reason":"the chest is full"})
    check nextRemote(program, history) == %*{"done":true,"reason":"the chest is full"}
    history[1]["receipt"] = %*{"ok":true,"count":5}
    let walk = nextRemote(program, history)
    check walk["step"]["x"].getFloat == 4
    history.remember(walk, %*{"ok":true})
    check nextRemote(program, history) == %*{"done":true,"reason":""}

  test "recorded calls must replay exactly before any new action":
    let history = %*[{"call":["observe"],"receipt":{"ok":true}}]
    expect ValueError: discard nextRemote("walk_to(1,2,3)", history)
    expect ValueError: discard nextRemote("return true", history)
    expect ValueError: discard nextRemote("observe(); error('Wayfolk skill boundary', 0)", history)

  test "older numeric encodings keep exact saved walk coordinates":
    let history = %*[{"call":["walk_to",4.0,64,5.25],"receipt":{"ok":true}}]
    check nextRemote("return walk_to(4, 64.0, 5.25).ok", history) == %*{"done":true,"reason":""}
    expect ValueError: discard nextRemote("return walk_to(4, 64.0, 5.5).ok", history)

  test "saved observations preserve the hit face and unknown stack metadata":
    let history = %*[{"call":["observe"],"receipt":{"skill":"observe","ok":true,"inventoryKnown":true,
      "look":{"x":1,"y":64,"z":5,"block":"spruce_log","face":4},
      "inventory":[{"slot":2,"item":"spruce_log","count":3}]}}]
    let program = """
      local view = observe()
      return view.ok and view.look.face == 4 and view.look.block == 'spruce_log' and
        view.inventory[1].count == 3 and view.inventory[1].custom == nil
      """
    check nextRemote(program, history) == %*{"done":true,"reason":""}

  test "policy tables resume observed receipts without changing the host wire":
    let lua = newstate()
    require lua != nil
    defer: lua.close()
    let receipts = %*[ {"call":["observe"],"receipt":{"ok":true,"inventoryKnown":true,
      "inventory":[],"position":{"x":4.25,"y":64,"z": -7.5},
      "look":{"x":4,"y":63,"z": -8,"block":"grass_block","face":1}}} ]
    lua.pushJson(receipts)
    let pending = remoteplan.nextRemote("""
      local view = observe()
      assert(view.inventoryKnown and #view.inventory == 0 and view.look.face == 1)
      walk_to(view.position.x, view.position.y, view.position.z)
      """, lua, 1)
    lua.pushRemoteRound(pending)
    check lua.toJson(-1) == %*{"step":{"skill":"walk_to","x":4.25,"y":64,"z": -7.5},
      "call":["walk_to",4.25,64,-7.5]}
    check lua.gettop() == 2
    lua.pushJson(%*{"id":"job","state":"running","results":[]})
    check parseJson(toJson(lua.readHostReply(-1))) == %*{"id":"job","state":"running","results":[],"version":1}
    lua.pushJson(%*{"id":"job","state":"done","results":[{"ok":true,"inventory":[]}]})
    check parseJson(toJson(lua.readHostReply(-1))) ==
      %*{"id":"job","state":"done","results":[{"ok":true,"inventory":[]}],"version":1}

  test "the controller has neither host capabilities nor policy globals":
    for name in ["debug", "os", "io", "load", "loadfile", "require", "package",
        "coroutine", "pcall", "xpcall", "memory", "me", "mineAt"]:
      discard nextRemote("assert(" & name & " == nil); gather_wood('oak', 1, 'wood')", newJArray())

  test "runaway scripts and invalid calls fail before the next action":
    for source in ["while true do end", "gather_wood('oak',0,'wood')",
        "gather_wood('spruce',8,' ')", "observe('someone else')",
        "walk_to(0/0,64,0)", "say('/op player')", "error({})", ""]:
      expect ValueError: discard nextRemote(source, newJArray())
    let bounded = "for i=1,9 do observe() end"
    let history = newJArray()
    for i in 1..8:
      history.remember(nextRemote(bounded, history), %*{"ok":true})
    expect ValueError: discard nextRemote(bounded, history)

  test "craft and wood preserve an explicit loaded chest title":
    let ordinary = nextRemote("gather_wood('spruce', 8)", newJArray())
    check not ordinary["step"].hasKey("destination")
    for source in ["gather_wood('spruce', 8, 'Timber Drop')", "craft('chest', 1, 'Timber Drop')"]:
      check nextRemote(source, newJArray())["step"]["destination"].getStr() == "Timber Drop"
    let
      ordinaryChest = BlockPosition(x: 2, y: 64)
      namedChest = BlockPosition(x: 26, y: 64)
      chests = @[ObservedChest(cell: ordinaryChest), ObservedChest(cell: namedChest, labels: @["Timber Drop"])]
    check chestDestinations(chests, 0.5, 64, 0.5, "Wood", "") == @[ordinaryChest, namedChest]
    check chestDestinations(chests, 0.5, 64, 0.5, "Wood", "Timber Drop chest") == @[namedChest]
    check chestDestinations(chests, 0.5, 64, 0.5, "Wood", "Other").len == 0

  test "descriptive signs organize default deliveries and explicit labels stay exact":
    let
      nearby = BlockPosition(x: 2, y: 64, z: 0)
      metals = BlockPosition(x: 31, y: 64, z: 0)
      observed = @[ObservedChest(cell: nearby, labels: @["Wood"]),
        ObservedChest(cell: metals, labels: @["Metals & Fuel"])]
    check storageLabelCategory("Ironwood") == ""
    check chestDestinations(observed, 0.5, 64, 0.5, "Ores & Metals", "") == @[metals, nearby]
    check chestDestinations(observed, 0.5, 64, 0.5, "Ores & Metals", "Iron Order").len == 0
    check chestDestinations(observed, 0.5, 64, 0.5, "Wood", "", some(metals)) == @[metals]
    check chestDestinations(observed, 0.5, 64, 0.5, "Wood", "", some(BlockPosition(x: 99))).len == 0

  test "mining and structure calls carry exact validated arguments":
    let mined = nextRemote("mine('diamond', 3)", newJArray())
    check mined["step"] == %*{"skill":"mine","item":"diamond","count":3}
    check mined["call"] == %*["mine","diamond",3]
    let built = nextRemote("build_structure('wall', 5, 3, 1, 'cobblestone', 10, 64, -4)", newJArray())
    check built["step"] == %*{"skill":"build_structure","shape":"wall","width":5,"height":3,
      "depth":1,"material":"cobblestone","x":10,"y":64,"z": -4}
    check built["call"] == %*["build_structure","wall",5,3,1,"cobblestone",10,64,-4]
    let history = newJArray()
    history.remember(built, %*{"ok":true,"placed":15,"needed":15})
    check nextRemote("return build_structure('wall', 5, 3, 1, 'cobblestone', 10, 64, -4).ok", history) ==
      %*{"done":true,"reason":""}
    for source in ["mine('diamond', 0)", "mine('diamond', 65)", "mine('Diamond', 1)", "mine('diamond')",
        "mine('diamond', 1.5)", "build_structure('house', 5, 3, 5, 'oak_planks', 0, 64, 0)",
        "build_structure('wall', 10, 3, 1, 'cobblestone', 0, 64, 0)",
        "build_structure('wall', 5, 3, 2, 'cobblestone')",
        "build_structure('platform', 5, 2, 5, 'cobblestone')",
        "build_structure('pyramid', 4, 2, 4, 'cobblestone')",
        "build_structure('wall', 5, 3, 1, 'cobblestone', 0.5, 64, 0)",
        "build_structure('wall', 5, 3, 1, 'cobblestone', 0, 400, 0)",
        "build_structure('wall', 5, 3, 1, 'cobblestone', 0, 64)"]:
      expect ValueError: discard nextRemote(source, newJArray())
