## Render paired, validated, bounded query volumes without a game client.
## Usage: site_view before.json after.json z -324 output.svg
import
  std/[algorithm, json, os, strformat, strutils, tables, xmltree]

type
  Pos = tuple[x,y,z:int]
  Meta = object
    present: bool
    world, buildId, luaBuildId, region, capturedAt: string
    tick: int64
  Sample = object
    blocks, light: Table[Pos,string]
    points: seq[Pos]
    meta: Meta

const
  Pitch = 60
  Paper = "#0d1827"
  Ink = "#ecf2f8"

proc shortHash(s: string): string =
  if s.len <= 8: s else: s[0 ..< 8]

proc metaLine(tag: string, m: Meta): string =
  if not m.present: return ""
  var parts: seq[string]
  if m.world.len > 0: parts.add m.world
  if m.capturedAt.len > 0: parts.add m.capturedAt
  if m.buildId.len > 0 or m.luaBuildId.len > 0:
    parts.add "build " & shortHash(m.buildId) & "/" & shortHash(m.luaBuildId)
  if m.tick > 0: parts.add "t=" & $m.tick
  if m.region.len > 0: parts.add m.region
  tag & ": " & parts.join(" · ")

proc sample(path: string): Sample =
  ## A missing block in a volume with complete light coverage represents air.
  let doc = parseFile(path)
  if doc.hasKey("meta") and doc["meta"].kind == JObject:
    let m = doc["meta"]
    result.meta = Meta(
      present: true,
      world: m{"world"}.getStr,
      buildId: m{"buildId"}.getStr,
      luaBuildId: m{"luaBuildId"}.getStr,
      region: m{"region"}.getStr,
      capturedAt: m{"capturedAt"}.getStr,
      tick: m{"tick"}.getBiggestInt
    )
  for key in ["blockLightRegion","region"]:
    for row in doc[key]:
      let
        p: Pos = (row["x"].getInt,row["y"].getInt,row["z"].getInt)
        name = row["block"].getStr
      if key == "blockLightRegion":
        doAssert p notin result.light and parseInt(name) in 0..15
        result.light[p] = name
        result.points.add p
      else:
        doAssert p in result.light and p notin result.blocks
        result.blocks[p] = name
  doAssert result.points.len > 0
  result.points.sort()

proc label(x,y,size:int,content:string,color=Ink): string =
  ## Escape all text and use only the block key or numeric coordinates.
  let safe = xmltree.escape(content)
  &"""<text x="{x}" y="{y}" font-family="DejaVu Sans" font-size="{size}" fill="{color}">{safe}</text>"""

proc main() =
  ## Use identical coordinates and highlight actual block changes only.
  let
    a = sample(paramStr(1))
    b = sample(paramStr(2))
    axis = paramStr(3)
    plane = parseInt(paramStr(4))
    first = a.points[0]
    last = a.points[^1]
    horizontal = if axis == "x": first.z else: first.x
    cols = (if axis == "x": last.z else: last.x)-horizontal+1
    rows = if axis != "y": last.y-first.y+1 else: last.z-first.z+1
    hasMeta = a.meta.present or b.meta.present
    metaExtra = if hasMeta: 42 else: 0
    panel = max(315,90+cols*Pitch)
    width = max(if hasMeta: 960 else: 0, panel*2+16)
    height = 177+metaExtra+rows*Pitch
  doAssert a.points == b.points and axis in ["z","y","x"]
  doAssert a.points.len == (last.x-first.x+1)*(last.y-first.y+1)*(last.z-first.z+1)
  var svg = &"""<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}"><rect width="100%" height="100%" fill="{Paper}"/>"""
  let title = if axis == "y": "Floor plan   Y = " else: "Vertical section   " & axis.toUpperAscii & " = "
  svg.add label(20,30,21,title & $plane)
  if hasMeta:
    let bLine = metaLine("Before", a.meta)
    let aLine = metaLine("After", b.meta)
    if bLine.len > 0: svg.add label(20, 50, 12, bLine, "#a3b5cb")
    if aLine.len > 0: svg.add label(20, 66, 12, aLine, "#a3b5cb")
  for idx,obs in [a,b]:
    let start = 64+panel*idx
    svg.add label(start,63+metaExtra,17,["Before","After"][idx],"#5fe7c7")
    svg.add label(start-48,89+metaExtra,13,if axis == "x": "Y / Z" elif axis == "z": "Y / X" else: "Z / X")
    for col in 0..<cols:
      svg.add label(start+col*Pitch+10,89+metaExtra,14,$(horizontal+col))
    for row in 0..<rows:
      let
        v = if axis != "y": last.y-row else: first.z+row
        top = 100+metaExtra+row*Pitch
      svg.add label(start-48,top+34,14,$v)
      for col in 0..<cols:
        let
          x = start+col*Pitch
          p: Pos =
            case axis
            of "x": (plane,v,first.z+col)
            of "z": (first.x+col,v,plane)
            else: (first.x+col,plane,v)
          name = obs.blocks.getOrDefault(p,"air")
          light = obs.light[p]
          changed = a.blocks.getOrDefault(p) != b.blocks.getOrDefault(p)
          edge = if changed: "#58f2ba" else: "#172534"
          fill = case name
            of "stone","andesite","granite","diorite": "#46576b"
            of "cobblestone": "#716277"
            of "dirt","grass_block": "#68513c"
            of "wheat","farmland": "#376b50"
            of "chest": "#97512a"
            of "wall_torch","torch": "#a45715"
            of "air": (if parseInt(light)<8: "#162334" else: "#404036")
            else: "#375068"
        svg.add &"""<rect x="{x}" y="{top}" width="57" height="57" rx="4" stroke="{edge}" stroke-width="2" fill="{fill}"/>"""
        let short = name.replace("cobblestone","cobble").replace("wall_torch","wall light").replace("grass_block","turf").replace("oak_wall_sign","oak sign")
        if short.len > 8:
          let parts = short.split("_")
          for index,part in parts:
            svg.add label(x+3,top+10+index*10,min(9,80 div max(1,part.len)),part)
        else:
          svg.add label(x+4,top+19,10,short)
        svg.add label(x+15,top+45,19,light,"#ffdf94")
  svg.add label(20,height-37,14,"Numbers show block light (0–15). Mint outlines mark block changes.")
  svg.add label(20,height-15,13,"Only the selected plane is shown. Check the adjacent lanes and actual walk separately.","#a3b5cb")
  writeFile(paramStr(5),svg & "</svg>")

when isMainModule: main()
