# LLM harness design

How wayfolk lets LLMs drive player bots, how the bots should get better over
time, and how Lua gets tested. This is a design doc: sections marked
**built** exist today, everything else is a direction.

## Scope

A harness for LLMs to drive player bots in Minecraft. No model training,
fine-tuning or weight changes. Bots improve through the harness: skills,
tests, memory and prompts.

## Shape today (built)

Two clocks, as in decompbound:

- **Fast clock, every server tick (20 TPS):** Java fills a snapshot
  `ByteBuffer` (folk state, 9×5×9 block grid, human players), Nim runs each
  folk's sandboxed Lua `update()`, and Lua sets the folk's inputs. Costs about
  15 µs fill + 21 µs Nim/Lua per tick.
- **Slow clock, on events:** the local LLM (Nemotron 3.5 Lightning on Azem)
  answers chat (~0.5 s, reasoning off) and typed `decide()` questions
  (~0.6 s, Chat Completions structured output) on worker threads. Results
  arrive as Lua events (`on_decision`) a few ticks later; the tick never
  waits on a model.
- Lua API: `me`, `players`, `blocks.at/solid`, `tick`; `move`, `look`,
  `lookAt`, `jump`, `sprint`, `sneak`, `say`, `log`, `decide`. Events
  `on_chat`, `on_decision`. 200k-instruction budget per call; errors idle
  the folk.
- Cloud-written `skills.lua` and `policy.lua` live in `<gameDir>/wayfolk/lua/`
  and hot reload on save.

Today the LLM only chats and picks from menus. Everything below is about
letting it write Lua.

## How the LLM should write Lua

### Layers

| Layer | Written by | Changes |
|---|---|---|
| Native API (Nim) | humans / cloud AI | rarely |
| Core skills (`skills.lua`) | cloud AI | when the API grows |
| Learned skills | the local LLM, through the promotion pipeline | as it learns |
| Policy (`policy.lua`) | cloud AI, LLM may patch | occasionally |
| Task scripts | the local LLM, per request | every request |

### Task scripts (core idea)

A request ("build me a pillar", "go stand on the gold block") becomes a
one-off Lua coroutine. Skills used inside a task can yield until done, so
scripts read top to bottom:

```lua
task("pillar", function()
  walkTo(target.x, target.z, 1)   -- yields each tick until arrived
  for i = 1, 5 do placeBelow(); jump(); waitTicks(10) end
  return true
end)
```

The harness steps the coroutine once per tick under the instruction budget,
with a tick timeout, and reports success, the error, or the timeout back to
the LLM.

### What the LLM sees

- An API reference (generated from the registered functions, so it can't
  drift) and the list of existing skills with one-line descriptions.
- A compact snapshot summary (position, nearby players, notable blocks).
- The goal, and for retries the previous script plus its error, log lines
  and what the success check saw.
- Relevant lessons and world/user memory (see below).

### Validation before anything runs

1. Compile in a fresh sandbox; reject on syntax errors.
2. Dry run against a recorded snapshot to catch runtime errors cheaply.
3. For skills: pass the skill's GameTest (see Testing) before promotion.
4. Run live; a broken script never replaces working code (decompbound's
   guarded hot swap).

### Reasoning effort per purpose

| Job | Effort |
|---|---|
| Chat replies | `none` |
| Quick picks (`decide`) | `none`, or a decision model such as Kev |
| Writing / repairing Lua, planning | on |

### Lessons from decompbound

decompbound rewrites the whole policy each LLM turn: small policies on top of
a fixed, human-seeded skill library and native pathfinding, with `-- NOTE:`
and `-- LEARN` lines in the output routed to notes and a knowledge base.
Rewrites throw away what worked, so wayfolk adds learned skills and task
scripts on top instead of rewriting.

## How bots improve over time (harness only)

- **Skill library (Voyager-style).** A task script that succeeds can be
  promoted into a named, described skill available to every folk. New tasks
  retrieve and compose existing skills, so capability compounds.
- **Tests gate promotion.** A learned skill joins the library only after its
  GameTest passes; the whole library re-runs as a regression suite, so a
  "fix" can't silently break something else.
- **Reflection memory.** After a failure the LLM writes a short lesson
  ("water at the farm edge, path around it"); relevant lessons are added to
  future prompts.
- **World and user memory.** Named places (home, farm, station), who's who,
  and preferences ("monofuel likes trains").
- **Auto-curriculum.** The bot proposes its next goal just past what it can
  do, with a success check, so it practices in a test world.
- **Sleep-time consolidation.** At in-game night or when no human is online,
  run with reasoning on: merge notes, refactor duplicate skills, retry failed
  tasks in test arenas, plan the next goals. Azem tokens are free.
- **Learning by demonstration.** A human does something once while the bot
  watches (positions and block changes in the snapshot); the LLM writes a
  skill that reproduces it and asks for confirmation.
- **Shared culture.** Skills one folk learns are available to all; each folk
  keeps its own personality and memory.
- **Feedback.** Chat corrections ("no, I meant come here"), `/wayfolk
  good|bad`, and whether the player stuck around become prompt inputs and
  test cases.

## Testing

### Layers

1. **Nim unit tests** with synthetic buffers (`native/tests/test_policy.nim`):
   fast, no Minecraft. Good for the runtime and simple skill logic.
2. **GameTest skill tests**: a real world, real physics, one arena per test,
   headless. The reliability gate for Lua the LLM writes.
3. **Watching in game**: the same tests run visibly with `/test`.

### The GameTest framework

Mojang's built-in test harness (since 1.17), exposed by Forge. We already
run it: `./gradlew runGameTestServer` boots a headless server, runs every
registered test, and exits with pass/fail ("All 0 required tests passed"
so far).

- **A test** is a method annotated `@GameTest` that takes a
  `GameTestHelper`, plus a **structure template**: a small saved build
  (`.nbt`, made in game with a structure block) pasted into the world as the
  test's arena. Each test gets its own arena, and many run in parallel.
- **Registration (Forge 47):** `@GameTestHolder(modid)` on the class (and
  `@PrefixGameTestTemplate(false)` to use plain template names), or the
  `RegisterGameTestsEvent`. Templates live under
  `src/main/resources/data/wayfolk/structures/`.
- **`@GameTest` fields:** `template`, `timeoutTicks`, `setupTicks`,
  `batch`, `rotationSteps`, `required`, and **`attempts` /
  `requiredSuccesses`**, which run a test several times and require N
  passes. That is a built-in reliability bar for nondeterministic, LLM-written
  behavior.
- **`GameTestHelper`:** `setBlock`, `spawn`, `makeMockServerPlayerInLevel`,
  `assertBlockPresent`, `runAtTickTime`, `succeedWhen` (re-checked every tick
  until it passes or times out), `succeed`, `fail`, `startSequence` for
  multi-step scripts, `getLevel`, coordinates relative to the arena.
- **In game:** `/test runall`, `/test runthis` (the test nearest you),
  `/test runfailed`, so you can watch a folk attempt a skill in its arena.

### Skill tests for wayfolk

- Each skill has a test: an arena template, a folk spawn point, the Lua to
  run (the skill under test), and a success check written against the
  world, not against the bot's own report.

  Example: arena with a gold block across a 1-block gap; spawn a folk, run
  `walkTo` onto the gold; `succeedWhen` the folk stands on gold;
  `timeoutTicks = 600`, `attempts = 5`, `requiredSuccesses = 4`.
- Folks in tests are real `FolkPlayer`s driven through the normal snapshot
  path, so tests exercise exactly what runs in play.
- The LLM gets the failure (which check failed, at which tick, plus the
  folk's Lua log) when a candidate skill fails its test, and retries.
- Success rates per skill (and per model or prompt) form a scoreboard, like
  decompbound's story percents.

## Example problems

| Works with today's API | Needs more perception | Needs hands (mine/place/use) |
|---|---|---|
| patrol between two spots | find a block type beyond the 9-block grid | chop a tree |
| keep 5 blocks away / circle around a player | named places / points of interest | build a 3×3 wall or a pillar |
| climb a staircase or hill | day/night, weather | dig a staircase down |
| stand on the nearby gold block | items on the ground | bridge a gap |
| avoid water and lava | | light an area with torches |
| hide and seek (break line of sight) | | farm and replant wheat |
| formations with several folks | | fetch from a chest |

## Known gaps (from play, 2026-10-11)

- Chat and body are separate brains; the chat LLM doesn't know the folk's
  mode or actions.
- Movement pace (sneak/sprint) isn't decided.
