# Working on Wayfolk

Read [README.md](README.md) for setup and [goal.md](goal.md) for the project
objective. Work within the user's current request; these files do not resume
paused development or authorize new gameplay orders.

## Scope and layout

- Target Minecraft 1.20.1 with Forge. Companions control simulated players;
  optional client Autopilot controls the local player only after explicit
  handover, with immediate manual takeover. Keep the mod standalone; no
  Mineflayer or dependencies on other Minecraft mods.
- Put native logic in Nim under `native/`, keep Java a thin Minecraft/JNI
  bridge, and use `native/lua/` for skills and behavior.
- Improve the harness, skills, prompts and memory; model training and provider
  changes are outside the project scope. Use `openai_leap` for model/speech
  calls and preserve configured routing. See [model configuration](docs/model-routing-and-traces.md).
- Keep code contracts beside the code, using Nimdoc for Nim APIs. The README
  introduces the project; it is not a test catalog or implementation log.
- Keep generic Minecraft Java 1.20.1 facts and play advice for the bot in
  `knowledge/`, not in developer docs. Add to the relevant page first and
  verify uncertain mechanics against that version. Keep player and world facts
  out. See the [knowledgebase guide](docs/knowledgebase.md).
- Keep proposed ideas in [ideas.md](ideas.md), actionable work on the existing
  Kanban board linked from `goal.md`, and run/deployment evidence outside these
  instruction files. Do not append per-increment history here.

## Minecraft mechanics reference

For uncertain Java Edition 1.20.1 mechanics, use the offline Minecraft Wiki dump
in the gitignored `minecraft-wiki/` directory. See the [wiki dump guide](docs/minecraft-wiki.md)
to fetch and verify it if missing and stream only the relevant pages. Keep the
archive compressed and out of Git. Use it for development research, not as a
live bot dependency or a reason to automate calls to the public wiki.

Check edition and version before relying on a wiki claim. The wiki explains
mechanics; world observations and survival playtests establish what the bot
can do in the current world and whether a request was fulfilled.

## Build and verification

Follow the dependency setup in the README. Use the Nix shell so Java 17 and
libcurl match the native build:

```sh
nix develop -c ./gradlew build
nix develop -c ./gradlew check
nix develop -c ./gradlew runGameTestServer
```

Choose relevant focused regressions for a change; runtime changes also need
appropriate integrated build/headless verification. Keep destructive tests in
isolated worlds. Leave game-client/GUI launching to the user. The dedicated
Prism setup and this repo must use the same nixpkgs pin.

## Implementation safeguards

- Preserve normal survival behavior: real tools, materials, movement, drops
  and verified delivery. Do not use teleportation, item grants, hidden targets
  or administrative orders to manufacture acceptance.
- Preserve player builds, private/protected storage, custom item data and
  other requests' reserved supplies. Unknown observations remain unknown.
- Keep accepted work, exact quantities/destinations, deadlines, transfers and
  owned recovery state durable across interruptions. Honor stop/stay/cancel;
  report actual progress or a concrete blocker rather than an earlier promise.
- Authority comes from authenticated player identities, not names in text.
  Preserve owner/delegate boundaries and private message/memory recipients.
  See [ownership and voice](docs/voice.md).
- Keep model calls and file/network IO off the server tick. Preserve bounded
  execution and existing navigation/sandbox limits; do not raise limits to
  hide a failure.
- Use `native/lua_adapter.c` for protected Lua operations across JNI. Do not
  raise a Lua error through a Nim frame or enable unsafe finalizers. Keep
  native library flags in `native/wayfolk.nims`.
- Define bridge layout in `native/bridge.nim`; Java reads generated constants.
  Change binding generation in sibling genny, not generated JNI files.

## Live development

The sibling `../wayfolk-server/` is a persistent human play world. Read its
README before server operations. Source edits/builds do not authorize a restart,
deployment, impersonated player command or replay of an accepted request.

- Preserve humans, voice sessions, ownership, pairings, world state and jobs.
  Respect a human development pause while leaving normal gameplay running.
- Use the existing [MCP workflow](docs/dev-mcp.md) and its writer/coordinator
  controls. Do not add a second writer or bypass an actual busy/refused boundary.
- Publish Lua as one complete four-file bundle through the reload coordinator;
  never overwrite individual live files. Preserve user-edited policy copies.
- Install JAR/Java/JNI changes only with Minecraft stopped at an authorized safe
  boundary. Never overwrite a loaded JAR. Preserve backups and code rollback;
  do not roll the world back to undo a code change.

## Git delivery

Use the canonical `wayfolk/` checkout on `master`. Preserve unrelated edits,
commit coherent finished work, push `master` to both `gitea` and `github`, and
verify both remote refs before calling it delivered. Keep genuinely unfinished
work explicitly separate; do not mirror private recovery or WIP refs to GitHub.
Create a worktree only for a concrete isolation need and retire it safely after
integration; do not accumulate one per increment. See [source delivery and recovery](docs/development-workflow.md).

Repository publication is separate from runtime deployment. Keep credentials,
raw chat/audio captures and live worlds out of Git; preserve third-party notices.
