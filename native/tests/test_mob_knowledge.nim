## Native test verifying LLM knowledgebase retrieval (`minecraftfacts.lookupMinecraftFact`)
## returns accurate, non-truncated sections for all upgraded Wayfolk mob-handling topics.

import
  std/[json, options, strutils],
  jsony,
  ../minecraftfacts

proc checkQuery(query, expectedSourceSubstr, expectedSnippet: string) =
  let raw = toJson(lookupMinecraftFact(query))
  let doc = parseJson(raw)
  doAssert doc{"ok"}.getBool(false), "lookup failed for query '" & query & "': " & raw
  doAssert doc{"known"}.getBool(false), "lookup returned known=false for query '" & query & "': " & raw
  doAssert doc{"facts"} != nil and doc["facts"].kind == JArray and doc["facts"].len > 0,
    "lookup returned empty facts for query '" & query & "': " & raw
  var foundSource = false
  var foundSnippet = false
  for f in doc["facts"]:
    let src = f{"source"}.getStr("").toLowerAscii()
    let body = f{"fact"}.getStr("")
    doAssert body.len > 40 and body.len <= 2048,
      "unexpected fact length (" & $body.len & ") for query '" & query & "' source=" & src
    if expectedSourceSubstr.toLowerAscii() in src:
      foundSource = true
      if expectedSnippet.toLowerAscii() in body.toLowerAscii():
        foundSnippet = true
  doAssert foundSource,
    "query '" & query & "' did not match expected source '" & expectedSourceSubstr & "'; got: " & raw
  doAssert foundSnippet,
    "query '" & query & "' matched source '" & expectedSourceSubstr &
    "' but missed expected content '" & expectedSnippet & "'; got: " & raw

proc main() =
  checkQuery("creeper chest salvage", "knowledge/mobs-and-combat.md#mob-proofing", "salvage_drops")
  checkQuery("warden", "knowledge/mobs-and-combat.md#warden", "sneak=true")
  checkQuery("shulker levitation", "knowledge/mobs-and-combat.md#warden", "shulkerbullet")
  checkQuery("corpse camper death recovery", "knowledge/mobs-and-combat.md#mob-proofing", "recover_death")
  checkQuery("piglin brute", "knowledge/mobs-and-combat.md#nether-mobs", "golden axes")
  checkQuery("spider overhang", "knowledge/mob-spawning-and-lighting.md#mob-proofing", "perimeter_wall")
  checkQuery("1x2 doorway", "knowledge/mob-spawning-and-lighting.md#player-bot-dimensions", "headroom")
  checkQuery("trident drowned", "knowledge/mobs-and-combat.md#skeletons", "trident")
  checkQuery("phantom", "knowledge/mobs-and-combat.md#phantoms", "overhead roof")
  checkQuery("iron golem friendly fire", "knowledge/mobs-and-combat.md#evokers", "iron golem")
  checkQuery("ravager", "knowledge/mobs-and-combat.md#evokers", "100 hp")
  checkQuery("combat potions water bucket fall save", "knowledge/mobs-and-combat.md#potions", "water_bucket")
  checkQuery("silverfish", "knowledge/mobs-and-combat.md#silverfish", "infested-stone")
  checkQuery("stray", "knowledge/mobs-and-combat.md#skeletons", "slowness")
  checkQuery("husk", "knowledge/mobs-and-combat.md#zombies", "hunger")
  checkQuery("zoglin", "knowledge/mobs-and-combat.md#silverfish", "knockback")
  checkQuery("totem", "knowledge/mobs-and-combat.md#totem", "totem_of_undying")
  checkQuery("crossbow", "knowledge/mobs-and-combat.md#totem", "loyalty")
  checkQuery("cobweb", "knowledge/mobs-and-combat.md#totem", "slice")
  checkQuery("nether bridge lava ledge", "knowledge/mobs-and-combat.md#narrow-bridges", "sneak=true")
  checkQuery("loyalty trident in flight", "knowledge/mobs-and-combat.md#narrow-bridges", "tridentinflight")
  checkQuery("ender pearl escape", "knowledge/mobs-and-combat.md#narrow-bridges", "ender_pearl")
  checkQuery("multi-bot co-op friendly fire", "knowledge/mobs-and-combat.md#multi-bot", "folkplayer")
  checkQuery("dragon breath area effect cloud", "knowledge/mobs-and-combat.md#multi-bot", "inharmcloud")
  checkQuery("wither boss armor phase", "knowledge/mobs-and-combat.md#multi-bot", "projectileimmune")
  checkQuery("end crystal blast range", "knowledge/mobs-and-combat.md#end-crystals", "8.0")
  checkQuery("ender dragon perched phase", "knowledge/mobs-and-combat.md#end-crystals", "issitting")
  checkQuery("multi-bot party escort formation", "knowledge/mobs-and-combat.md#end-crystals", "partycompanionrank")
  checkQuery("charged creeper blast power", "knowledge/mobs-and-combat.md#charged-creepers", "double blast power")
  checkQuery("hard mode wooden door zombie", "knowledge/mobs-and-combat.md#charged-creepers", "break down wooden doors")
  checkQuery("boat crossing drowned ambush", "knowledge/mobs-and-combat.md#charged-creepers", "cbdismount")

  # Verify full bundled docs remain readable directly too.
  let combatDoc = readBundledDoc("mobs-and-combat")
  doAssert combatDoc.isSome and "Warden" in combatDoc.get().content
  let spawnDoc = readBundledDoc("mob-spawning-and-lighting")
  doAssert spawnDoc.isSome and "perimeter_wall" in spawnDoc.get().content

  echo "PASS mob knowledgebase retrieval (31/31 topics + bundled docs)"

main()
