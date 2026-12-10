# Netherite Upgrades and Bastion Remnants (Java 1.20.1)

## Ancient Debris Mining at Y=15
Ancient Debris generates exclusively in the Nether, most abundantly at **Y = 15** (range Y = 8 to 22).
It is blast-resistant and fireproof, and requires a **Diamond Pickaxe** or **Netherite Pickaxe** (`minTier = 3`).
In Peaceful mode you can safely tunnel at Y = 15 (`bot.mine_resource('ancient_debris', 4)`) without mob threats, watching for lava pockets.

## Smelting Scrap and Crafting Netherite Ingots
Smelt each `ancient_debris` in a furnace or blast furnace to produce `netherite_scrap` (`bot.smelt('netherite_scrap', 4)`).
Combine **4 Netherite Scrap + 4 Gold Ingots** at a crafting table to craft **1 Netherite Ingot** (`bot.craft('netherite_ingot', 1)`).

## Smithing Templates and Bastion Remnants (1.20+)
In Minecraft 1.20.1, upgrading Diamond gear to Netherite at a **Smithing Table** requires three items:
1. One **Netherite Upgrade Smithing Template** (`netherite_upgrade_smithing_template`)
2. One piece of **Diamond armor or tool**
3. One **Netherite Ingot** (`netherite_ingot`)

Templates are found in **Bastion Remnant** chests (100% guaranteed in Treasure Room chests, 10% in other Bastion chests).
Once you have your first template, duplicate it at a crafting table with **7 Diamonds + 1 Netherrack + 1 Template -> 2 Templates**.
In Peaceful mode, Piglin Brutes do not spawn, so Bastion chests can be looted safely without combat.

## Upgrading Gear at a Smithing Table
Craft a Smithing Table (`bot.craft('smithing_table', 1)` = 4 planks + 2 iron ingots) and place it in your base.
With a `netherite_upgrade_smithing_template`, `netherite_ingot`, and Diamond gear carried or equipped, run `bot.upgrade_netherite([item])` to upgrade while preserving all enchantments and durability.
Netherite gear gains fire/lava item immunity, higher durability, knockback resistance on armor, and higher mining speed.
