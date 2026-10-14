# wayfolk plan

## Goal

A Forge 1.20.1 mod that adds AI-controlled fake players. Java is a thin shim
for Forge events and world access. Most of the mod is a Linux `.so` written in
Nim, bound to Java through a new genny JNI backend.

Harness design, self-improvement ideas and testing notes: [harness.md](harness.md).

## Decisions

| | |
|---|---|
| Minecraft / loader | 1.20.1, Forge 47.4.26. Fabric later. |
| Mod dependencies | None. |
| Mod logic | Nim, compiled to `libwayfolk.so` (Linux x86_64 first). |
| Java ↔ Nim | In-process JNI. No sockets or second process. |
| Bindings | genny, new `java` backend on the `java-jni` branch. |
| AI, V1 | Lightning and Kev decisions via openai_leap. |
| Scripting | Lua embedded in the Nim library, as in decompbound. |
| Not used | Mineflayer, JNA, FFM (final only in Java 22+; MC runs 17/21). |
| Test env | `wayfolk` Prism instance, peaceful world, no other mods. |

## Performance

Performance is a first-class requirement. Nothing between the game world and
the AI should limit how fast it gets feedback. Avoid per-tick allocation,
copying and serialization on the hot path, and measure before and after
changes to the bridge.

## LLM providers

All LLM requests go through openai_leap (`newOpenAiApi(baseUrl, ...)`).
Bot inference uses only Azem LM Studio at `http://10.11.2.22:1234/v1`.
Do not fall back to localhost/high-steel LM Studio or another provider.
The active model is `nvidia/nemotron-3.5-lightning-30b-a3b@q8_0` for chat,
human requests and homestead planning. Kev 4B Q8 (`kev-4b`) handles road surfaces.
Kev uses `/v1/systemone`, with `state` and keyed typed `questions`; its answers
contain choices, probabilities and confidence. Wayfolk uses `createSystemOne`
from `openai_leap` 16.0.0. Do not send Kev to chat completions.

Azem details: racha_notes `AI/azem.md`. Nemotron request settings:
racha_notes `AI/models/nemotron_agentic_settings.md`.

## Repos

- `Minecraft/wayfolk`: the mod. Gitea remote `gitea`.
- `Minecraft/genny`: branch `java-jni`. Remotes: `origin` = treeform/genny,
  `monofuel` = monofuel/genny (fork). Work stays on the fork until it is
  solid enough for a PR to treeform.

## Milestones

### M0: Forge scaffold (done)

MDK trimmed to one class that logs hello world. Verified in the headless
GameTest server and in the Prism client.

### M1: genny `java` backend, minimum (done)

`src/genny/languages/java.nim` on genny `java-jni`, enabled by `-d:gennyJava`.
Modeled on `python_native`.

- Generates `<lib>_jni.c` against the JDK's `jni.h` (`JAVA_HOME` must be set)
  with a `JNI_OnLoad` that calls `NimMain` and `RegisterNatives`, and a Java
  class with `load(path)`, `public static native` methods and
  `public static final` consts. `-d:gennyJavaPackage=<pkg>` sets the package.
- Supports procs and consts on `int`/`int32`/`int16`/`byte`/`bool`/`float32`/
  `float`/`string`. Objects, ref objects, seqs and enums are skipped with a
  compile-time warning.
- Requires `-d:noSignalHandler` (enforced). The JVM raises SIGSEGV on purpose;
  Nim's handler kills the process.
- Tests: `tests/test_java.nim` + `tests/TestJavaMain.java`,
  `.github/workflows/java.yml`. The standard `tests/test.nim` also compiles
  with the Java backend.

### M2: Nim hello world inside wayfolk (done)

- `native/wayfolk.nim` builds `libwayfolk.so`; `native/config.nims` points at
  the sibling `../genny` clone.
- Gradle `buildNative` runs `nim c`, adds `build/genny/java` to the Java
  sources and bundles the `.so` as `natives/linux-x86_64/libwayfolk.so`.
- `NativeLoader` extracts it to `<gameDir>/wayfolk/natives/` and loads it.
- Verified: `Hello world from Nim!` in `runGameTestServer`.

### M3: genny parity (done)

Enums (Java enums), value objects (classes converted field by field in C,
nested objects and enum fields supported), ref objects and seqs
(`AutoCloseable` handle classes, released by a `Cleaner` if not closed),
procs on objects as instance methods, and raising procs throwing
`<Lib>Exception`. The standard `tests/test.nim` passes through Java
(`TestJavaStandard`). The Cleaner releases on its own thread; close objects
shared across threads explicitly.

### M4: tick bridge (done, chat scope)

`Folks.tick` calls `pendingReplies()` every server tick (~40 ns, no
allocation when idle) and drains `takeReply()` only when replies are ready.
The direct `ByteBuffer` world-state snapshot is deferred until fake players
act in the world.

### M5: first fake player (done, chat scope)

- A folk is a real `ServerPlayer` placed with `FolkConnection` (an
  `EmbeddedChannel`-backed `Connection` that drops packets). `Wayfarer`
  auto-spawns on server start; `/wayfolk spawn|despawn <name>` and
  `/wayfolk list` (op level 2) manage folks. Despawn goes through the
  disconnect handler so "left the game" is broadcast.
- Every human chat message goes to every folk. `native/folks.nim` keeps the
  last 20 lines per folk and a worker thread calls Azem through openai_leap;
  replies are posted as unsigned player chat.
- LLM config: `WAYFOLK_LLM_BASE_URL`, `WAYFOLK_LLM_MODEL`,
  `WAYFOLK_LLM_API_KEY` env vars, defaulting to Azem + Lightning. Replies
  take ~12 s because Lightning thinks server-side.
- The folk does not move or act; it is not ticked.

### Body, snapshot bridge, Nim actions (done, v0)

- `FolkPlayer` (a `ServerPlayer` with `isControlledByLocalInstance()` true)
  is ticked like a connected player (`doTick()`), so it gets normal player
  physics. Its inputs come from the Nim action buffer.
- Two direct `ByteBuffer`s are bound once per server start (genny maps Nim
  `pointer` params to direct buffers). Each tick Java writes the snapshot
  (folk state + a 9×5×9 block-id grid per folk + human player positions)
  and calls `tick()`; Nim writes one action slot per folk. The layout lives
  in `native/bridge.nim` and reaches Java as generated constants.
- v0 brain (`native/brain.nim`): face whoever spoke in the last 60 s and walk
  to ~3.5 blocks, sprinting past 8, jumping when blocked. The block grid is
  in the snapshot but unused by v0.
- `/wayfolk stats` reports average snapshot fill and Nim tick time.

### Lua policy layer (done, foundation + decide)

- Lua 5.3 (`native/vendor/lua` submodule, decompbound's commit) is compiled
  straight into `libwayfolk.so`; `native/lua53.nim` is a small FFI.
- `native/policy.nim` runs one sandboxed Lua state per folk each tick: reads
  `me`, `players`, `blocks.at/solid`, `tick`; writes inputs via `move`,
  `look`, `lookAt`, `jump`, `sprint`, `sneak`; plus `say` and `log`. Events:
  `on_chat`, `on_decision`. 200k-instruction budget per call; errors idle
  the folk and are logged once.
- `decide(key, instructions, options, state)` asks the local LLM
  (`native/decide.nim`, Chat Completions structured output, reasoning off,
  ~0.6 s) and answers through `on_decision`. Road surfaces use Kev through
  `openai_leap.createSystemOne`; both run on the same asynchronous worker.
- Cloud-written `native/lua/skills.lua` + `policy.lua` are copied to
  `<gameDir>/wayfolk/lua/` on first start, never overwritten, and hot
  reload within a second of being saved.
- Next: the LLM writes and patches Lua at runtime (reasoning on).

### Goal: "build me a house here" (survival, not started)

North-star goal: talk to a folk and ask it to build a house somewhere.
**Survival rules**: folks gather, craft and carry their own materials.

Approach: split design from building. The LLM (reasoning on) writes a
**blueprint** (Lua returning `{x, y, z, block}` relative to an origin); a
tested `build(blueprint, origin)` skill places it bottom-up within reach and
re-places failures.

Ladder (each rung has an automatic success check):

1. Hands: `placeAt`, `breakAt` (Java checks reach / line of sight), held
   item and inventory in the snapshot.
2. Task scripts: coroutine runtime (`task`, `waitTicks`, yielding skills).
3. GameTest harness: first skill tests (walk onto gold, place one block).
4. Build primitives with tests: pillar, wall, floor, clear a site.
5. `build(blueprint)` skill, tested on a hollow 5×5×4 box.
6. Survival logistics: gather wood/stone, craft basics (planks, sticks,
   tools, door), manage inventory, carry enough for a blueprint.
7. LLM blueprints: chat → blueprint → validate (fits area, block budget,
   walls/roof/door) → gather what's missing → build → check the structure
   exists.
8. Polish: windows, materials, style, "next to the station".

Open: what counts as a "house" for the first success check.

### M6: LLM-driven fake player (V1)

- Azem provider config loaded by the Nim library.
- openai_leap calls run off the server thread so a slow LLM never stalls a
  tick.
- Embedded Lua as the per-tick policy layer, same pattern as decompbound.

### Later

- AI brain design beyond V1.
- Jev-style decision models (OpenJev, Laya, etc. via llama.cpp).
- Fabric support.
- Upstream PR of the genny `java` backend to treeform/genny.

## Open questions

- Chat and body are two separate brains: the chat LLM doesn't know the
  folk's current mode or actions, so it can say "I'll look around" while the
  policy chose stay, or claim "sneaking over now" when sneaking isn't an
  option. Give the chat prompt the mode and available actions, or produce
  the reply and the intent from one decision. (Seen in play, 2026-10-11.)
- Movement pace isn't decided: sneak/sprint requests are ignored ("come"
  always walks, sprinting only past 8 blocks). Add a `decide("pace", …)` or
  pace options in the intent menu.

- Prompt caching for folk chat: the rolling 20-line window misses the cache
  once it starts dropping lines. Candidates: `previous_response_id` chains
  (with a reset rule), or forking one stored base-context response and
  sending only the recent window. Rolling window is fast enough for now.

- genny string returns: under ARC/ORC the returned `char*` points at an
  already-freed Nim temporary. Safe only because bindings copy it
  immediately (JNI `NewStringUTF`). Revisit later (threadvar holder).

- Fake player implementation: `ServerPlayer` with a dummy connection, or a
  custom entity?
- Is a direct `ByteBuffer` a genny feature, or wayfolk-specific glue?
- Where does the Nim side live: `wayfolk/native/`, or a separate repo?
- Nim threading and memory model when the server thread calls in (ORC, no
  Nim-spawned threads calling back into Java).
- Error handling across JNI: Nim exceptions → Java exceptions?
- Where provider config lives (mod config file, env vars, or both).
- Lua version and sandbox API surface for wayfolk (decompbound uses 5.3 with
  read-only memory + input bindings).
