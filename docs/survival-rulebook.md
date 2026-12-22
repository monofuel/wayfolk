# Minecraft Survival Rulebook (P0–P3)

Hard survival rules for Wayfolk bots, adapted to the standalone native Nim + Lua
reflex architecture. These rules are enforced by native code and Lua policies —
never by LLM reasoning, and never by an external protocol bot client. The bot
controls fake players only, so every rule below is a local reflex the bot must
obey before any conversation or project work.

## Priority Interrupt Stack (P0–P3)

The stack is evaluated top-down every tick. A higher priority always preempts a
lower one; P3 mission work runs only when P0–P2 are green.

- **P0 — Instant Death Interrupt (zero LLM reasoning first):** lava or fire,
  drowning, a fall, or a Creeper within 4 blocks → place water, swim up, or
  sprint away immediately. No deliberation, no chat.
- **P1 — Active Threat / Nightfall:** taking mob damage, HP < 50%, or night
  falling in open terrain → raise shield, wall off, or dig in / sleep immediately.
- **P2 — Logistics Floor:** hunger < 16/20, missing food or torches, or tool
  durability < 15% → eat, craft, or return to base before continuing.
- **P3 — Mission:** mine, build, farm, trade, or explore only when P0–P2 are
  green.

## 1. Cardinal Mining & Physics Rules

- **Never dig straight down or straight up.** Use a staircase, or stand two
  blocks back from the edge you are cutting.
- **Carry a water bucket on the hotbar** at all times when mining or exploring.
- **Crouch-walk when bridging or near ledges** with more than 3 blocks of air
  below — hard-coded, not optional.
- **Check for lava before breaking deep blocks** (Y < 0, and anywhere in the
  Nether). Place water first if lava is possible.

## 2. Hunger & Health Math

- Treat **16/20 hunger as empty**: natural regeneration stops below 18/20 and
  sprinting stops at 6/20, so refuel well before either threshold bites.
- **Eat before taking damage** — the slow eating animation lasts about 1.6s, so
  start it early rather than mid-fight.
- **Pre-flight departure checklist** before any trip: a cooked food stack,
  torches plus at least 16 raw logs, a water bucket with cobblestone/dirt
  recovery blocks, and a spare pickaxe if the current one is below 25%
  durability.

## 3. Combat & Mob-Specific Reflexes

- **Creepers:** sprint backward at least 7 blocks; never tank one unshielded.
- **Skeletons:** break line of sight, strafe, and keep the shield up; never walk
  straight into knockback.
- **Endermen:** aim at feet/legs or use a 2-block ceiling to avoid eye contact;
  never stare at their eyes.
- **Cave wall-off:** when cornered by 3+ mobs, place 2 blocks to seal the tunnel
  and buy time.

## 4. Time, Light & Cave Hygiene

- **Sunset is a hard abort trigger:** get to a bed/shelter or a 3-block capped
  hidey-hole. Never "one more tree."
- **Light as you go** (light level > 0) so mobs do not spawn behind you.
- **Persist base X,Y,Z permanently** so the bot can always find home.
- **Respect the 5-minute despawn window** — no naked suicide runs into lava or
  swarms to chase a drop.

## Current Implementation vs Tracked Gaps (`#145`–`#149`)

Wayfolk already enforces much of this natively: the idle/survival LLM prompt
carries the P0–P3 interrupt stack, mining and building reflexes crouch-walk near
ledges and carry water buckets, and combat/mob handling raises shields and
wall-offs. The remaining gaps are queued as Kanban tickets:

- **`#145`** — deepen P0 instant-death reflexes (lava/fire/drowning/fall/Creeper
  proximity) with zero-reasoning interrupts.
- **`#146`** — P1 threat/nightfall responses (shield, wall-off, dig/sleep) wired
  to health and time-of-day signals.
- **`#147`** — P2 logistics floor (hunger, food/torch stock, tool durability)
  gating mission work.
- **`#148`** — mining/physics cardinal rules (staircases, crouch-walk bridging,
  lava checks) hardened across biomes.
- **`#149`** — cave hygiene and despawn discipline (light-as-you-go, base
  persistence, no suicide runs).

Until those land, the native reflexes above are the source of truth; the LLM
prompt only reminds the model of the stack it must not override.