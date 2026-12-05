## Summarize accepted crafting work from its confirmed outputs.

import
  std/[options, strutils, tables],
  crafting_skills, storage_skills, work_requests

type
  CraftOutputProgress* = object
    item*: string
    count*, delivered*: int
    destination*: Option[RequestTarget]
    blocked*, unsupported*, preparationBlocker*, notice*: Option[string]
    missing*: Option[seq[MissingIngredient]]

  CraftOutcome* = object
    status*, blocker*, notice*: string

  CraftOutputWindow* = object
    carried*, retained*, needed*, deliverable*: int
    ordinary*: bool

  SavedPickaxeOutput* = object
    item*: string
    count*, delivered*: int
    craftTarget*, planDelivered*: Option[int]

  DeliveryGroup = object
    items: seq[string]
    count: int

proc craftOutputWindow*(count, delivered, craftTarget, planDelivered, all: int,
    plainBaseline, plainNow: Option[int]): Option[CraftOutputWindow] =
  ## Named copies arriving during a request cannot fulfill its ordinary output.
  if count < 1 or delivered notin 0..count or planDelivered notin 0..delivered: return
  let ordinary = plainBaseline.isSome
  if ordinary and plainNow.isNone: return
  let
    remaining = count - delivered
    retained = plainBaseline.get(craftTarget - count + planDelivered)
    carried = if ordinary: plainNow.get() else: all
  if retained < 0 or carried < 0: return
  some(CraftOutputWindow(carried: carried, retained: retained, ordinary: ordinary,
    needed: max(0, retained + remaining - carried), deliverable: max(0, min(remaining, carried - retained))))

proc savedPickaxeOutput*(count, delivered: int, craftTarget: Option[int]): Option[SavedPickaxeOutput] =
  ## Carry forward the old absolute output target and the amount already delivered.
  if count < 1 or delivered < 0 or delivered > count or craftTarget.get(count) < count - delivered:
    return none(SavedPickaxeOutput)
  var output = SavedPickaxeOutput(item: "iron_pickaxe", count: count, delivered: delivered,
    craftTarget: craftTarget)
  if craftTarget.isSome: output.planDelivered = some(max(0, count - craftTarget.get()))
  some(output)

proc joinedItems*(parts: openArray[string]): string =
  ## List item descriptions in the accepted order.
  if parts.len < 2: return parts.join()
  parts[0..^2].join(", ") & " and " & parts[^1]

proc pendingNotice(output: CraftOutputProgress, remaining: int): string =
  ## Describe only the recorded blocker and the original output still owed.
  let item = quantityLabel(output.item, remaining)
  if output.missing.isSome:
    var parts: seq[string]
    for shortage in output.missing.get():
      parts.add shortage.label & " ×" & $shortage.count
    result = "for " & item & " I still need " & joinedItems(parts)
    if output.preparationBlocker.isSome:
      result.add "; preparing those ingredients stopped because " & output.preparationBlocker.get()
  elif output.preparationBlocker.isSome:
    result = "for " & item & " I couldn't finish preparing the ingredients: " & output.preparationBlocker.get()
  elif output.notice.isSome:
    result = "for " & item & " " & output.notice.get()
  else:
    result = "I haven't finished " & item & " yet; I'll try again shortly"

proc craftOutcome*(outputs: openArray[CraftOutputProgress], destination: string): CraftOutcome =
  ## Group completed transfers by their saved destination and keep shortages pending.
  var
    finished = true
    delivered = false
    places: OrderedTable[string, DeliveryGroup]
    pending, lines: seq[string]
  for output in outputs:
    delivered = delivered or output.delivered > 0
    let remaining = output.count - output.delivered
    if output.unsupported.isSome:
      pending.add "I can't craft " & itemLabel(output.item) & " yet: it " & output.unsupported.get()
    elif remaining <= 0:
      if output.destination.isNone:
        pending.add "the delivery record for " & quantityLabel(output.item, output.count) & " has no chest position"
        continue
      let point = output.destination.get()
      let place = storageAddress(destination, $point.x & ", " & $point.y & ", " & $point.z)
      let name = if output.count == 1 and output.item != "shears": itemLabel(output.item)
        elif output.count == 1: "pair of shears"
        else: quantityLabel(output.item, output.count)
      places.mgetOrPut(place, DeliveryGroup()).items.add name
      places[place].count += output.count
    else:
      finished = false
      if result.blocker == "" and output.blocked.isSome: result.blocker = output.blocked.get()
      pending.add output.pendingNotice(remaining)
  for place, group in places:
    let verb = if group.count == 1: " is" else: " are"
    lines.add "your " & joinedItems(group.items) & verb & " in " & place
  lines.add pending
  result.notice = lines.join("; ") & "."
  if finished:
    result.status = if delivered: "done" else: "unsupported"
  else:
    result.status = "blocked"
    if result.blocker == "": result.blocker = "unfinished"
