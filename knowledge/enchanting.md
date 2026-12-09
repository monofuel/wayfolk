# Enchanting

Mechanics and survival play notes for enchanting in Minecraft Java Edition 1.20.1
(reference: [Enchanting mechanics](https://minecraft.wiki/w/Enchanting_mechanics),
[Enchanting Table](https://minecraft.wiki/w/Enchanting_Table)).

## Enchanting table recipe and materials

An enchanting table requires **1 book**, **2 diamonds**, and **4 obsidian** in a
3×3 crafting table grid. A book takes **3 paper** (from 3 sugar cane) and
**1 leather** (from cows, horses, llamas, hoglins, or 4 rabbit hides).

Obsidian only drops when mined with a **diamond pickaxe** or netherite pickaxe.
Pouring water onto lava source blocks creates obsidian safely in place. Always
mine with a diamond pickaxe before counting obsidian as obtainable.

## Bookshelf placement for level 30

In Java Edition 1.20.1, each active bookshelf raises the maximum offered
enchantment level up to a cap of **15 bookshelves** (Level 30). Additional
bookshelves beyond 15 add no bonus.

- **Exact offset:** Every bookshelf must sit **2 blocks away horizontally** from
  the enchanting table along a 5×5 perimeter ring (corners included), either at
  the **same Y level** as the table (`dy = 0`) or **one block higher** (`dy = 1`).
- **Clear 1-block gap:** The intermediate cell directly between the table and
  each bookshelf (`dx/2, dy, dz/2`) must be air or another block in
  `#minecraft:enchantment_power_transmitter` (`#minecraft:replaceable`, such as
  air or tall grass).
- **Do not put torches, carpets, chests, or snow layers in the gap.** A torch or
  carpet placed between the table and a bookshelf breaks that shelf's power link
  even though a player can walk through it. Place torches on outer walls or the
  entrance frame instead.

**Example layout:** Inside a 7×5×7 enchanting room, place the enchanting table
at the center `(3, 1, 3)`, leave the entire 3×3 inner ring (`2..4, 1..2, 2..4`)
strictly empty air, and arrange 15 bookshelves on the 5×5 ring (`1..5, 1..2, 1..5`)
with the front entrance clear so you can walk straight up to the table.

## Crafting bookshelves in survival

One bookshelf costs **6 planks** and **3 books** (9 paper + 3 leather). A full
15-bookshelf setup requires **90 planks**, **45 books** (**135 sugar cane** and
**45 leather**). You can build and use the enchanting room early with fewer
bookshelves and add more shelves as leather and sugar cane are collected.

## Lapis lazuli and experience costs

Enchanting an item requires both **lapis lazuli** and **experience (XP) levels**:

- **Requirement vs. cost:** The three offered slots require an XP level threshold
  (up to level 30 in the third slot with 15 bookshelves), but actually consume
  only **1, 2, or 3 XP levels** plus **1, 2, or 3 lapis lazuli** respectively.
- **Lapis lazuli ore** generates from `Y = -64` to `Y = 64`, peaking at `Y = 0`,
  and requires a **stone pickaxe or better**.
- **Peaceful / non-combat XP sources:** Mining **coal ore, redstone ore, lapis
  ore, diamond ore, emerald ore, or nether quartz** drops XP orbs directly.
  Collecting smelted items (such as iron ingots or charcoal) from a furnace also
  awards stored XP. Always walk close enough to collect XP orbs after mining.

## Enchanted diamond gear progression

A full set of diamond gear requires **24 diamonds** for armor (helmet 5,
chestplate 8, leggings 7, boots 4), **3 diamonds** for a pickaxe, and **2
diamonds** for a sword (**29 diamonds** total, plus **2** for the enchanting
table).

Enchant your **diamond pickaxe first** if possible: rolling **Fortune** or
**Efficiency** + **Unbreaking** speeds up mining the remaining diamonds and
obsidian. Each piece must be unenchanted when placed in an enchanting table;
combining enchanted items or books later requires an anvil and incurs prior-work
XP penalties (capped at 39 levels before showing "Too Expensive").
