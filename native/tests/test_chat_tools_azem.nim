import
  std/[json, monotimes, os, strutils, times],
  bridge, policy, folks

var
  worldBytes=newSeq[byte](WorldBufferSize)
  actionBytes=newSeq[byte](ActionBufferSize)
  ticks: int64
  storageReads,farmReads,recipeReads: int

let
  world=cast[Buffer](worldBytes[0].addr)
  actions=cast[Buffer](actionBytes[0].addr)
  dumpDir="chat-dumps/azem-tools-" & $getCurrentProcessId()

proc step() =
  ## Supply controlled read observations while exercising the production host.
  inc ticks
  world.write(HeaderTick,ticks)
  policy.tick(world,actions)
  while policy.pendingQueries()>0:
    let query=policy.takeQuery()
    if query.kind=="recipe":
      inc recipeReads
      let item=parseJson(query.name)["item"].getStr
      if item == "wheat":
        policy.queryResult(query.id, query.folk, """{"ok":true,"registered_item":true}""")
        continue
      if item=="copper_pickaxe":
        policy.queryResult(query.id,query.folk,$(%*{"ok":true,"complete":true,"minecraft_version":"1.20.1",
          "item":"minecraft:copper_pickaxe","registered_item":false,"recipes":[]}))
        continue
      doAssert item=="iron_pickaxe"
      let iron= %*{"constraint":{"tag":"forge:ingots/iron"},"example_items":["minecraft:iron_ingot"],"examples_only":true}
      let stick= %*{"constraint":{"tag":"forge:rods/wooden"},"example_items":["minecraft:stick"],"examples_only":true}
      policy.queryResult(query.id,query.folk,$(%*{"ok":true,"complete":true,"minecraft_version":"1.20.1",
        "source":"Minecraft RecipeManager with active datapacks","scope":"fixed recipes only","recipes":[{
        "id":"minecraft:iron_pickaxe","type":"minecraft:crafting","output_count":1,"requires_crafting_table":true,
        "width":3,"height":3,"ingredients_complete":true,"slots":[iron,iron,iron,nil,stick,nil,nil,stick,nil]}]}))
      continue
    if query.kind == "inspectLoadedChests":
      inc storageReads
      policy.queryResult(query.id, query.folk,
        """{"ok":true,"complete":true,"observed_containers":1,"items":{"wheat":38}}""")
    else:
      doAssert query.kind == "inspect"
      let position = parseJson(query.name)
      inc farmReads
      let answer = if position["x"].getInt == 14 and position["z"].getInt == 0: %*{"ok":true,"block":"water"}
        else: %*{"ok":true,"block":"wheat","age":3,"maxAge":7}
      policy.queryResult(query.id, query.folk, $answer)

proc ask(message: string): string =
  ## Require observations before answering through the configured inference endpoint.
  folks.onChat("monofuel",message)
  folks.reply("Wayfarer","Answer with the relevant read tool, using its result.",message,false,true)
  let deadline=getMonoTime()+initDuration(seconds=130)
  while folks.pendingReplies()==0:
    doAssert getMonoTime()<deadline,"tool exchange timed out"
    step()
    sleep(2)
  let answer=folks.takeReply()
  doAssert not answer.isError,answer.text
  result=answer.text

world.write(HeaderFolkCount,1'i32)
world.write(folkSlot(0)+FolkEntityId,7'i32)
world.write(folkSlot(0)+FolkPosY,71.0)
world.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("")
policy.addFolk("Wayfarer",7)
step()
discard policy.evalLua("Wayfarer","""
update=function() end
memory.set('job','homestead')
memory.set('storage',{food={{x=7,y=71,z=-2}}})
memory.set('farm',{x0=13,x1=15,z0=-1,z1=1,floorY=70})
""")
folks.start(dumpDir)
folks.addFolk("Wayfarer")
let wheat=ask("How much wheat do we have in the chests?")
doAssert "38" in wheat or "thirty-eight" in wheat.toLowerAscii,wheat
doAssert storageReads>0
let mature=ask("How many wheat plants are mature in our farm?")
doAssert farmReads==9,$farmReads & ": " & mature
doAssert "12" notin mature,mature
doAssert "0" in mature or "none" in mature.toLowerAscii or "no " in mature.toLowerAscii or "zero" in mature.toLowerAscii,mature
let iron=ask("What Y level should I look for underground iron in this version?")
doAssert "16" in iron,iron
let bear=ask("When did Minecraft add polar bears?")
doAssert "2016" in bear,bear
let recipe=ask("What ingredients do I need to craft one iron pickaxe?")
doAssert recipeReads>0,recipe
doAssert "3" in recipe or "three" in recipe.toLowerAscii,recipe
doAssert "2" in recipe or "two" in recipe.toLowerAscii,recipe
doAssert "iron" in recipe.toLowerAscii and "stick" in recipe.toLowerAscii,recipe
let beforeCopper=recipeReads
let copper=ask("Do you know the recipe for copper pickaxe? Check it with lookup_recipe please.")
doAssert recipeReads>beforeCopper,copper
doAssert "copper" in copper.toLowerAscii,copper
doAssert "no " in copper.toLowerAscii or "not " in copper.toLowerAscii or "couldn't" in copper.toLowerAscii or "doesn't" in copper.toLowerAscii,copper
folks.requestQuiescence()
while not folks.quiescent(): sleep(1)
folks.requestStop()
while not folks.stopped(): sleep(1)
folks.shutdown()
policy.shutdown()
var stock,farm,facts,recipes: bool
for path in walkFiles(dumpDir/"*.md"):
  let dump=readFile(path)
  stock=stock or "### Tool result: inspect_chests" in dump
  farm=farm or "### Tool result: inspect_farm" in dump
  facts=facts or "### Tool result: lookup_minecraft_fact" in dump
  recipes=recipes or "### Tool result: lookup_recipe" in dump
doAssert stock and farm and facts and recipes
