## Receipt geometry and public/private visibility from the anonymized captured
## regression fixture. Pure observation path; no model or game process.
import std/[json,os,strutils], chattools, observations, fixture_observation
const Alice="00000000-0000-0000-0000-00000000000a"
const Bob="00000000-0000-0000-0000-00000000000b"
const Captured="grounding_r4_captured.json"
proc settlementRead(memory: JsonNode, recipient: string): JsonNode =
  ## The inspect_settlement result a chat channel receives.
  let request = ToolRequest(id: 1, folk: "Wayfarer", name: "inspect_settlement", arguments: "{}", recipient: recipient)
  let observation = beginFixtureObservation(request, memory, newJArray(), newJNull(), 766558)
  doAssert observation.queries.len == 0
  result = parseJson(finishObservation(observation, 766558))
  doAssert ($result).len <= MaxToolResultBytes

proc entry(list: JsonNode, key: string, value: JsonNode): JsonNode =
  ## The list element whose field equals a value.
  for item in list:
    if item{key} == value: return item

proc capturedReceipts() =
  ## The actual double chest and the unfinished cobblestone building.
  let fixture = parseJson(readFile(currentSourcePath().parentDir / Captured))
  doAssert fixture["label"].getStr.startsWith("CAPTURED FROM ACTUAL RECEIPTS")
  let memory = fixture["memory"]
  let public = settlementRead(memory, "")
  let chest = public["requested_chest_placements"].entry("request_id", %28)
  doAssert chest != nil, $public
  doAssert chest["status"].getStr == "done" and chest["requested_chests"].getInt == 2
  doAssert chest["placed_chest_blocks"] == %*[{"x": -40, "y": 69, "z": 7}, {"x": -39, "y": 69, "z": 7}], $chest
  doAssert chest["verified_container_slots"] == %*[54], $chest
  let building = public["requested_buildings"].entry("request_id", %30)
  doAssert building != nil, $public
  doAssert building["requested_material"].getStr == "cobblestone" and building["status"].getStr == "blocked"
  doAssert not building["finished"].getBool and building["registered_state"].kind == JNull
  doAssert building["building_id"].getStr == "requested_store_30"
  doAssert "existing block" in building["blocker"].getStr
  # The completed shed is wooden; an adopted house's placeholder plan is unknown.
  doAssert public["buildings"].entry("id", %"storage_shed")["shell_material"].getStr == "spruce_planks"
  doAssert public["buildings"].entry("id", %"human_home")["shell_material"].kind == JNull
  doAssert public["buildings"].entry("id", %"requested_store_30") == nil
  # Crafting-only orders are neither placements nor buildings.
  for id in 23..27:
    doAssert public["requested_chest_placements"].entry("request_id", %id) == nil
    doAssert public["requested_buildings"].entry("request_id", %id) == nil

  # A private placement is visible only on its own channel.
  let scoped = memory.copy()
  scoped["requests"].add %*{"id": 31, "kind": "place_chests", "status": "queued", "count": 2, "recipient": Alice,
    "actor": Alice, "source": {"text": "place two chests in my secret room"}}
  doAssert settlementRead(scoped, "")["requested_chest_placements"].entry("request_id", %31) == nil
  doAssert settlementRead(scoped, Bob)["requested_chest_placements"].entry("request_id", %31) == nil
  let own = settlementRead(scoped, Alice)["requested_chest_placements"].entry("request_id", %31)
  doAssert own != nil and own["placed_chest_blocks"].kind == JNull and own["verified_container_slots"].kind == JNull, $own


capturedReceipts()
echo "Captured receipt geometry and public/private visibility preserved."
