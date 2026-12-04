import std/[json, monotimes, os, sequtils, strutils, times], jsony, bridge, policy, folks, minecraftfacts
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  w.write(HeaderTick,ticks)
  policy.tick(w,a)
  while policy.pendingQueries()>0:
    let q=policy.takeQuery()
    doAssert q.kind=="recipe","unexpected physical query: " & q.kind
    policy.queryResult(q.id,q.folk,$(%*{"ok":true,"complete":true,"registered_item":false,"recipes":[]}))
let reference=parseJson(toJson(lookupMinecraftFact("How do I make a Nether portal?")))
doAssert reference["known"].getBool
for fact in reference["facts"]:
  doAssert fact["source"].getStr.startsWith("https://www.minecraft.net/")
doAssert not parseJson(toJson(lookupMinecraftFact("End portal")))["known"].getBool
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,71.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("")
policy.addFolk("PortalProbe",7)
step()
discard policy.evalLua("PortalProbe","update=function() end")
let dumpDir="chat-dumps/portal-knowledge-" & $getCurrentProcessId()
folks.start(dumpDir)
folks.addFolk("PortalProbe")
proc ask(message:string):string =
  ## Send the actual question and wait within the existing live-model response budget.
  let started=getMonoTime()
  folks.onChat("Observer",message)
  folks.reply("PortalProbe","Answer the player's question using its actual knowledge or world read tools.",message,false,true)
  while folks.pendingReplies()==0:
    doAssert getMonoTime()<started+initDuration(seconds=130),"actual production factual request did not finish"
    step()
    sleep(2)
  let response=folks.takeReply()
  result=response.text
  let transcript=readFile(getEnv("WAYFOLK_CHAT_DUMP_DIR",dumpDir)/response.trace)
  echo $(%*{"input":message,"reply":result,"error":response.isError,"elapsed_ms":(getMonoTime()-started).inMilliseconds,"trace":response.trace})
  doAssert not response.isError,result
  doAssert policy.evalLua("PortalProbe","#(memory.get('requests') or {})")=="0","information question created work"
  if "obsidian" notin message.toLowerAscii:
    doAssert "### Tool result: lookup_minecraft_fact" in transcript,"construction answer did not read the sourced reference"
let instructions=ask("How can I make a Nether portal?").toLowerAscii
for term in ["obsidian","flint"]: doAssert term in instructions,instructions
doAssert ["10","ten"].anyIt(it in instructions),instructions
doAssert ("2" in instructions or "two" in instructions) and ("3" in instructions or "three" in instructions),instructions
let notItem=ask("Can I craft a Nether portal item at a workbench?").toLowerAscii
doAssert ["no","not","can't","cannot","isn't"].anyIt(it in notItem),notItem
doAssert "obsidian" in notItem,notItem
let supply=ask("Do we already have enough obsidian to build one?").toLowerAscii
doAssert ["unknown","can't","cannot","don't","couldn't","unavailable","not observed","no shared storage"].anyIt(it in supply),supply
folks.requestQuiescence()
while not folks.quiescent(): sleep(1)
folks.requestStop()
while not folks.stopped(): sleep(1)
folks.shutdown()
policy.shutdown()
