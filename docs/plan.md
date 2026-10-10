# wayfolk plan

## Goal

A Forge 1.20.1 mod that adds AI-controlled fake players. Java is a thin shim
for Forge events and world access. Most of the mod is a Linux `.so` written in
Nim, bound to Java through a new genny JNI backend.

## Decisions

| | |
|---|---|
| Minecraft / loader | 1.20.1, Forge 47.4.26. Fabric later. |
| Mod dependencies | None. |
| Mod logic | Nim, compiled to `libwayfolk.so` (Linux x86_64 first). |
| Java ↔ Nim | In-process JNI. No sockets or second process. |
| Bindings | genny, new `java` backend on the `java-jni` branch. |
| AI, V1 | LLMs via openai_leap. Jev-style decision models later. |
| Scripting | Lua embedded in the Nim library, as in decompbound. |
| Not used | Mineflayer, JNA, FFM (final only in Java 22+; MC runs 17/21). |
| Test env | `wayfolk` Prism instance, peaceful world, no other mods. |

## Performance

Performance is a first-class requirement. Nothing between the game world and
the AI should limit how fast it gets feedback. Avoid per-tick allocation,
copying and serialization on the hot path, and measure before and after
changes to the bridge.

## LLM providers

Configurable, OpenAI-compatible, through openai_leap (`newOpenAiApi(baseUrl,
...)`). First two providers:

| Provider | Base URL | Notes |
|---|---|---|
| OpenRouter | `https://openrouter.ai/api/v1` | Key from `OPENROUTER_API_KEY`. |
| Azem LM Studio | `http://10.11.2.22:1234/v1` | Local, always on. Free to use heavily. |

Models loaded on Azem as of 2026-10-10:

- `nvidia/nemotron-3-nano-4b@q8_0`
- `nvidia/nemotron-3.5-lightning-30b-a3b@q8_0`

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

### M3: genny parity

Enums, objects, ref objects (Java handle class with `close()`), seqs, strings,
errors. Match the feature table in genny's README for the other languages.

### M4: tick bridge

- One Nim call per server tick.
- World state goes through a direct `ByteBuffer` (`GetDirectBufferAddress`),
  so there is no copy or serialization each tick. Nim writes actions back into
  a buffer.
- Measure the per-tick call cost.

### M5: first fake player

Spawn one AI-controlled player entity from Java and drive its movement from
Nim actions.

### M6: LLM-driven fake player (V1)

- Provider config (OpenRouter, Azem) loaded by the Nim library.
- openai_leap calls run off the server thread so a slow LLM never stalls a
  tick.
- Embedded Lua as the per-tick policy layer, same pattern as decompbound.

### Later

- AI brain design beyond V1.
- Jev-style decision models (OpenJev, Laya, etc. via llama.cpp).
- Fabric support.
- Upstream PR of the genny `java` backend to treeform/genny.

## Open questions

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
