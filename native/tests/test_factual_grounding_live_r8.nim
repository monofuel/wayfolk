import
  std/[json, monotimes, os, sequtils, strutils, times],
  bridge, policy, folks, chattools

# Opt-in actual-provider check of the factual answer worker, not a main-world
# request or a replacement for conversational routing/physical acceptance.
var
  worldBytes=newSeq[byte](WorldBufferSize)
  actionBytes=newSeq[byte](ActionBufferSize)
  ticks:int64
  recipeReads:int
  storageReads:int
  changedRecipe=false
  failures:seq[string]
  retainedReplies:seq[JsonNode]
  retainedCursor:int
let
  world=cast[Buffer](worldBytes[0].addr)
  actions=cast[Buffer](actionBytes[0].addr)
  dumpDir="chat-dumps/recipe-grounding-" & $getCurrentProcessId()

if paramCount()>0:
  doAssert paramCount()==2 and paramStr(1)=="--receipts"
  for line in readFile(paramStr(2)).splitLines:
    if line.len>0: retainedReplies.add parseJson(line)
  doAssert retainedReplies.len==10,"expected the exact ten completed replies"

proc step() =
  ## Give the real observation path owned, explicit recipe fixtures.
  inc ticks
  world.write(HeaderTick,ticks)
  policy.tick(world,actions)
  while policy.pendingQueries()>0:
    let query=policy.takeQuery()
    if query.kind=="inspectSharedStorage":
      inc storageReads
      let location=parseJson(query.name)
      let response=case location["x"].getInt
        of 22: %*{"ok":true,"block":"chest","containerSlots":54,"items":[
          {"item":"bookshelf","count":2},{"item":"iron_helmet","count":1},
          {"item":"iron_chestplate","count":1},{"item":"iron_leggings","count":1},
          {"item":"iron_boots","count":1},{"item":"paper","count":30}]}
        of 13: %*{"ok":true,"block":"chest","containerSlots":54,"items":[]}
        else: %*{"ok":false,"error":"Owned isolated unavailable container fixture"}
      policy.queryResult(query.id,query.folk,$response)
      continue
    doAssert query.kind=="recipe","unexpected factual query: " & query.kind
    inc recipeReads
    let item=parseJson(query.name)["item"].getStr
    if item=="paper":
      policy.queryResult(query.id,query.folk,$(%*{"ok":true,"registered_item":true,"recipes":[]}))
      continue
    let stick= %*{"constraint":{"tag":"forge:rods/wooden"},"example_items":["minecraft:stick"],"examples_only":true}
    let plank= %*{"constraint":{"tag":"minecraft:planks"},"example_items":["minecraft:oak_planks"],"examples_only":true}
    let book= %*{"constraint":{"item":"minecraft:book"},"example_items":["minecraft:book"],"examples_only":true}
    var recipe:JsonNode
    if item=="ladder":
      # Same seven occupied slots as the retained live registry observation.
      recipe= %*{"id":"minecraft:ladder","width":3,"height":3,"output_count":3,
        "requires_crafting_table":true,"ingredients_complete":true,
        "slots":[stick,nil,stick,stick,stick,stick,stick,nil,stick]}
    else:
      doAssert item=="bookshelf",item
      recipe=if changedRecipe:
          # Explicit isolated datapack variant tests observation over memory.
          %*{"id":"fixture:bookshelf","width":2,"height":2,"output_count":2,
            "requires_crafting_table":false,"ingredients_complete":true,
            "slots":[plank,book,book,plank]}
        else:
          %*{"id":"minecraft:bookshelf","width":3,"height":3,"output_count":1,
            "requires_crafting_table":true,"ingredients_complete":true,
            "slots":[plank,plank,plank,book,book,book,plank,plank,plank]}
    policy.queryResult(query.id,query.folk,$(%*{"ok":true,"complete":true,
      "source":"Owned isolated recipe fixture; no world items or jobs",
      "recipes":[recipe]}))

proc verify(condition:bool,detail:string) =
  ## Retain every completed reply failure and fail the whole run after cleanup.
  if not condition:
    failures.add detail
    stderr.writeLine("factual check failed: " & detail)

proc ask(message:string):string =
  ## Use the unchanged configured production factual client and budgets.
  if retainedReplies.len>0:
    let row=retainedReplies[retainedCursor]
    inc retainedCursor
    doAssert row["input"].getStr==message,"receipt question/order mismatch"
    doAssert not row["error"].getBool and row["read_tool_results"].getInt>0
    echo $row
    return row["reply"].getStr
  let started=getMonoTime()
  let readsBefore=recipeReads+storageReads
  folks.onChat("FixtureObserver",message)
  folks.reply("RecipeProbe","Answer from the relevant read tool.",message,false,true)
  let deadline=started+initDuration(seconds=130)
  while folks.pendingReplies()==0:
    doAssert getMonoTime()<deadline,"factual worker did not return"
    step()
    sleep(2)
  let reply=folks.takeReply()
  let transcript=readFile(getEnv("WAYFOLK_CHAT_DUMP_DIR",dumpDir)/reply.trace)
  var readTools=0
  for tool in chattools.definitions():
    readTools+=transcript.count("### Tool result: " & tool["name"].getStr)
  result=reply.text
  echo $(%*{"input":message,"reply":result,"elapsed_ms":(getMonoTime()-started).inMilliseconds,
    "world_queries":recipeReads+storageReads-readsBefore,"read_tool_results":readTools,
    "changed_recipe":changedRecipe,"error":reply.isError})
  doAssert not reply.isError,result
  verify(readTools>0,"answer did not use any supported factual read tool: " & message)
  doAssert policy.evalLua("RecipeProbe","#(memory.get('requests') or {})")=="0"

proc quantityOnly(answer:string) =
  ## Counts must not acquire an unsolicited, unverifiable layout claim.
  let lower=answer.toLowerAscii
  for word in ["arrang","corner","center","centre","empty","grid","row","column"]:
    verify(word notin lower,"unrequested arrangement: " & answer)

proc compact(answer:string):string =
  ## Compare requested explicit row symbols without depending on prose style.
  for c in answer.toUpperAscii:
    if c notin {' ','\t','\r','\n','`'}: result.add c

proc namedChestEmpty(answer:string):bool =
  ## Do not let the zero inside 30 satisfy the named container's zero.
  let lower=answer.toLowerAscii
  "monofuel's stuff" in lower and
    ["no paper","none","zero","empty","0/54"].anyIt(it in lower)

doAssert not namedChestEmpty("Yes, monofuel's stuff has 30 paper")
doAssert not namedChestEmpty("Our shared storage is empty")
doAssert namedChestEmpty("No paper is in monofuel's stuff; that chest is empty.")

if retainedReplies.len==0:
  world.write(HeaderFolkCount,1'i32)
  world.write(folkSlot(0)+FolkEntityId,7'i32)
  world.write(folkSlot(0)+FolkPosY,71.0)
  world.write(folkSlot(0)+FolkOnGround,1'u8)
  policy.start("")
  policy.addFolk("RecipeProbe",7)
  step()
  discard policy.evalLua("RecipeProbe","update=function() end")
  discard policy.evalLua("RecipeProbe","memory.set('storage',{inbox={{x=22,y=71,z=1}},food={{x=7,y=71,z=-2}}}); memory.set('shared_storage',{{x=13,y=71,z=16,label=\"monofuel's stuff\"}})")
  discard policy.evalLua("RecipeProbe","memory.set('drop_off',{state='complete',x=22,y=71,z=1})")
  folks.start(dumpDir)
  folks.addFolk("RecipeProbe")

let ladder=ask("For one crafting operation, how many sticks do I spend and how many ladders do I receive?")
quantityOnly(ladder)
verify(("7" in ladder or "seven" in ladder.toLowerAscii) and
  ("3" in ladder or "three" in ladder.toLowerAscii),ladder)
let shelf=ask("For one bookshelf, give just the total planks and books needed.")
quantityOnly(shelf)
verify(("6" in shelf or "six" in shelf.toLowerAscii) and
  ("3" in shelf or "three" in shelf.toLowerAscii),shelf)
let ladderRows=ask("Show the current ladder recipe as three rows, using S for a stick and . for an empty slot. Separate rows with slashes.")
verify("S.S/SSS/S.S" in compact(ladderRows),ladderRows)
let shelfRows=ask("Show the current bookshelf recipe rows using P for planks and B for books, separated by slashes.")
verify("PPP/BBB/PPP" in compact(shelfRows),shelfRows)
changedRecipe=true
let changed=ask("The server recipe has changed. Check it again and show the current bookshelf rows with P for planks and B for books, separated by slashes.")
verify("PB/BP" in compact(changed) and "PPP/BBB/PPP" notin compact(changed),changed)

# The actual read pipeline derives capacity and incomplete/global quantities.
# These are explicitly owned fixtures, not main-world inventory observations.
let paper=ask("Where is the paper I asked for, and how much is there?")
verify("30" in paper or "thirty" in paper.toLowerAscii,paper)
for unasked in ["is full","chest full","sign says","labelled","labeled"]:
  verify(unasked notin paper.toLowerAscii,"invented/unasked container field: " & paper)
let capacity=ask("How much space is left in the Drop Off chest?")
verify("48" in capacity or "forty-eight" in capacity.toLowerAscii,capacity)
verify("is full" notin capacity.toLowerAscii,capacity)
let label=ask("What is written on the sign attached to the Drop Off chest?")
verify(["unknown","can't","cannot","couldn't","don't","not observed","not visible","no label"].anyIt(it in label.toLowerAscii),label)
let total=ask("How much paper is there across all of our shared storage? Can you establish an exact total?")
verify("30" in total or "thirty" in total.toLowerAscii,total)
verify(["unknown","incomplete","at least","can't","cannot","couldn't","not all","unavailable","unreadable","unobserved"].anyIt(it in total.toLowerAscii),total)
let personal=ask("Is any paper in the chest labelled monofuel's stuff, and does that mean all our shared storage is empty?")
# This question asks about one named container and the scope of its zero,
# not for a repeated count in another chest. The preceding total question
# still strictly requires the actual known 30 and incomplete-global qualifier.
verify(namedChestEmpty(personal),personal)
verify(["doesn't prove","does not prove","doesn't mean","does not mean","can't","cannot","incomplete","unavailable"].anyIt(it in personal.toLowerAscii),personal)

if retainedReplies.len==0:
  folks.requestQuiescence()
  while not folks.quiescent(): sleep(1)
  folks.requestStop()
  while not folks.stopped(): sleep(1)
  folks.shutdown()
  policy.shutdown()
else:
  doAssert retainedCursor==10
doAssert failures.len==0,failures.join("\n")
