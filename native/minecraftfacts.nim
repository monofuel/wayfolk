import
  std/[algorithm, json, os, staticos, strutils],
  boundedjson

const
  OreSource = "https://www.minecraft.net/en-us/article/caves---cliffs--part-ii-out-today-java"
  BearSource = "https://www.minecraft.net/en-us/article/mob-menagerie--polar-bear"
  PortalSource = "https://www.minecraft.net/en-us/article/visit-nether-"
  PortalShapeSource = "https://www.minecraft.net/en-us/article/jazz-up-your-nether-portal"
  PortalIgnitionSource = "https://www.minecraft.net/en-us/article/flint-and-steel"
  LookupToolName* = "lookup_minecraft_fact"
  MaxQueryBytes = 256
  MaxSectionBytes = 2048
  MaxMatches = 2
  WordSeparators = {'\0'..'\255'} - {'a'..'z', '0'..'9'}

type Section = object
  heading, source, body: string
  titleTerms, bodyTerms: seq[string]

proc terms(text: string): seq[string] =
  ## Normalize distinct topic words without counting prose and edition labels.
  for word in text.toLowerAscii.split(WordSeparators):
    if word.len < 3 or word in ["about", "and", "are", "can", "could", "does", "edition",
        "for", "from", "how", "into", "java", "minecraft", "not", "the", "their", "them",
        "then", "this", "use", "was", "what", "when", "where", "which", "will", "with", "would", "you", "your"]:
      continue
    let term = if word.len > 3 and word.endsWith("s") and not word.endsWith("ss"): word[0..^2] else: word
    if term notin result: result.add term

proc section(path, heading, text: string): Section =
  ## Make one Markdown heading independently retrievable by topic and source.
  result.heading = heading
  result.body = text.strip
  if result.body.len > MaxSectionBytes:
    raise newException(ValueError, path & " section is too long; split the heading " & heading)
  if heading != "":
    var slug: seq[string]
    for word in heading.toLowerAscii.split(WordSeparators):
      if word != "": slug.add word
    result.source = path & "#" & slug.join("-")
  result.titleTerms = heading.terms
  result.bodyTerms = result.body.terms

proc bundledSections(): seq[Section] {.compileTime.} =
  ## Embed only flat regular Markdown files; never read the runtime filesystem.
  let root = currentSourcePath().parentDir.parentDir / "knowledge"
  var paths: seq[string]
  for (kind, path) in staticWalkDir(root, relative = true):
    if kind == pcFile and path.endsWith(".md"): paths.add path
  paths.sort()
  doAssert paths.len in 1..32, "expected checked-in Markdown pages directly under knowledge/"
  for file in paths:
    let path = "knowledge/" & file
    let text = staticRead(root / file)
    doAssert text.len <= 64 * 1024, "knowledge page too large: " & path
    var heading, body: string
    for line in text.splitLines:
      if line.startsWith("## ") or line.startsWith("### "):
        if heading != "" and body.strip != "": result.add section(path, heading, body)
        heading = line[(line.find(' ') + 1)..^1].strip
        body = ""
      elif heading != "":
        body.add line & "\n"
    if heading != "" and body.strip != "": result.add section(path, heading, body)
  doAssert result.len in 1..256, "expected a bounded set of Markdown sections in knowledge/"

const Sections = bundledSections()

proc appendSections(facts: JsonNode, query: string) =
  ## Rank headings above incidental text and return only the best short excerpts.
  let queryTerms = query.terms
  var matches: seq[tuple[score, index: int]]
  for index, note in Sections:
    var score = 0
    for word in queryTerms:
      if word in note.titleTerms: score += 4
      elif word in note.bodyTerms: inc score
    if score >= 2: matches.add (score, index)
  matches.sort(proc (a, b: tuple[score, index: int]): int =
    result = cmp(b.score, a.score)
    if result == 0: result = cmp(a.index, b.index))
  for i in 0..<min(matches.len, MaxMatches):
    let note = Sections[matches[i].index]
    facts.add %*{"topic": note.heading, "fact": note.body, "source": note.source}

proc lookupMinecraftFact*(query: string): JsonNode =
  ## Retrieve version-scoped reference notes with their primary sources.
  if query.len > MaxQueryBytes:
    return %*{"ok":false,"error":"reference query exceeds 256 bytes"}
  let plain=query.toLowerAscii
  var facts=newJArray()
  if "portal" in plain and ("nether" in plain or "obsidian" in plain):
    facts.add %*{"topic":"Nether portal construction","kind":"world construction, not an inventory crafting recipe",
      "fact":"Build a vertical regular-obsidian frame around an empty opening 2 blocks wide and 3 blocks high. The outside footprint is 4 blocks wide and 5 high. The four corner blocks are optional: use 10 obsidian without corners or 14 with corners. Place two obsidian along the bottom, three up each side, and two across the top. Use flint and steel on the inside bottom to ignite it. Stand in the purple opening to travel. This is construction information, not evidence of materials, an existing portal, or a bot job.",
      "source":PortalSource,"shape_source":PortalShapeSource,"ignition_source":PortalIgnitionSource}
  if "iron" in plain:
    facts.add %*{"topic":"iron ore","fact":"For this world's Java generation, underground iron is concentrated around Y=16, below Y=72. Iron also occurs above Y=80 in mountains. Large iron veins mixed with tuff occur between Y=-60 and Y=-8.",
      "source":OreSource}
  if "diamond" in plain:
    facts.add %*{"topic":"diamond ore","fact":"Diamonds generate below Y=16 and become more common deeper down. Reduced air exposure makes buried or underwater ore more common than exposed cave-wall ore. The world has bedrock at its Y=-64 bottom.",
      "source":OreSource}
  if "copper" in plain:
    facts.add %*{"topic":"copper ore","fact":"Copper is found from Y=0 to Y=96, concentrated around Y=48. Dripstone caves contain more copper.",
      "source":OreSource}
  if "polar" in plain or "bear" in plain:
    facts.add %*{"topic":"polar bears","fact":"Polar bears arrived in the Frostburn update in mid-2016. In Java they occur in snowy plains, ice spikes and frozen oceans.",
      "source":BearSource}
  facts.appendSections(query)
  result= %*{"ok":true,"minecraft_version":"1.20.1","kind":"sourced reference lookup","known":facts.len>0,"facts":facts}
  if facts.len==0:
    # An empty reference is a successful lookup with no note, not a failed
    # observation: general game knowledge may still answer the question.
    result["sourced_note"]= %"none for this question"
    result["general_knowledge_allowed"]= %true
    result["guidance"]= %("No local sourced note. Answer general Minecraft knowledge directly from what you know, without a disclaimer about its origin; " &
      "note uncertainty briefly only for a requested detail you are actually unsure of, and add no unrequested details. " &
      "Never use this for this world's supplies, crops, buildings, locations, jobs, players, memories or recipes; those need their read tools.")

proc lookupTool*(): JsonNode =
  ## Describe the same reference function for Responses and Chat Completions.
  %*{"name":LookupToolName,
    "description":"Read short, committed Minecraft Java 1.20.1 game mechanics and play advice (for example slabs, harvesting trees, mining, portals). This is not a world observation, an inventory recipe lookup, or an action.",
    "parameters":{"type":"object","additionalProperties":false,"properties":{
      "query":{"type":"string","description":"Specific Minecraft topic, such as bottom slab torch support."}},
      "required":["query"]}}

proc lookupArguments*(arguments: string): JsonNode =
  ## Reject anything other than a bounded topic string; no caller controls paths.
  let args = parseBoundedJson(arguments, 4096, 8, 128)
  if args.kind != JObject or args.len != 1 or args{"query"}.isNil or args["query"].kind != JString:
    raise newException(ValueError, "reference lookup expects one string query")
  lookupMinecraftFact(args["query"].getStr)
