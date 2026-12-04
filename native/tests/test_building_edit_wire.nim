import
  std/[json, options],
  policy/building_edit_wire

let memory = %*{"mode":"stay","building_edits":{
  "actors":["00000000-0000-4000-8000-000000000010",42],
  "cells":{"0,70,0":"home|break|0","-2,71,3":{"retained_legacy":true}},
  "overflow":{"workshop":1,"historic":"unchanged"},"extension":{"owner":"player"}}}
let before = memory.copy()
var edits = readBuildingEdits(memory["building_edits"])
edits.noteEdit("0,70,0", "00000000-0000-4000-8000-000000000010", "home", "place", 8, 128)
edits.noteEdit("1,70,0", "00000000-0000-4000-8000-000000000011", "home", "break", 8, 128)
edits.noteOverflow("workshop")
memory.writeBuildingEdits("building_edits", edits)
let after = memory["building_edits"]
doAssert memory["mode"] == before["mode"]
doAssert after["actors"][1] == before["building_edits"]["actors"][1]
doAssert after["extension"] == before["building_edits"]["extension"]
doAssert after["cells"]["-2,71,3"] == before["building_edits"]["cells"]["-2,71,3"]
doAssert after["cells"]["0,70,0"].getStr == "home|place|0"
doAssert after["cells"]["1,70,0"].getStr == "home|break|2"
doAssert after["overflow"] == %*{"workshop":2,"historic":"unchanged"}
let footprint = readFootprint(%*{"x0":1.0,"x1":5,"y0":70,"y1":74,"z0":1,"z1":5})
doAssert footprint.get().covers(3, 74, 3)
doAssert footprint.get().covers(1, 72, 3)
doAssert not footprint.get().covers(3, 72, 3)
doAssert not footprint.get().covers(1, 75, 3)
