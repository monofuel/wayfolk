## Project matched live regions at standing eye height. Schematic material
## swatches only. Supply shape observations from inspect in each volume.
import
  std/[algorithm,json,math,os,strformat,strutils]

type
  Pos = tuple[x,y,z:int]
  Point = tuple[x,y,z:float]
  View = object
    eye: Point
    side,forward: float

proc project(v: View, p: Point): string =
  ## A Wide horizontal viewing angle, looking toward negative Z at yaw zero.
  let
    dx = p.x-v.eye.x
    dz = p.z-v.eye.z
    depth = max(0.025,dx*v.side-dz*v.forward)
    u = 400 + 350*(dx*v.forward+dz*v.side)/depth
    w = 279 - 350*(p.y-v.eye.y)/depth
  $round(u,1) & "," & $round(w,1) & " "

proc tile(v: View, p: Pos, name,shape: string): string =
  ## Show observed path height, slab and door profile. Dark edges show voxel boundaries.
  var
    x = float(p.x)
    y = float(p.y)
    z = float(p.z)
    a = x+1
    b = y+1
    c = z+1
  let colors = case name
    of "cobblestone","cobblestone_slab": ["#a9b0b9","#838c9a","#656e7f"]
    of "oak_planks","oak_fence": ["#ceb17e","#b89460","#8b7049"]
    of "crafting_table": ["#be8650","#955d33","#704120"]
    of "oak_log","spruce_log": ["#b48b58","#765339","#523c31"]
    of "oak_door","spruce_door": ["#f5bf74","#cc883e","#9e642c"]
    of "grass_block": ["#7da259","#856043","#694a39"]
    of "dirt_path": ["#bc9e65","#906b49","#78563c"]
    of "bookshelf": ["#ba9067","#995854","#854338"]
    of "enchanting_table": ["#bf4965","#302345","#291e40"]
    of "chest": ["#efa851","#bf793e","#86552b"]
    of "dirt": ["#99734f","#866142","#684933"]
    of "torch","wall_torch": ["#fff1ac","#ffc353","#ffac33"]
    of "snow": ["#eff6ff","#c4d5e3","#a5b6ce"]
    of "spruce_fence","spruce_planks","spruce_slab": ["#b28960","#936a45","#714c34"]
    of "grass","tall_grass": return ""
    of "spruce_wall_sign","oak_wall_sign": ["#d5b481","#b47942","#885739"]
    else: ["#7c8790","#66707d","#525861"]
  if name == "enchanting_table": b -= 0.25
  elif name == "snow": b -= 0.875
  elif name.endsWith("_wall_sign"):
    case shape
    of "north": z += 0.875
    of "south": c -= 0.875
    of "east": a -= 0.875
    of "west": x += 0.875
    else:
      # Older snapshots have no facing data. Only locate the fixture.
      x += 0.4
      a -= 0.4
      z += 0.4
      c -= 0.4
    y += 0.25
    b -= 0.25
  elif name.endsWith("_slab"):
    doAssert shape in ["bottom","top","double"], "missing slab inspection"
    if shape == "bottom": b -= 0.5
    if shape == "top": y += 0.5
  elif name.endsWith("_door"):
    case shape
    of "closed-north": z += 0.8125
    of "closed-south": c -= 0.8125
    of "closed-west": x += 0.8125
    of "closed-east": a -= 0.8125
    else: raise newException(ValueError,"need observed closed door facing")
  elif name == "dirt_path": b -= 0.0625
  elif name.endsWith("torch") or name.endsWith("_fence"):
    x += 0.41
    z += 0.41
    a -= 0.41
    c -= 0.41
    if name.endsWith("torch"): b -= 0.375
  template face(points: array[4,Point], color:string) =
    var line = ""
    for corner in points: line.add v.project(corner)
    result.add """<polygon points="""" & line & """" fill="""" & color & """" stroke="#242939" stroke-opacity=".44" stroke-width="1"/>"""
  if v.eye.x < x or v.eye.x > a:
    let xx = if v.eye.x < x: x else: a
    face([(xx,y,z),(xx,b,z),(xx,b,c),(xx,y,c)],colors[2])
  if v.eye.z < z or v.eye.z > c:
    let zz = if v.eye.z < z: z else: c
    face([(x,y,zz),(a,y,zz),(a,b,zz),(x,b,zz)],colors[1])
  if v.eye.y > b or v.eye.y < y:
    let yy = if v.eye.y > b: b else: y
    face([(x,yy,z),(a,yy,z),(a,yy,c),(x,yy,c)],colors[0])

proc render(v: View, doc: JsonNode): string =
  ## Order entire voxel layers back to front from the camera's grid cell.
  var cells: seq[tuple[rank:int,p:Pos,name:string]]
  for row in doc["region"]:
    let
      p: Pos = (row["x"].getInt,row["y"].getInt,row["z"].getInt)
      dx = p.x.float+0.5-v.eye.x
      dz = p.z.float+0.5-v.eye.z
      rank = abs(p.x-floor(v.eye.x).int)+abs(p.z-floor(v.eye.z).int)+abs(p.y-floor(v.eye.y).int)
    if dx*v.side-dz*v.forward > 0.0:
      cells.add (rank,p,row["block"].getStr)
  cells.sort(SortOrder.Descending)
  for (_,p,name) in cells:
    let key = &"{p.x},{p.y},{p.z}"
    result.add v.tile(p,name,doc{"shapes",key}.getStr)

proc main() =
  ## Inputs are the two site_view volumes, X/Y/Z eye, heading degrees and output SVG.
  let
    angle = degToRad(parseFloat(paramStr(6)))
    v = View(eye:(parseFloat(paramStr(3)),parseFloat(paramStr(4)),parseFloat(paramStr(5))),
      side:sin(angle),forward:cos(angle))
    a = parseFile(paramStr(1))
    b = parseFile(paramStr(2))
  doAssert a["blockLightRegion"].len > 0 and a["blockLightRegion"].len == b["blockLightRegion"].len
  var svg = """<svg xmlns="http://www.w3.org/2000/svg" width="1624" height="612" font-family="DejaVu Sans"><rect width="100%" height="100%" fill="#101c2b"/>"""
  for i,doc in [a,b]:
    let
      x = 8+i*808
      caption = ["Before","After"][i]
    svg.add &"""<text fill="#aff3d6" font-size="20" x="{x}" y="30">{caption}</text><svg x="{x}" y="44" width="800" height="514" overflow="hidden"><rect width="100%" height="100%" fill="#aec7dc"/>"""
    svg.add v.render(doc)
    svg.add "</svg>"
  svg.add &"""<text fill="#deecff" font-size="17" x="16" y="590">Eye {v.eye.x}, {v.eye.y}, {v.eye.z}   ·   Matched block geometry   ·   Fence posts only, simplified fixtures and snow depth   ·   Plain blue beyond survey</text></svg>"""
  writeFile(paramStr(7),svg)

when isMainModule: main()
