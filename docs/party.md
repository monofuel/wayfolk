# Party Mode (Co-op Squad & RPG Roles)

## Objective

Let one or more Wayfolk companions adventure alongside a human player as an active RPG-style party—following in smart formation, lighting dark caves, calling out ores and hazards, defending the player, carrying spare gear, and assisting with whatever the player is pointing at—without clunky menus or chat spam.

Party Mode is especially geared toward natural co-op play over text chat, [voice](voice.md), and VR (Vivecraft), where saying *"watch my back"*, *"help me find diamonds"*, or *"torch here"* should immediately turn the bot into an attentive teammate.

## Core Principles

1. **Natural join and disband.**
   No slash-command party UI is required. Ordinary requests like *"come with me"*, *"watch my back"*, or *"help me mine diamonds"* enter Party Mode anchored to the speaker. Saying *"head back to base"*, *"wait here"*, or *"we're done"* disbands the party cleanly (optionally returning to base and depositing overflow loot).
2. **Anchored to the leader.**
   While in a party, autonomous [idle chores](idle.md) pause so companions never wander off to farm or build roads across the map. Every sub-action respects a configurable leash around the leader (`~6–12` blocks).
3. **Zero body-blocking.**
   Party members hold a ~3–6 block shoulder/trailing offset so they never step into the player's crosshair, block doorways, or push the player off ledges or into lava.
4. **High-signal callouts only.**
   Follow the project's chat rule: never narrate routine steps or telemetry. Speak (in [persona](personas.md)) only for genuinely useful teammate callouts (*"Creeper behind you!"*, *"Diamonds on the left wall"*, *"Running low on torches"*).
5. **Scales from 1 companion to a full squad.**
   Works seamlessly with a single bot wearing multiple hats today, and naturally specializes across multiple companions later (e.g. one Vanguard + one Torchbearer + one Quartermaster).

## RPG Party Roles

A player can request a role directly (*"be my bodyguard"*, *"handle torches"*), swap roles mid-expedition, or let a companion pick a default role aligned with its [persona](personas.md):

| Role | Primary Responsibilities | Natural Persona Fit |
|---|---|---|
| `vanguard` *(Bodyguard / Tank)* | Keeps best armor and offhand shield ready, intercepts mobs targeting or approaching the leader, kites creepers away from the player, and tosses food/golden apples when the leader's HP is low. | Gruff Protector, Yandere |
| `scout` *(Torchbearer / Lookout)* | Automatically places torches when cave/surface block light hits `0`, warns on creepers, lava drops, and spawners, bridges small gaps/streams, and calls out exposed ores. | Golden Retriever, Comic Relief, Dandere |
| `quartermaster` *(Pack Mule / Support)* | Sweeps stray drops left by the leader, carries spare pickaxes/torches/cobblestone/food, tosses replacement supplies on request, and deposits expedition loot back at base chests. | Gentle Giant, Kuudere, Tsundere |
| `buddy` *(Co-op Partner)* | Mirrors the leader's activity: mines exposed ore veins or widens tunnels, flanks mobs the leader engages, and interacts with blocks the leader points at (`players[i].look`). | Friendly Teammate, Brooding Loner |

## Shared Party Objectives

Party Mode combines a **role** with an optional **objective** so the companion stays helpful without leaving the leader:

- **`escort` ("Watch my back"):** Combat-first bodyguard stance—shield up against skeletons/blazes, intercept melee threats targeting the leader, warn on rear creepers.
- **`mine_assist` ("Help me find diamonds / iron"):** Stay close underground, place torches on dark walls behind/beside the leader, scan nearby exposed blocks for requested ores (`diamond_ore`, `iron_ore`, `ancient_debris`) and lava hazards, call out and mine exposed veins within leash range, and sweep drops.
- **`explore` ("Explore with me"):** Loose overland/Nether formation, breadcrumb torches for navigation, safe cobble bridging across water or Nether gaps, structure callouts (villages, fortresses, bastions).
- **`point_assist` ("Help me here"):** Uses `players[i].look` (already streamed at 20 Hz) so the player can look at a block and say *"dig that"*, *"fill that hole"*, *"light there"*, or *"bring me slabs"*.

## Engine Integration

Most building blocks already exist (`follow`, `players[i].look`, `combat.nim`, `cliffDirMask`, `drops`, `eatFood`, `craft`, `transfer`, `personas`, `voice`). Only three compact additions are needed:

1. **Leader-aware threat detection (`Survival.java`):**
   Extend the `survival` query (and optionally threat snapshot) so a party companion detects hostiles targeting or within danger radius of `party.leader`, not only mobs targeting the bot itself.
2. **1-byte block light level in the 20 Hz snapshot (`bridge.nim` / `Snapshot.java`):**
   Expose `blockLight` (`0..15`) at the actor's feet so `scout` / `mine_assist` knows the exact tick a cave or dark base corner hits `blockLight == 0` (Java 1.20.1 Overworld spawn threshold; see `knowledge/mob-spawning-and-lighting.md`) and places a torch without spamming `region` queries.
3. **Unified party coordinator (`native/bot/party.nim` + `tkParty` + `memory.party`):**
   Persist `{ leader, role, goal, leashRadius, autoTorch, autoPickup }` in `memory.party`, managed by `tkParty` with clean priority layers:
   - Survival self-defense / auto-eat / lava & cliff guard
   - Defend leader from nearby hostiles / creeper warning
   - Place torch when `autoTorch` and `blockLight == 0` (carrying torches)
   - Mine exposed target ore or sweep nearby drops within `leashRadius`
   - Maintain shoulder/trailing formation (`3..6` blocks from `leader`, overland `-999` or cave nav)

## Implementation Roadmap

1. **Phase 1 — Core Party Formation, Leader Defense & Torchbearer:**
   - Add `blockLight` to the 20 Hz actor snapshot and leader-proximity hostiles to `Survival.java`.
   - Implement `native/bot/party.nim` (`tkParty`) with `vanguard`, `scout`, `quartermaster`, and `buddy` roles, `join_party` / `leave_party` / `set_party_role` actions in `policy.lua`, and automatic pause of idle chores while in a party.
   - Add Forge GameTests: (a) `partyBodyguardDefendsLeader` (`Difficulty.NORMAL` zombie attacking leader -> bot intercepts and defeats it), (b) `partyTorchbearerLightsDarkCave` (bot follows leader into `blockLight == 0` tunnel and places torches automatically).
2. **Phase 2 — Mining Buddy, Point-Assist & Supply Handoff:**
   - Add `mine_assist` exposed-ore scan + callout + vein mining within leader leash, plus `quartermaster` drop sweeping and low-HP food/tool toss to leader.
   - Wire `point_assist` actions using `players[i].look` (`dig_there`, `place_there`, `fill_there`).
   - Add Forge GameTest verifying `mine_assist` spots and mines exposed ore beside leader while keeping formation.
3. **Phase 3 — Multi-Bot Squad Coordination:**
   - Assign distinct formation slots (left flank, right flank, rear guard) when multiple bots share the same `party.leader` so squad members spread out naturally instead of clustering on one tile.
