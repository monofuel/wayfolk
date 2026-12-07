## Save and reuse a player's named collection of verified recipe outputs.

import
  std/[options, strutils],
  ../[craft_outcomes, game_actions]

type
  CraftRoutine* = object
    key*, name*, owner*, scope*: string
    source*: Option[string]
    outputs*: seq[RequestedItem]
    baseVersion*, version*, successes*, lastRequest*: Option[int]

  RoutineDraft* = object
    routine*: Option[CraftRoutine]
    problem*: string

  RoutineCompletion* = object
    index*: int
    learned*: Option[CraftRoutine]
    recordRun*: bool
    recorded*: bool
    notice*: string

const
  RoutineCapacity = 16
  InvalidName* = "use a routine name of 1-48 letters, numbers, spaces, underscores or hyphens"

proc routineName(name: string): tuple[key, label: string] =
  ## Keep the user-facing name and normalize its existing saved key format.
  let label = name.strip()
  if label.len notin 1..48: return
  var key: string
  var separator = false
  var word = false
  for ch in label:
    case ch
    of ' ', '_', '-':
      if not separator: key.add '_'
      separator = true
    of 'A'..'Z', 'a'..'z', '0'..'9':
      key.add ch.toLowerAscii()
      separator = false
      word = true
    else: return
  if word: (key, label) else: ("", "")

proc routineVisible*(scope, owner, actor: string, privateChannel: bool): bool =
  ## The player's private conversation is the only place to show their private routine.
  scope == "shared" or (privateChannel and actor != "" and owner == actor)

proc findRoutine*(library: openArray[CraftRoutine], name, actor: string,
    privateChannel: bool): tuple[index: int, problem: string] =
  ## The player's own routine takes precedence when a public name also matches.
  let key = routineName(name).key
  if key == "": return (-1, InvalidName)
  result = (-1, "I haven't learned a routine by that name")
  for index, entry in library:
    if entry.key != key or not routineVisible(entry.scope, entry.owner, actor, privateChannel): continue
    result = (index, "")
    if entry.scope == "private": return

proc matchingRoutine(library: openArray[CraftRoutine], spec: CraftRoutine): int =
  ## Use the first existing public name or the same player's private name.
  for index, entry in library:
    if entry.key == spec.key and entry.scope == spec.scope and
        (spec.scope == "shared" or entry.owner == spec.owner):
      return index
  -1

proc draftRoutine*(library: openArray[CraftRoutine], name, actor: string, source: Option[string],
    privateChannel: bool, outputs: seq[RequestedItem]): RoutineDraft =
  ## Capture the accepted outputs and saved version without modifying the library.
  let (key, label) = routineName(name)
  if key == "": return RoutineDraft(problem: InvalidName)
  if actor.len != 36: return RoutineDraft(problem: "I couldn't identify who is teaching the routine")
  var draft = CraftRoutine(key: key, name: label, owner: actor, source: source,
    scope: (if privateChannel: "private" else: "shared"), outputs: outputs, baseVersion: some(0))
  let previous = matchingRoutine(library, draft)
  if previous >= 0:
    if library[previous].owner != actor:
      return RoutineDraft(problem: "only the player who taught that routine can replace it")
    draft.baseVersion = some(library[previous].version.get(0))
  elif library.len >= RoutineCapacity:
    return RoutineDraft(problem: "my routine library is full")
  RoutineDraft(routine: some(draft))

proc completeRoutine*(library: openArray[CraftRoutine], spec: CraftRoutine, outputs: openArray[CraftOutputProgress],
    requestId: Option[int], learning: bool): RoutineCompletion =
  ## Save only delivered recipes and count a repeated receipt at most once.
  for output in outputs:
    if output.unsupported.isSome or output.delivered < output.count:
      return RoutineCompletion(notice: "I couldn't finish the whole routine, so I haven't learned it yet.")
  let index = matchingRoutine(library, spec)
  if learning:
    let previous = if index >= 0: library[index] else: CraftRoutine()
    if (index >= 0 and previous.owner != spec.owner) or spec.baseVersion != some(previous.version.get(0)):
      return RoutineCompletion(notice: "The stored routine changed while I was working; I haven't replaced it.")
    if index < 0 and library.len >= RoutineCapacity:
      return RoutineCompletion(notice: "My routine library filled up while I was working; I haven't saved this one.")
    var saved = spec
    saved.version = some(spec.baseVersion.get() + 1)
    saved.baseVersion = none(int)
    saved.successes = some(1)
    saved.lastRequest = requestId
    return RoutineCompletion(index: (if index >= 0: index else: library.len), learned: some(saved),
      recorded: true, notice: "I've learned the '" & spec.name & "' routine for next time.")
  RoutineCompletion(index: index, recorded: true,
    recordRun: index >= 0 and library[index].version == spec.version and library[index].lastRequest != requestId)
