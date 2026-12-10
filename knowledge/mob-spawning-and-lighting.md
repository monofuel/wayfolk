# Hostile Mob Spawning & Base Lighting (Java 1.20.1)

## Overworld Hostile Spawning Light Rule (1.18+ / 1.20.1)
In Minecraft Java 1.20.1, ordinary Overworld hostile mobs (Zombies, Skeletons, Creepers, Spiders, Witches, Endermen) can only spawn on solid, opaque full-block tops when **block light level is 0** (and sky light <= 7 at night or underground).
Raising **block light to >= 1** on every spawnable block completely prevents Overworld hostile spawns on that block—even at midnight!

## Torch Light Reach and Spacing
- A **Torch** emits **block light 14** at its own tile (`15` for Lanterns, Glowstone, Jack o'Lanterns, Sea Lanterns).
- Light decays by **1 per taxicab (Manhattan) step** (`|dx| + |dy| + |dz|`).
- At ground level around a floor torch: every block within taxicab distance **13** (`|dx| + |dz| <= 13`) has block light >= 1 and is **100% spawn-proof**.
- **Practical grid spacing:**
  - Flat open ground: place floor torches in a grid every **10–12 blocks** (or every **8–10 blocks** on uneven hills/terraces so elevation steps never leave a dark `light 0` corner).
  - Wall torches mounted 2 blocks up lose 2 levels reaching the floor, so space wall torches **<= 8–10 blocks** apart.

## Common Dark Spots Around a Base
- **Flat building roofs:** Full-block plank/cobble roofs at `y + 3` or `y + 4` are dark at night unless lit with roof torches or topped with bottom-half slabs.
- **Behind buildings and alleys:** Narrow gaps between buildings drop to block light 0 easily—place a torch at every building corner and doorway.
- **Sloped hillsides, mine entrances, and farm perimeters:** Elevation drops eat extra taxicab light steps; light the top and bottom of stairs, mines, and farm corners.
- **Spawn-proof blocks (no light needed):** Bottom-half slabs (like recessed slab roads), glass, leaves, carpets, buttons, and scaffolding never allow hostile mob spawns.

## Nether and Special Mob Light Rules
- **Nether Fortresses & Blazes:** Blazes and Wither Skeletons spawn up to **block light 11** (only light >= 12 stops them).
- **Slimes (swamps / slime chunks) and Silverfish spawners:** Ignore ordinary light level 1; break Silverfish spawners in Strongholds.
- **Passive mobs & crops:** Wheat, carrots, potatoes, and beetroots need light >= 9 to grow, so keeping farm edges well-lit boosts both growth and safety.

## Base Intrusion Diagnosis
If a hostile mob appears inside or right next to the base, there are only two root causes:
1. **Insufficient lighting (`blockLight == 0`):** A solid surface tile inside the base (often a flat roof, narrow alley behind a building, sloped hillside, or dark doorway corner) dropped to block light 0. Run `light_base` or place torches so every spawnable block has `blockLight >= 1`.
2. **Perimeter hole or open access:** A missing wall/fence block, an unlit mine shaft opening directly into the base, a 1-block climbable snow/dirt ledge beside a fence, or an open door allowed a mob to walk in from outside. Seal perimeter gaps, close doors, and torch mine entrances.
