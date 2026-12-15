# Hostile Mob Spawning, Base Dimensions & Mob-Proofing (Java 1.20.1)

## Player/bot dimensions & interior clearance

- **Player & bot hitbox:** **1 block wide × 2 blocks tall** (1x2 footprint, exact height `1.8` blocks).
- **Doorways:** Always a clear **1×2 (1x2) vertical opening** fitted with a closed wooden door (`oak_door`, etc.)—never leave 1-block crawl holes or block the upper door tile.
- **Interior headroom:** Build houses, workshops, and storage rooms with **3 blocks of clear interior headroom** (`dy = 1..3`, solid roof at `dy = 4`) so 1×2 players and bots walk, jump, and pathfind freely without bumping ceilings or getting trapped.
- **Never wall off doorways:** During building or post-explosion breach repair, always preserve doors and the 1-block walk-in clearance on both sides of every doorway.

## Overworld hostile spawning light rule (1.18+ / 1.20.1)

In Minecraft Java 1.20.1, ordinary Overworld hostile mobs (Zombies, Skeletons, Creepers, Spiders, Witches, Endermen) can only spawn on solid, opaque full-block tops when **block light level is 0** (and sky light `<= 7` at night or underground).
Raising **block light to `>= 1`** on every spawnable block completely prevents Overworld hostile spawns on that block—even at midnight.

### Torch light reach and spacing
- A **Torch** emits **block light 14** at its own tile (`15` for Lanterns, Glowstone, Jack o'Lanterns, Sea Lanterns).
- Light decays by **1 per taxicab (Manhattan) step** (`|dx| + |dy| + |dz|`).
- At ground level around a floor torch, every block within taxicab distance **13** (`|dx| + |dz| <= 13`) has block light `>= 1` and is **100% spawn-proof**.
- **Practical spacing:**
  - Flat open ground: place floor torches in a grid every **10–12 blocks** (or every **8–10 blocks** on uneven hills/terraces so elevation steps never leave a `light 0` corner).
  - Wall torches mounted 2 blocks up lose 2 levels reaching the floor; space them **<= 8–10 blocks** apart.

## Mob-proofing base structures & perimeters

- **Solid enclosure:** Every building needs a solid floor (`dy = 0`), solid exterior walls, a solid roof (`dy = 4`), interior torch lighting, and a **closed wooden door** (run `light_base` to both light dark `light == 0` tiles and close open house doors).
- **Windows (Baby Zombies & Skeletons):** Baby Zombies (`1×1` hitbox) walk straight through open 1×1 gaps and Skeletons shoot arrows through them. Fill every window with **fences or glass**—never leave bare wall openings.
- **Spider-proofing:** Spiders (`2×1`) climb vertical walls; enclose roofs cleanly or build `perimeter_wall` / `fortress_wall` (a 3-block-tall stone wall with a **1-block outward overhang lip** on top, a lit parapet, and a clear 1×2 wooden doorway) so climbing spiders are blocked at the lip while 1×2 players and bots walk straight through.
- **Flat roofs & alleys:** Full-block flat roofs at `y + 3`/`y + 4` and narrow alleys between buildings drop to `blockLight == 0` at night—torch roofs (or cap with bottom-half slabs) and place torches at building corners and doorways.
- **Swamps, rivers & shorelines:** Drowned (including Trident Drowned) spawn in dark water (`blockLight == 0`) and attack from shorelines even in daytime. Keep docks, swamp paths, and shorelines well lit.
- **Mine entrances & stairs:** Unlit staircase mines act as funnels bringing Zombies, Skeletons, and Creepers straight into the base. Light the top, landing, and walls of every mine shaft and add a door/gate at the base entrance.
- **Spawn-proof blocks (no light needed):** Bottom-half slabs (e.g. slab roads), glass, leaves, carpets, buttons, and scaffolding never allow hostile spawns.

## Nether & special mob light rules

- **Nether Fortresses & Blazes:** Blazes and Wither Skeletons spawn up to **block light 11** (only light `>= 12` stops them).
- **Slimes (swamps / slime chunks) & Silverfish spawners:** Ignore ordinary light level 1; break Silverfish spawners in Strongholds (`open_end_portal`).
- **Crops & farms:** Wheat, carrots, potatoes, and beetroots require light `>= 9` to grow, so lighting farm perimeters keeps both crops growing at night and creepers off the farmland.

## Base intrusion diagnosis

When a hostile mob appears inside or beside the base, check two root causes:
1. **Dark tile (`blockLight == 0`):** A roof, alley, sloped hillside, shoreline, or mine entrance dropped to light 0. Run `light_base` to scan and torch dark spots.
2. **Open access or breach:** An open wooden door, bare window opening, climbable 1-block dirt/snow ledge beside a perimeter fence, or an unpatched creeper wall breach let a mob walk in. Close doors (`light_base`), bar windows, and patch breaches (`salvage_drops` / repair).
