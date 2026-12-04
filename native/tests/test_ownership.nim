import
  std/[json, os, strutils],
  jsony,
  ownership, memories

const
  Owner = "42608fe9-04b1-4a05-a918-dcf0f792ae1a"
  Friend = "b295befa-6919-4161-a29f-f3baf7b7cb77"
  Stranger = "00000000-0000-0000-0000-0000000000aa"
  BotUuid = "a44001ee-6471-32c4-b628-70325d0bc0b6"

proc writeOne(ok = true): seq[Completion] =
  ## Act as the host IO thread for one queued ownership write.
  doAssert ownership.pendingWrites() == 1, "exactly one ownership write is in flight"
  let write = parseJson(ownership.takeWrite())
  if ok: memories.persist(write["path"].getStr, parseJson(write["contents"].getStr))
  ownership.complete(write["ack"].getStr, ok, if ok: "" else: "disk unavailable")

proc settle(): seq[Completion] =
  ## Complete every queued ownership write successfully.
  while ownership.pendingWrites() > 0: result.add writeOne()

proc checkStore() =
  ## Check durable ownership, one-bot-per-player and delegation authority rules.
  let dir = getTempDir() / ("wayfolk-ownership-" & $getCurrentProcessId())
  removeDir(dir)
  defer: removeDir(dir)
  ownership.load(dir)
  doAssert ownership.authority("Wayfarer", Stranger) == auUnowned

  # Changes never write on the calling thread; they wait for the host's write.
  let assigned = ownership.assign("Wayfarer", BotUuid, Owner, "monofuel")
  doAssert assigned.ok and assigned.pending and assigned.message == ""
  doAssert not fileExists(dir / "ownership.json"), "assignment must not write on the server thread"
  doAssert ownership.authority("Wayfarer", Stranger) == auNone, "an unsaved owner already restricts strangers"
  doAssert ownership.authority("Wayfarer", Owner) == auUnowned, "owner priority waits for the durable write"
  doAssert not ownership.quiescent()
  var exported = true
  try: discard ownership.exportState()
  except ValueError: exported = false
  doAssert not exported, "reload snapshots wait for unsaved ownership"
  let done = settle()
  doAssert done.len == 1 and done[0].ok and done[0].ticket == assigned.ticket and "belongs to monofuel" in done[0].message
  doAssert ownership.quiescent() and fileExists(dir / "ownership.json")
  doAssert ownership.authority("Wayfarer", Owner) == auOwner

  doAssert not ownership.assign("Other", "", Owner, "monofuel").ok, "a player may own one bot"
  doAssert not ownership.assign("Wayfarer", BotUuid, Friend, "treeform").ok, "assignment must not steal a bot"
  doAssert ownership.assign("Treebot", "", Friend, "treeform").ok
  discard settle()
  doAssert ownership.ownedBot(Friend) == "Treebot"
  doAssert ownership.authority("Wayfarer", Friend) == auNone
  doAssert ownership.authority("Wayfarer", "") == auNone, "an unauthenticated sender has no authority"
  doAssert ownership.authority("Wayfarer", "monofuel") == auNone, "names are not identities"
  doAssert not ownership.grant("Wayfarer", Owner, "nobody").ok, "unknown players cannot be resolved"
  ownership.notePlayer(Friend, "treeform")
  doAssert not ownership.grant("Wayfarer", Friend, "treeform").ok, "only the owner can delegate"

  # A grant takes effect only once durable; a failed write leaves nothing granted.
  doAssert ownership.grant("Wayfarer", Owner, "Treeform").pending
  doAssert ownership.authority("Wayfarer", Friend) == auNone, "an unsaved grant gives no authority"
  let failed = writeOne(ok = false)
  doAssert failed.len == 1 and not failed[0].ok and "still not taking tasks from treeform" in failed[0].message
  doAssert ownership.authority("Wayfarer", Friend) == auNone and ownership.quiescent()
  doAssert ownership.grant("Wayfarer", Owner, "Treeform").pending
  discard settle()
  doAssert ownership.authority("Wayfarer", Friend) == auDelegate
  doAssert ownership.authority("Treebot", Owner) == auNone, "delegation is per bot"
  doAssert ownership.voiceTarget(Friend, "") == ("Treebot", ""), "the default voice target is the player's own bot"
  doAssert ownership.voiceTarget(Friend, "Wayfarer") == ("Wayfarer", ""), "a delegate may pair with the bot"
  doAssert ownership.voiceTarget(Stranger, "Wayfarer").bot == "", "a stranger may not pair with an owned bot"
  doAssert ownership.voiceTarget(Stranger, "").bot == "", "a player without a bot has no default target"
  doAssert ownership.voiceTarget(Owner, "Loner").bot == "", "unowned bots stay text-only"

  ownership.reset()
  ownership.load(dir)
  doAssert ownership.authority("Wayfarer", Friend) == auDelegate, "delegation must survive restart"
  doAssert ownership.authority("Treebot", Friend) == auOwner, "ownership must survive restart"
  ownership.notePlayer(Stranger, "stranger")
  doAssert not ownership.revoke("Wayfarer", Friend, "treeform").ok, "a delegate cannot revoke"

  # A revocation denies at once; a failed write restores the saved delegate and
  # discards the changes queued behind it.
  doAssert ownership.revoke("Wayfarer", Owner, "treeform").pending
  doAssert ownership.authority("Wayfarer", Friend) == auNone, "an unsaved revocation already denies"
  doAssert ownership.grant("Wayfarer", Owner, "stranger").pending
  doAssert ownership.pendingWrites() == 1 and not ownership.quiescent(), "only one write is in flight"
  let rolledBack = writeOne(ok = false)
  doAssert rolledBack.len == 2 and not rolledBack[0].ok and not rolledBack[1].ok
  doAssert "treeform can still give me tasks" in rolledBack[0].message
  doAssert ownership.authority("Wayfarer", Friend) == auDelegate and ownership.authority("Wayfarer", Stranger) == auNone
  doAssert ownership.quiescent() and ownership.pendingWrites() == 0
  doAssert ownership.revoke("Wayfarer", Owner, "treeform").pending
  discard settle()
  doAssert ownership.authority("Wayfarer", Friend) == auNone
  doAssert ownership.voiceTarget(Friend, "Wayfarer").bot == "", "a revoked delegate may not pair"

  let snapshot = toJson(ownership.exportState())
  ownership.reset()
  ownership.importState(fromJson(snapshot, OwnershipSnapshot))
  doAssert ownership.authority("Treebot", Friend) == auOwner
  doAssert ownership.grant("Wayfarer", Owner, "stranger").ok, "known players survive snapshots"
  discard settle()
  doAssert ownership.clear("Treebot").pending
  doAssert ownership.authority("Treebot", Stranger) == auNone, "clearing an owner opens the bot only once saved"
  discard settle()
  ownership.reset()
  ownership.load(dir)
  doAssert ownership.authority("Treebot", Friend) == auUnowned
  writeFile(dir / "ownership.json", "{\"schema\":1,\"bots\":[{\"identity\":\"x\"}]}")
  var rejected = false
  try: ownership.load(dir)
  except CatchableError: rejected = true
  doAssert rejected, "an unreadable store must not silently drop every owner"
  ownership.reset()

when isMainModule:
  # This suite covers saved bot identity, admin writes, and voice pairing.
  # Ordinary chat is exercised through the authenticated agent in test_companion_agent.
  checkStore()
