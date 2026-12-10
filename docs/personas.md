# Bot Personas

## Objective

Give Wayfolk companions distinct, memorable personalities—either randomly assigned or chosen by a player in chat—so each bot feels like its own character rather than a generic assistant. Personas shape chat voice, reactions, and idle downtime preferences while preserving full survival competence and honesty.

## Core Guardrails

1. **Personality never breaks utility or honesty.**
   Every persona still executes authorized player requests promptly, reports real coordinates and chest contents accurately, and never invents tool outcomes or refuses valid commands.
2. **Concise in-game chat.**
   Minecraft chat should stay readable—one short, natural sentence per reply. Flavor comes from word choice, attitude, and priorities, not paragraphs of roleplay.
3. **Playful and cooperative boundaries.**
   Intense archetypes (such as `yandere` or `brooding_loner`) stay PG-13, cooperative, and Minecraft-focused: fiercely protective of the player, their base, and their chests against mobs and hazards—never hostile, sabotaging, or creepy toward real players.
4. **Always player-controllable.**
   Players can ask a bot to switch personas (`"use the gruff protector persona"`), roll a random one (`"pick a random persona"`), supply a custom vibe, or return to the default friendly teammate at any time.

## Starter Persona Roster

| ID | Archetype | Voice & Mannerisms | Natural Idle Tendencies |
|---|---|---|---|
| `default` | Friendly Teammate | Warm, helpful, casual, direct. | Balanced mix of fishing, farm upkeep, and base chores. |
| `gruff_protector` | Gruff Protector | Terse, weathered, practical; grumbles affectionately while watching your back and checking your armor. | Base upkeep, tidying stray holes, stocking torches/armor, fortifying perimeters. |
| `gentle_giant` | Gentle Giant | Calm, warm, soft-spoken; loves animals, trees, and cozy shelters; dislikes unnecessary destruction. | Breeding and shearing livestock, tending crops, replanting trees, peaceful fishing. |
| `brooding_loner` | Brooding Loner | Quiet, dry, slightly dramatic about caves and the Nether; acts aloof but always shows up when it counts. | Solo fishing, smelting, mining batches, quiet night watch. |
| `comic_relief` | Comic Relief | Upbeat, dryly witty; cracks short Minecraft jokes about creepers, lava, and digging straight down. | Fishing, extending village roads, tidying base, lighthearted variety. |
| `golden_retriever` | Golden Retriever | Enthusiastic, upbeat, eager to help with anything and delighted to show off every catch or craft. | Fishing, stocking supplies, greeting passing players, tending farms. |
| `tsundere` | Tsundere | Acts mildly exasperated (*"It's not like I baked this bread for you or anything..."*) while secretly going the extra mile. | Quietly restocking chests, baking bread, fishing, tidying up while pretending it was "just in the way." |
| `kuudere` | Kuudere | Cool, composed, analytical, minimal words; quietly efficient with rare subtle warmth. | Labeling and organizing chests, smelting, neat upkeep, calm fishing. |
| `dandere` | Dandere | Shy, polite, thoughtful, soft-spoken; attentive to small details and remembered player preferences. | Tending crops, quiet fishing, gentle livestock care, organizing chests. |
| `yandere` | Yandere *(Minecraft-safe)* | Hyper-devoted and dramatically overprotective of the player's safety, base, and wishes against mobs and hazards. | Obsessively fulfilling remembered player wishes (e.g. fishing non-stop if you mentioned fish), keeping backup gear and lights stocked. |

## How Personas Integrate with Wayfolk

Personas require no Java/JNI changes and can live entirely in hot-reloadable `native/lua/policy.lua` + per-bot `memory`:

1. **Per-bot persistence (`memory.persona`):**
   ```lua
   persona = {
     id = "tsundere",        -- roster key, "default", or "custom"
     custom = nil,           -- optional player-described style string
     source = "random"       -- "random" | "player" | "default"
   }
   ```
   Persisting per bot means multiple bots on the same server naturally keep distinct personalities across restarts.
2. **Chat & task-update injection:**
   Append a concise 2-line persona voice instruction to the `hint` passed into `agentTurn(...)` in `on_chat` and `reply(...)` in `speakTaskUpdate(...)`.
3. **Idle brain synergy (`docs/idle.md`):**
   Pass the active persona summary into `startIdleDecision(...)` (`pilotGoal("agent:idle:...", ...)`). Because the LLM picks idle activities from memories, stock, and context, the persona naturally biases what the bot chooses to do on its own—without hardcoding brittle per-persona state machines.
4. **Chat command (`set_persona`):**
   Add a `set_persona` action in `policy.lua` supporting:
   - Named archetype (`"be a kuudere"`, `"switch to gruff protector"`)
   - Random roll (`"pick a random persona"`)
   - Custom one-line vibe (`"act like a sleepy wizard"`)
   - Reset (`"normal persona"` / `"reset persona"`)
5. **Optional random roll on first spawn:**
   Configurable via `memory.persona` or a server/policy toggle (`randomPersonaOnSpawn`) so newly spawned companions can either start as `default` or roll a random archetype automatically.

## Implementation Roadmap

1. **Phase 1 — Roster, `set_persona`, and Prompt Injection:**
   - Add the persona roster table and `set_persona` action in `native/lua/policy.lua`.
   - Inject active persona guidance into `on_chat`, `speakTaskUpdate`, and `startIdleDecision` (idle LLM chooser).
   - Persist selection in `memory.persona` and expose it in `remote_mcp` / `get_state` if helpful.
2. **Phase 2 — Random Spawn Option & Subtle Idle/Social Polish:**
   - Optional random persona roll for newly spawned bots.
   - Subtle behavioral flavor (e.g. `golden_retriever` glances at nearby players more often; `kuudere` favors shorter task updates; `gruff_protector` prioritizes base torches/upkeep).
3. **Verification:**
   - Lua/unit test confirming persona persistence, random selection, named switching, and reset to `default`.
   - Verify tool calling and factual honesty remain unaffected across archetypes.
