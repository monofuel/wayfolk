import
  std/[algorithm, options, os, staticos, strutils],
  jsony,
  modelwire, wire_fields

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

type
  ReferenceFact = object
    topic, fact, source: string
    kind, shape_source, ignition_source: Option[string]

  MinecraftReference* = object
    case ok*: bool
    of true:
      minecraft_version, kind: string
      known: bool
      facts: seq[ReferenceFact]
      sourced_note, guidance: Option[string]
      general_knowledge_allowed: Option[bool]
    of false: error: string

  ReferenceQuery = distinct Option[string]

  ReferenceArguments = object
    query: ReferenceQuery

proc dumpHook(text: var string, fact: ReferenceFact) =
  ## Include supplemental references only when the fact supplied them.
  text.dumpPresent(fact)

proc dumpHook*(text: var string, reference: MinecraftReference) =
  ## Preserve the existing success, missing-topic and refusal response shapes.
  text.dumpPresent(reference)

proc parseHook(input: string, offset: var int, query: var ReferenceQuery) =
  ## Require the topic to be a string and preserve an explicitly empty search.
  input.eatSpace(offset)
  if offset >= input.len or input[offset] != '"':
    raise newException(ValueError, "reference lookup expects one string query")
  var text: string
  input.parseHook(offset, text)
  query = ReferenceQuery(some(text))

proc renameHook(value: var ReferenceArguments, key: var string) =
  ## Reference lookups accept a topic and never accept a caller's path.
  if key != "query": raise newException(ValueError, "reference lookup expects one string query")

type Section = object
  heading, source, body: string
  titleTerms, bodyTerms: seq[string]

type BundledDoc* = object
  name*, path*, title*, content*: string

proc terms(text: string): seq[string] =
  ## Normalize distinct topic words without counting prose and edition labels.
  for word in text.toLowerAscii.split(WordSeparators):
    if (word.len < 3 and word notin ["vr", "ui", "xp"]) or word in ["about", "and", "are", "can", "could", "does", "edition",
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

proc bundledDocList(): seq[BundledDoc] {.compileTime.} =
  ## Embed complete Markdown docs directly under knowledge/ for full-page MCP/tool reads.
  let root = currentSourcePath().parentDir.parentDir / "knowledge"
  var paths: seq[string]
  for (kind, path) in staticWalkDir(root, relative = true):
    if kind == pcFile and path.endsWith(".md"): paths.add path
  paths.sort()
  for file in paths:
    let text = staticRead(root / file)
    let stem = file[0 ..< file.len - 3]
    var title = stem
    for line in text.splitLines:
      let s = line.strip()
      if s.startsWith("# "):
        title = s[2 .. ^1].strip()
        break
    result.add BundledDoc(name: stem, path: "knowledge/" & file, title: title, content: text)

const
  Sections = bundledSections()
  Docs = bundledDocList()

proc bundledDocs*(): seq[BundledDoc] =
  ## Return all bundled Markdown knowledge and API reference documents.
  Docs

proc readBundledDoc*(topic: string): Option[BundledDoc] =
  ## Match a bundled doc by stem (`lua-api`), filename (`lua-api.md`), or `knowledge/lua-api.md`.
  let needle = topic.strip().toLowerAscii()
  if needle == "": return none(BundledDoc)
  for doc in Docs:
    if doc.name.toLowerAscii() == needle or
       (doc.name & ".md").toLowerAscii() == needle or
       doc.path.toLowerAscii() == needle:
      return some(doc)
  none(BundledDoc)

proc appendSections(facts: var seq[ReferenceFact], query: string) =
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
    facts.add ReferenceFact(topic: note.heading, fact: note.body, source: note.source)

proc lookupMinecraftFact*(query: string): MinecraftReference =
  ## Retrieve version-scoped reference notes with their primary sources.
  if query.len > MaxQueryBytes:
    return MinecraftReference(ok: false, error: "reference query exceeds 256 bytes")
  let plain=query.toLowerAscii
  var facts: seq[ReferenceFact]
  if "portal" in plain and ("nether" in plain or "obsidian" in plain):
    facts.add ReferenceFact(topic: "Nether portal construction",kind: some("world construction, not an inventory crafting recipe"),
      fact: "Build a vertical regular-obsidian frame around an empty opening 2 blocks wide and 3 blocks high. The outside footprint is 4 blocks wide and 5 high. The four corner blocks are optional: use 10 obsidian without corners or 14 with corners. Place two obsidian along the bottom, three up each side, and two across the top. Use flint and steel on the inside bottom to ignite it. Stand in the purple opening to travel. This is construction information, not evidence of materials, an existing portal, or a bot job.",
      source: PortalSource,shape_source: some(PortalShapeSource),ignition_source: some(PortalIgnitionSource))
  if "iron" in plain:
    facts.add ReferenceFact(topic: "iron ore",fact: "For this world's Java generation, underground iron is concentrated around Y=16, below Y=72. Iron also occurs above Y=80 in mountains. Large iron veins mixed with tuff occur between Y=-60 and Y=-8.",
      source: OreSource)
  if "diamond" in plain:
    facts.add ReferenceFact(topic: "diamond ore",fact: "Diamonds generate below Y=16 and become more common deeper down. Reduced air exposure makes buried or underwater ore more common than exposed cave-wall ore. The world has bedrock at its Y=-64 bottom.",
      source: OreSource)
  if "copper" in plain:
    facts.add ReferenceFact(topic: "copper ore",fact: "Copper is found from Y=0 to Y=96, concentrated around Y=48. Dripstone caves contain more copper.",
      source: OreSource)
  if "polar" in plain or "bear" in plain:
    facts.add ReferenceFact(topic: "polar bears",fact: "Polar bears arrived in the Frostburn update in mid-2016. In Java they occur in snowy plains, ice spikes and frozen oceans.",
      source: BearSource)
  facts.appendSections(query)
  result = MinecraftReference(ok: true, minecraft_version: "1.20.1", kind: "sourced reference lookup",
    known: facts.len > 0, facts: facts)
  if facts.len==0:
    # An empty reference is a successful lookup with no note, not a failed
    # observation: general game knowledge may still answer the question.
    result.sourced_note = some("none for this question")
    result.general_knowledge_allowed = some(true)
    result.guidance = some("No local sourced note. Answer general Minecraft knowledge directly from what you know, without a disclaimer about its origin; " &
      "note uncertainty briefly only for a requested detail you are actually unsure of, and add no unrequested details. " &
      "Never use this for this world's supplies, crops, buildings, locations, jobs, players, memories or recipes; those need their read tools.")

proc lookupTool*(): FunctionTool =
  ## Describe the bundled reference used for general mechanics questions.
  functionTool(LookupToolName,
    "Read the bundled Minecraft Java 1.20.1 reference for general mechanics, play advice, and controls—including flatscreen PC controls, Vivecraft VR controls, Wayfolk voice controls, slabs, trees, mining, and portals. Use the active game recipe lookup for inventory recipes. This reference cannot establish world facts or perform an action.",
    [("query", stringArgument("A specific Minecraft mechanics or controls topic."))],
    ["query"])

proc lookupArguments*(arguments: string): MinecraftReference =
  ## Decode the single topic accepted by the reference lookup.
  let request = fromJson(arguments, ReferenceArguments)
  let query = Option[string](request.query)
  if query.isNone: raise newException(ValueError, "reference lookup expects one string query")
  lookupMinecraftFact(query.get())
