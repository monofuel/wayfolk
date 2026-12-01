import
  std/[json, os, strutils],
  memories

const
  Alice="11111111-1111-1111-1111-111111111111"
  Bob="22222222-2222-2222-2222-222222222222"

let directory=getTempDir()/("wayfolk-memories-" & $getCurrentProcessId())
createDir(directory)

proc run(actor,tool:string,args:JsonNode,privateChannel=false,access=""):JsonNode =
  ## Exercise the persisted store through its public worker entrypoint.
  execute(directory,"Wayfarer",actor,if actor==Alice:"Alice" else:"Bob",privateChannel,access,tool,args,"forget this fact")

proc recall(actor=Alice,privateChannel=false):JsonNode =
  ## Reopen the canonical file for every read, just as a cold worker does.
  run(actor,"recall_memory",%*{"query":""},privateChannel)["facts"]

doAssert recall().len==0
let shared= %*{"key":"building supplies","value":"north chest","scope":"shared"}
try:
  discard run(Alice,"remember_fact",shared)
  doAssert false,"unrequested mutation was allowed"
except ValueError: discard
let saved=run(Alice,"remember_fact",shared,access="remember")
doAssert saved["durable"].getBool
doAssert recall(Bob)[0]["value"].getStr=="north chest"
discard run(Alice,"remember_fact",%*{"key":"visitor_meeting_point","value":"west door","scope":"shared"},access="remember")
doAssert run(Alice,"recall_memory",%*{"query":"visitor meeting point"})["facts"][0]["value"].getStr=="west door"
discard run(Alice,"forget_fact",%*{"key":"visitor_meeting_point","scope":"shared"},access="forget")
doAssert recall()[0]["source"].getStr=="Alice"
try:
  discard execute(directory,"Wayfarer",Alice,"Alice",false,"forget","forget_fact",
    %*{"key":"building supplies","scope":"shared"},"correct building supplies: west chest, not north chest")
  doAssert false,"a misclassified correction deleted the existing memory"
except ValueError: discard
doAssert recall()[0]["value"].getStr=="north chest"
discard run(Alice,"remember_fact",%*{"key":"Building Supplies","value":"west chest","scope":"shared"},access="remember")
doAssert recall().len==1
doAssert recall()[0]["value"].getStr=="west chest"
let privateFact= %*{"key":"secret","value":"hidden diamond chest","scope":"private"}
discard run(Alice,"remember_fact",privateFact,true,"remember")
doAssert recall().len==1
doAssert recall(Bob,true).len==1
doAssert recall(Alice,true).len==2
# A model proposing shared scope in private chat still persists a private fact
# owned by the authenticated sender; the response reports what was stored.
let beforePrivate=readFile(directory/"Wayfarer.json")
let privatelyTaught=run(Alice,"remember_fact",shared,true,"remember")
doAssert privatelyTaught["durable"].getBool
doAssert privatelyTaught["scope"].getStr=="private","private teaching escaped into shared scope"
doAssert readFile(directory/"Wayfarer.json")!=beforePrivate
var privateRecords=0
for fact in parseJson(readFile(directory/"Wayfarer.json"))["facts"]:
  if fact["key"].getStr.toLowerAscii=="building supplies":
    if fact["scope"].getStr=="shared": doAssert fact["value"].getStr=="west chest"
    else:
      doAssert fact["scope"].getStr=="private" and fact["owner"].getStr==Alice and fact["value"].getStr=="north chest"
      inc privateRecords
doAssert privateRecords==1
doAssert recall().len==1 and recall()[0]["value"].getStr=="west chest"
doAssert recall(Bob).len==1 and recall(Bob)[0]["value"].getStr=="west chest"
doAssert recall(Bob,true).len==1 and recall(Bob,true)[0]["scope"].getStr=="shared"
doAssert recall(Alice,true).len==3
# A repeated private correction updates the same private record.
doAssert run(Alice,"remember_fact",%*{"key":"Building Supplies","value":"south chest","scope":"shared"},true,"remember")["scope"].getStr=="private"
doAssert recall(Alice,true).len==3
doAssert recall()[0]["value"].getStr=="west chest"
doAssert run(Alice,"forget_fact",%*{"key":"building supplies","scope":"private"},true,"forget")["deleted"].getBool
doAssert recall(Alice,true).len==2
# Malformed scopes are still refused on either channel, without writing.
let beforeInvalid=readFile(directory/"Wayfarer.json")
for args in [%*{"key":"stash","value":"cave","scope":"everyone"},%*{"key":"stash","value":"cave"},
    %*{"key":"stash","value":"cave","scope":1}]:
  for privateChannel in [false,true]:
    try:
      discard run(Alice,"remember_fact",args,privateChannel,"remember")
      doAssert false,"invalid memory scope was accepted"
    except ValueError: discard
doAssert readFile(directory/"Wayfarer.json")==beforeInvalid
# A public turn still cannot write private memories.
try:
  discard run(Alice,"remember_fact",privateFact,false,"remember")
  doAssert false,"public turn wrote a private memory"
except ValueError: discard
doAssert readFile(directory/"Wayfarer.json")==beforeInvalid
try:
  discard run(Alice,"forget_fact",%*{"key":"secret","scope":"private"},access="forget")
  doAssert false,"public turn changed private memory"
except ValueError: discard
doAssert not run(Bob,"forget_fact",%*{"key":"Building Supplies","scope":"shared"},access="forget")["deleted"].getBool
doAssert recall().len==1
doAssert run(Alice,"forget_fact",%*{"key":"secret","scope":"private"},true,"forget")["durable"].getBool
doAssert recall(Alice,true).len==1
doAssert run(Alice,"forget_fact",%*{"key":"building supplies","scope":"shared"},access="forget")["deleted"].getBool
doAssert recall().len==0
doAssert not run(Alice,"forget_fact",%*{"key":"building supplies","scope":"shared"},access="forget")["deleted"].getBool
for i in 0..<128:
  discard run(Alice,"remember_fact",%*{"key": "fact " & $i,"value":"retained","scope":"shared"},access="remember")
let full=readFile(directory/"Wayfarer.json")
try:
  discard run(Alice,"remember_fact",shared,access="remember")
  doAssert false,"full store silently evicted a fact"
except ValueError: discard
doAssert readFile(directory/"Wayfarer.json")==full
writeFile(directory/"Wayfarer.json","broken json")
try:
  discard run(Alice,"remember_fact",shared,access="remember")
  doAssert false,"corrupt memory was overwritten"
except ValueError: discard
doAssert readFile(directory/"Wayfarer.json")=="broken json"
removeFile(directory/"Wayfarer.json")
writeFile(directory/"blocker","not a directory")
try:
  discard execute(directory/"blocker","Wayfarer",Alice,"Alice",false,"remember","remember_fact",shared)
  doAssert false,"failed write was acknowledged"
except OSError: discard
except IOError: discard
removeDir(directory)
