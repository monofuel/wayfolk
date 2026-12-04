import
  std/[json, options, os, strutils],
  jsony, ../memories, memory_tool_wire,
  ../memories/store_wire

const
  Alice="11111111-1111-1111-1111-111111111111"
  Bob="22222222-2222-2222-2222-222222222222"

block typedStore:
  let wire = """{"schema":1,"writer_note":{"version":7},"facts":[
    {"key":"meeting point","value":"wait here","owner":"alice","source":"Alice","scope":"private","updatedAt":42,
      "location":{"x":2.5,"y":63.0,"z":-5.5,"observedTick":null,"source":"server","old_format":true}},
    {"key":"old point","value":"north","owner":"alice","source":"Alice","scope":"private",
      "location":{"x":"unknown","metadata":{"keep":true}},"updatedAt":"legacy"},
    {"key":"torch","value":"bring one","owner":"bob","source":"Bob","scope":"shared","location":null}]}"""
  let store = readFactStore(wire, 128)
  doAssert store.facts[0].place.fields.x.get() == 2.5
  doAssert store.facts[1].place.kind == legacyPlace and store.facts[1].place.presentObject
  doAssert store.facts[2].place.kind == nullSavedPlace
  doAssert parseJson(encodeFactStore(store)) == parseJson(wire)

let directory=getTempDir()/("wayfolk-memories-" & $getCurrentProcessId())
createDir(directory)

proc run(actor,tool:string,args:JsonNode,privateChannel=false):JsonNode =
  ## Exercise the persisted store through its public worker entrypoint.
  parseJson(toJson(execute(directory,"Wayfarer",actor,
    if actor==Alice:"Alice" else:"Bob",privateChannel,tool,$args)))

proc recall(actor=Alice,privateChannel=false):JsonNode =
  ## Reopen the canonical file for every read, just as a cold worker does.
  run(actor,"recall_memory",%*{"query":""},privateChannel)["facts"]

doAssert recall().len==0
let shared= %*{"key":"building supplies","value":"north chest","scope":"shared"}
try:
  discard run("unknown","remember_fact",shared)
  doAssert false,"a missing authenticated player was allowed to write"
except ValueError: discard
let saved=run(Alice,"remember_fact",shared)
doAssert saved["durable"].getBool
doAssert recall(Bob)[0]["value"].getStr=="north chest"
let storePath = directory / "Wayfarer.json"
var legacyStore = parseFile(storePath)
legacyStore["writer_note"] = %"a field from another writer"
legacyStore["facts"][0]["legacy_note"] = %"keep this metadata"
writeFile(storePath,$legacyStore)
let beforeRecall = readFile(storePath)
doAssert recall()[0]["value"].getStr=="north chest"
doAssert readFile(storePath)==beforeRecall
discard run(Alice,"remember_fact",%*{"key":"visitor_meeting_point","value":"west door","scope":"shared"})
let updatedStore = parseFile(storePath)
doAssert updatedStore["writer_note"] == legacyStore["writer_note"]
doAssert updatedStore["facts"][0]["legacy_note"] == legacyStore["facts"][0]["legacy_note"]
doAssert run(Alice,"recall_memory",%*{"query":"visitor meeting point"})["facts"][0]["value"].getStr=="west door"
discard run(Alice,"forget_fact",%*{"key":"visitor_meeting_point","scope":"shared"})
doAssert recall()[0]["source"].getStr=="Alice"
doAssert recall()[0]["value"].getStr=="north chest"
discard run(Alice,"remember_fact",%*{"key":"Building Supplies","value":"west chest","scope":"shared"})
doAssert recall().len==1
doAssert recall()[0]["value"].getStr=="west chest"
let privateFact= %*{"key":"secret","value":"hidden diamond chest","scope":"private"}
discard run(Alice,"remember_fact",privateFact, true)
doAssert recall().len==1
doAssert recall(Bob,true).len==1
doAssert recall(Alice,true).len==2
let partialPrivateQuery = %*{"query":"secret chest"}
doAssert run(Alice,"recall_memory",partialPrivateQuery,true)["facts"].len == 1
doAssert run(Alice,"recall_memory",partialPrivateQuery,false)["facts"].len == 0
doAssert run(Bob,"recall_memory",partialPrivateQuery,true)["facts"].len == 0
let path = directory / "Wayfarer.json"
let lookout = %*{"key":"lookout marker","value":"amethyst block","scope":"private"}
discard run(Alice, "remember_fact", lookout, true)
discard run(Bob, "remember_fact", lookout, true)
var withDuplicate = parseJson(readFile(path))
for saved in withDuplicate["facts"]:
  if saved["key"].getStr == "lookout marker" and saved["owner"].getStr == Alice:
    let copy = saved.copy()
    copy["key"] = %"lookout_marker"
    withDuplicate["facts"].add copy
    break
writeFile(path, $withDuplicate)
discard run(Alice, "remember_fact", %*{"key":"lookout_marker","value":"lapis block","scope":"private"}, true)
let ownLookout = run(Alice, "recall_memory", %*{"query":"lookout"}, true)["facts"]
doAssert ownLookout.len == 1 and ownLookout[0]["key"].getStr == "lookout marker"
doAssert ownLookout[0]["value"].getStr == "lapis block"
doAssert run(Alice, "forget_fact", %*{"key":"lookout_marker","scope":"private"}, true)["deleted"].getBool
doAssert run(Alice, "recall_memory", %*{"query":"lookout"}, true)["facts"].len == 0
doAssert run(Bob, "recall_memory", %*{"query":"lookout"}, true)["facts"][0]["value"].getStr == "amethyst block"
discard run(Bob, "forget_fact", %*{"key":"lookout marker","scope":"private"}, true)
# A model proposing shared scope in private chat still persists a private fact
# owned by the authenticated sender; the response reports what was stored.
let beforePrivate=readFile(directory/"Wayfarer.json")
let privatelyTaught=run(Alice,"remember_fact",shared, true)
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
doAssert run(Alice,"remember_fact",%*{"key":"Building Supplies","value":"south chest","scope":"shared"}, true)["scope"].getStr=="private"
doAssert recall(Alice,true).len==3
doAssert recall()[0]["value"].getStr=="west chest"
doAssert run(Alice,"forget_fact",%*{"key":"building supplies","scope":"private"}, true)["deleted"].getBool
doAssert recall(Alice,true).len==2
# Malformed scopes are still refused on either channel, without writing.
let beforeInvalid=readFile(directory/"Wayfarer.json")
for args in [%*{"key":"stash","value":"cave","scope":"everyone"},%*{"key":"stash","value":"cave"},
    %*{"key":"stash","value":"cave","scope":1}]:
  for privateChannel in [false,true]:
    try:
      discard run(Alice,"remember_fact",args,privateChannel)
      doAssert false,"invalid memory scope was accepted"
    except ValueError: discard
doAssert readFile(directory/"Wayfarer.json")==beforeInvalid
# A public turn still cannot write private memories.
try:
  discard run(Alice,"remember_fact",privateFact, false)
  doAssert false,"public turn wrote a private memory"
except ValueError: discard
doAssert readFile(directory/"Wayfarer.json")==beforeInvalid
try:
  discard run(Alice,"forget_fact",%*{"key":"secret","scope":"private"})
  doAssert false,"public turn changed private memory"
except ValueError: discard
doAssert not run(Bob,"forget_fact",%*{"key":"Building Supplies","scope":"shared"})["deleted"].getBool
doAssert recall().len==1
doAssert run(Alice,"forget_fact",%*{"key":"secret","scope":"private"}, true)["durable"].getBool
doAssert recall(Alice,true).len==1
doAssert run(Alice,"forget_fact",%*{"key":"building supplies","scope":"shared"})["deleted"].getBool
doAssert recall().len==0
doAssert not run(Alice,"forget_fact",%*{"key":"building supplies","scope":"shared"})["deleted"].getBool
for i in 0..<128:
  discard run(Alice,"remember_fact",%*{"key": "fact " & $i,"value":"retained","scope":"shared"})
let full=readFile(directory/"Wayfarer.json")
try:
  discard run(Alice,"remember_fact",shared)
  doAssert false,"full store silently evicted a fact"
except ValueError: discard
doAssert readFile(directory/"Wayfarer.json")==full
writeFile(directory/"Wayfarer.json","broken json")
try:
  discard run(Alice,"remember_fact",shared)
  doAssert false,"corrupt memory was overwritten"
except ValueError: discard
doAssert readFile(directory/"Wayfarer.json")=="broken json"
removeFile(directory/"Wayfarer.json")
writeFile(directory/"blocker","not a directory")
try:
  discard execute(directory/"blocker","Wayfarer",Alice,"Alice", false,"remember_fact",$shared)
  doAssert false,"failed write was acknowledged"
except OSError: discard
except IOError: discard
removeDir(directory)
