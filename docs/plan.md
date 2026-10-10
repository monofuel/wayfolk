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
| Not used | Mineflayer, JNA, FFM (final only in Java 22+; MC runs 17/21). |
| Test env | `wayfolk` Prism instance, peaceful world, no other mods. |

## Repos

- `Minecraft/wayfolk`: the mod. Gitea remote `gitea`.
- `Minecraft/genny`: branch `java-jni`. Remotes: `origin` = treeform/genny,
  `monofuel` = monofuel/genny (fork). Work stays on the fork until it is
  solid enough for a PR to treeform.

## Milestones

### M0: Forge scaffold (done)

MDK trimmed to one class that logs hello world. Verified in the headless
GameTest server and in the Prism client.

### M1: genny `java` backend, minimum

Modeled on `python_native`, which already generates C wrappers against a host
runtime's native API plus a module init table.

- `-d:gennyJava` generates:
  - a C file with JNI wrapper functions and a `JNI_OnLoad` that calls
    `RegisterNatives` (no `Java_pkg_Class_method` name mangling, so package
    renames don't break symbols);
  - a `.java` class with `System.load` and `native` declarations, plus the
    "nice API" wrappers genny makes for other languages.
- Hand-declare the few `JNIEnv` functions used, so genny stays stdlib-only.
- Start with procs and consts on primitive types.
- Test in `tests/` the same way as the other languages: a Java test file
  against the existing test library.

### M2: Nim hello world inside wayfolk

- Add a Nim source tree to wayfolk that builds `libwayfolk.so` with genny.
- Bundle the `.so` in the jar; extract and `System.load` it at mod init.
- Java calls a Nim proc at mod load and logs the result.
- Pass bar: hello line from Nim in `runGameTestServer` and in the client log.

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

### Later

- AI brain design.
- Fabric support.
- Upstream PR of the genny `java` backend to treeform/genny.

## Open questions

- Fake player implementation: `ServerPlayer` with a dummy connection, or a
  custom entity?
- Is a direct `ByteBuffer` a genny feature, or wayfolk-specific glue?
- Where does the Nim side live: `wayfolk/native/`, or a separate repo?
- Nim threading and memory model when the server thread calls in (ORC, no
  Nim-spawned threads calling back into Java).
- Error handling across JNI: Nim exceptions → Java exceptions?
