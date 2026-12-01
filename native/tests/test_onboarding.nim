## Automatic bot onboarding through the durable ownership store: one bot per
## authenticated player, default names with collision-safe suffixes, and
## idempotency across repeated joins, failed writes, native reload snapshots
## and restarts. Player identities use the real Mojang UUID format.

import
  std/[json, os, strutils],
  ownership

const
  Monofuel = "42608fe9-04b1-4a05-a918-dcf0f792ae1a"
  Treeform = "b295befa-6919-4161-a29f-f3baf7b7cb77"
  Treebeard = "6f1c2a9e-3b7d-4e5f-9a1b-2c3d4e5f6a7b"
  WayfarerUuid = "a44001ee-6471-32c4-b628-70325d0bc0b6"
  TreefarerUuid = "0b6d9c1e-2f3a-3b4c-8d5e-6f7a8b9c0d1e"

proc writeOne(dir: string, ok = true): seq[Completion] =
  ## Act as the host IO thread for the one queued ownership write.
  doAssert ownership.pendingWrites() == 1, "exactly one ownership write is in flight"
  let write = parseJson(ownership.takeWrite())
  doAssert write["path"].getStr == dir / "ownership.json"
  if ok:
    createDir(dir)
    writeFile(write["path"].getStr, write["contents"].getStr)
  ownership.complete(write["ack"].getStr, ok, if ok: "" else: "disk unavailable")

proc stored(dir: string): string =
  ## The durable store file, or empty when it was never written.
  if fileExists(dir / "ownership.json"): readFile(dir / "ownership.json") else: ""

proc wayfarer(): string =
  ## The saved Wayfarer record exactly as written to disk.
  $(%ownership.record("Wayfarer"))

proc checkNames() =
  ## Default names derive from any valid player name and stay valid.
  doAssert ownership.botNameCandidates("Treeform")[0..2] == @["Treefarer", "Treefarer2", "Treefarer3"]
  doAssert ownership.botNameCandidates("monofuel")[0] == "Monofarer"
  doAssert ownership.botNameCandidates("ab")[0] == "Abfarer"
  doAssert ownership.botNameCandidates("_x_y9")[0] == "_x_yfarer"
  for name in ["Treeform", "ab", "a_very_long_name"]:
    for candidate in ownership.botNameCandidates(name):
      doAssert candidate.len in 1..16 and candidate.allCharsInSet(IdentChars), candidate

proc checkOnboarding() =
  ## Provision bots against a durable store holding an existing owned bot.
  let dir = getTempDir() / ("wayfolk-onboarding-" & $getCurrentProcessId())
  removeDir(dir)
  defer: removeDir(dir)
  ownership.load(dir)
  doAssert ownership.assign("Wayfarer", WayfarerUuid, Monofuel, "monofuel").pending
  discard writeOne(dir)
  let original = wayfarer()
  let originalFile = stored(dir)

  # The existing owner keeps the same bot and nothing is written.
  let existing = ownership.provision(Monofuel, "monofuel", "Monofarer", "")
  doAssert existing.bot == "Wayfarer" and existing.saved and not existing.taken
  doAssert ownership.pendingWrites() == 0 and ownership.quiescent() and stored(dir) == originalFile

  # Names of other bots and known players are refused, ignoring case.
  ownership.notePlayer(Treeform, "Treeform")
  doAssert ownership.provision(Treeform, "Treeform", "", "").bot == "", "an empty name only reports"
  doAssert ownership.provision(Treeform, "Treeform", "wayFARER", "").taken, "another player's bot was offered"
  doAssert ownership.provision(Treeform, "Treeform", "Monofuel", "").taken, "a known player's name was offered"
  doAssert ownership.provision(Treeform, "Treeform", "Tree farer", "").taken, "an invalid name was offered"
  doAssert ownership.provision("not-a-uuid", "Treeform", "Treefarer", "").bot == ""
  doAssert ownership.pendingWrites() == 0

  # A new player's bot is pending until its write is confirmed.
  let given = ownership.provision(Treeform, "Treeform", "Treefarer", TreefarerUuid)
  doAssert given.bot == "Treefarer" and not given.saved and given.ticket > 0
  doAssert "Treefarer" notin stored(dir), "provisioning must not write on the server thread"
  doAssert ownership.authority("Treefarer", Treeform) == auUnowned, "owner authority waits for the durable write"
  var exported = true
  try: discard ownership.exportState()
  except ValueError: exported = false
  doAssert not exported, "reload waits for the unsaved assignment"

  # Repeated joins, a reconnect with another candidate, and a rename while
  # offline all return the same pending bot without another write.
  for (name, candidate) in [("Treeform", "Treefarer"), ("Treeform", "Treefarer2"), ("TreeformRenamed", "")]:
    let again = ownership.provision(Treeform, name, candidate, "")
    doAssert again.bot == "Treefarer" and not again.saved and again.ticket == 0
  doAssert ownership.pendingWrites() == 1 and ownership.ownedBots() == @["Wayfarer", "Treefarer"]

  # A failed write leaves no bot behind, and the same name can be retried.
  let failed = writeOne(dir, ok = false)
  doAssert failed.len == 1 and not failed[0].ok
  doAssert ownership.provision(Treeform, "Treeform", "", "").bot == ""
  doAssert ownership.ownedBots() == @["Wayfarer"] and stored(dir) == originalFile
  let retried = ownership.provision(Treeform, "Treeform", "Treefarer", TreefarerUuid)
  doAssert retried.bot == "Treefarer" and not retried.saved
  let saved = writeOne(dir)
  doAssert saved.len == 1 and saved[0].ok and saved[0].ticket == retried.ticket
  let done = ownership.provision(Treeform, "Treeform", "Treefarer2", "")
  doAssert done.bot == "Treefarer" and done.saved
  doAssert ownership.authority("Treefarer", Treeform) == auOwner
  doAssert ownership.authority("Wayfarer", Treeform) == auNone, "the new owner gained the existing bot"
  doAssert ownership.authority("Wayfarer", Monofuel) == auOwner and wayfarer() == original

  # A second player whose default name collides gets the next suffix.
  ownership.notePlayer(Treebeard, "Treebeard")
  doAssert ownership.provision(Treebeard, "Treebeard", "Treefarer", "").taken
  let second = ownership.provision(Treebeard, "Treebeard", "Treefarer2", "")
  doAssert second.bot == "Treefarer2" and not second.saved
  discard writeOne(dir)
  doAssert ownership.provision(Treebeard, "Treebeard", "", "").bot == "Treefarer2"

  # A native reload snapshot keeps every owner and bot.
  let snapshot = ownership.exportState()
  ownership.reset()
  ownership.importState(snapshot)
  for (owner, bot) in [(Monofuel, "Wayfarer"), (Treeform, "Treefarer"), (Treebeard, "Treefarer2")]:
    let after = ownership.provision(owner, "x", "Other", "")
    doAssert after.bot == bot and after.saved, "reload changed " & bot
  doAssert ownership.pendingWrites() == 0 and wayfarer() == original

  # A restart reads the same durable store.
  ownership.reset()
  ownership.load(dir)
  doAssert ownership.ownedBots() == @["Wayfarer", "Treefarer", "Treefarer2"]
  for (owner, bot) in [(Monofuel, "Wayfarer"), (Treeform, "Treefarer"), (Treebeard, "Treefarer2")]:
    let after = ownership.provision(owner, "x", "Other", "")
    doAssert after.bot == bot and after.saved, "restart changed " & bot
  doAssert ownership.pendingWrites() == 0 and wayfarer() == original
  ownership.reset()

proc checkMemoryStore() =
  ## Without a store path, assignments commit at once.
  ownership.load("")
  let given = ownership.provision(Treeform, "Treeform", "Treefarer", "")
  doAssert given.bot == "Treefarer" and given.saved and ownership.pendingWrites() == 0
  ownership.reset()

proc main() =
  ## Run the onboarding checks.
  checkNames()
  checkOnboarding()
  checkMemoryStore()

when isMainModule:
  main()
