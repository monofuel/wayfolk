## Decode known fact fields and preserve metadata owned by older writers.

import
  std/[options, strutils, tables],
  jsony,
  ../[memory_tool_wire, wire_fields]

type
  Extensions = OrderedTable[string, RawJson]

  PlaceFields* = object
    x*, y*, z*: Option[float64]
    source: Option[string]
    observedTick: Option[int64]

  SavedPlaceKind* = enum
    noSavedPlace, nullSavedPlace, savedPlace, legacyPlace

  SavedPlace* = object
    case kind*: SavedPlaceKind
    of noSavedPlace, nullSavedPlace: discard
    of savedPlace:
      fields*: PlaceFields
      metadata: Extensions
      explicitNull: seq[string]
    of legacyPlace:
      presentObject*: bool
      original: RawJson

  Fact* = object
    key*, value*, owner*, source*, scope*: string
    updatedAt*: Option[int64]
    place*: SavedPlace
    metadata: Extensions

  FactStore* = object
    facts*: seq[Fact]
    metadata: Extensions

  FactFields = object
    key, value, owner, source, scope: string
    updatedAt: Option[int64]
    location: Option[SavedPlace]

  StoreFields = object
    schema: int
    facts: seq[Fact]

proc popField(fields: var Extensions, key: string): RawJson =
  ## Pull an owned field out so only unrecognized metadata survives in the extension map.
  discard fields.pop(key, result)

proc take[T](fields: var Extensions, key: string): Option[T] =
  ## Treat missing and explicit null values consistently with the previous reader.
  let raw = string(fields.popField(key))
  if raw != "" and raw != "null": result = some(fromJson(raw, T))

proc dumpExtended(wire: var string, fields: auto, metadata: Extensions,
    explicitNull: openArray[string] = []) =
  ## Merge Jsony records and any opaque extensions at the file boundary.
  var own: string
  own.dumpPresent(fields, explicitNull)
  if metadata.len == 0:
    wire.add own
  else:
    let extra = toJson(metadata)
    wire.add own[0 ..< own.high]
    if own.len > 2: wire.add ','
    wire.add extra[1..^1]

proc readPlace(raw: RawJson): SavedPlace =
  ## Keep the original evidence for older incomplete or unrecognized location values.
  let text = string(raw)
  if text == "": return SavedPlace(kind: noSavedPlace)
  if text == "null": return SavedPlace(kind: nullSavedPlace)
  if not text.startsWith("{"): return SavedPlace(kind: legacyPlace, original: raw)
  try:
    var metadata = fromJson(text, Extensions)
    var nulls: seq[string]
    for key in ["x", "y", "z", "source", "observedTick"]:
      if string(metadata.getOrDefault(key)) == "null": nulls.add key
    let fields = PlaceFields(x: take[float64](metadata, "x"), y: take[float64](metadata, "y"),
      z: take[float64](metadata, "z"), source: take[string](metadata, "source"),
      observedTick: take[int64](metadata, "observedTick"))
    SavedPlace(kind: savedPlace, fields: fields, metadata: metadata, explicitNull: nulls)
  except ValueError:
    SavedPlace(kind: legacyPlace, presentObject: true, original: raw)

proc savedPlaceFor*(location: Location): SavedPlace =
  ## Keep new facts as typed fields without encoding and reparsing their location.
  SavedPlace(kind: savedPlace, fields: PlaceFields(x: some(location.x), y: some(location.y),
    z: some(location.z), source: some(location.source), observedTick: location.observedTick))

proc dumpHook(wire: var string, place: SavedPlace) =
  ## Retain absent, observed and legacy forms while preserving extensions to the location record.
  case place.kind
  of noSavedPlace, nullSavedPlace: wire.add "null"
  of savedPlace: wire.dumpExtended(place.fields, place.metadata, place.explicitNull)
  of legacyPlace: wire.dumpHook(place.original)

proc parseHook(input: string, offset: var int, fact: var Fact) =
  ## Decode a fact directly to its durable type and retain only unknown fields.
  var data: Extensions
  input.parseHook(offset, data)
  let key = take[string](data, "key")
  let value = take[string](data, "value")
  let owner = take[string](data, "owner")
  let source = take[string](data, "source")
  let scope = take[string](data, "scope")
  if key.isNone or value.isNone or owner.isNone or source.isNone or scope.isNone:
    raise newException(ValueError, "memory record is unreadable")
  if scope.get() notin ["shared", "private"]:
    raise newException(ValueError, "memory scope is unreadable")
  let place = readPlace(data.popField("location"))
  var updated: Option[int64]
  let originalTime = string(data.getOrDefault("updatedAt"))
  if originalTime notin ["", "null"]:
    try:
      updated = some(fromJson(originalTime, int64))
      discard data.popField("updatedAt")
    except ValueError: discard
  fact = Fact(key: key.get(), value: value.get(), owner: owner.get(), source: source.get(),
    scope: scope.get(), updatedAt: updated, place: place, metadata: data)

proc dumpHook(wire: var string, fact: Fact) =
  ## Serialize the known fields without rewriting optional extensions on untouched facts.
  let place = if fact.place.kind == noSavedPlace: none(SavedPlace) else: some(fact.place)
  wire.dumpExtended(FactFields(key: fact.key, value: fact.value, owner: fact.owner, source: fact.source,
    scope: fact.scope, updatedAt: fact.updatedAt, location: place), fact.metadata)

proc readFactStore*(text: string, maximum: int): FactStore =
  ## Validate the exact schema version and original record limit.
  var envelope = fromJson(text, Extensions)
  let schema = string(envelope.popField("schema"))
  let facts = string(envelope.popField("facts"))
  if schema != "1" or not facts.startsWith("["):
    raise newException(ValueError, "memory store is unreadable")
  result.facts = fromJson(facts, seq[Fact])
  if result.facts.len > maximum: raise newException(ValueError, "memory store exceeds its fact limit")
  result.metadata = move envelope

proc encodeFactStore*(store: FactStore): string =
  ## Preserve top-level metadata while writing the typed facts.
  result.dumpExtended(StoreFields(schema: 1, facts: store.facts), store.metadata)
