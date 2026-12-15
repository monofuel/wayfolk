package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Difficulty;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.entity.monster.Creeper;
import net.minecraft.world.entity.monster.Zombie;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.enchantment.EnchantmentHelper;
import net.minecraft.world.item.enchantment.Enchantments;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.phys.AABB;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Forge GameTests verifying hostile mob combat/retreat (#14) and post-death
 * dropped equipment recovery with NBT preservation (#26).
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkCombatDeathTests {
    private WayfolkCombatDeathTests() {}

    private static FolkPlayer spawnAt(GameTestHelper helper, String name, BlockPos pos) {
        var server = helper.getLevel().getServer();
        Folks.despawn(server, name);
        if (!Folks.spawn(server, name)) {
            helper.fail("failed to spawn " + name);
            return null;
        }
        FolkPlayer folk = Folks.get(name);
        if (folk == null) {
            helper.fail("missing " + name);
            return null;
        }
        folk.getInventory().clearContent();
        folk.setHealth(folk.getMaxHealth());
        folk.teleportTo(helper.getLevel(), pos.getX() + 0.5, pos.getY(), pos.getZ() + 0.5, 0f, 0f);
        return folk;
    }

    private static void flatFloor(GameTestHelper helper, BlockPos origin, int width, int depth) {
        for (int dx = -1; dx < width + 1; dx++) {
            for (int dz = -1; dz < depth + 1; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.GRASS_BLOCK.defaultBlockState(), 3);
                for (int dy = 0; dy < 5; dy++) {
                    helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
            }
        }
    }

    @GameTest(template = "empty16", batch = "combat", timeoutTicks = 280)
    public static void defendAgainstHostileZombieInSurvival(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        if (prevDiff == Difficulty.PEACEFUL) {
            server.setDifficulty(Difficulty.NORMAL, true);
        }

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 10, 10);

        String name = "CombatFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 5));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));

        Zombie zombie = EntityType.ZOMBIE.create(helper.getLevel());
        if (zombie == null) {
            helper.fail("could not spawn test zombie");
            return;
        }
        zombie.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        zombie.setHealth(12.0f);
        zombie.setPersistenceRequired();
        BlockPos zPos = origin.offset(6, 0, 5);
        zombie.moveTo(zPos.getX() + 0.5, zPos.getY(), zPos.getZ() + 0.5, 0f, 0f);
        helper.getLevel().addFreshEntity(zombie);

        helper.runAfterDelay(5, () -> {
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
            if (!"true".equals(res)) {
                Folks.despawn(server, name);
                zombie.discard();
                server.setDifficulty(prevDiff, true);
                helper.fail("bot.defend failed: " + res);
            }
        });

        helper.runAfterDelay(220, () -> {
            boolean zombieDefeated = !zombie.isAlive() || zombie.getHealth() < 12.0f;
            boolean wearingArmor = folk.getItemBySlot(EquipmentSlot.CHEST).is(Items.IRON_CHESTPLATE);
            boolean folkAlive = folk.isAlive();
            Folks.despawn(server, name);
            if (zombie.isAlive()) zombie.discard();
            server.setDifficulty(prevDiff, true);
            if (!folkAlive || !wearingArmor || !zombieDefeated) {
                helper.fail("combat failed: folkAlive=" + folkAlive + " wearingArmor=" + wearingArmor
                    + " zombieAlive=" + zombie.isAlive() + " zombieHp=" + zombie.getHealth());
                return;
            }
            helper.succeed();
        });
    }

    @GameTest(template = "empty16", batch = "combat_retreat", timeoutTicks = 200)
    public static void retreatFromHostilesWhenLowHealth(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        if (prevDiff == Difficulty.PEACEFUL) {
            server.setDifficulty(Difficulty.NORMAL, true);
        }

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);

        String name = "RetreatFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(6, 0, 5));
        if (folk == null) return;
        folk.setHealth(6.0f);

        Zombie zombie = EntityType.ZOMBIE.create(helper.getLevel());
        if (zombie == null) {
            helper.fail("could not spawn test zombie");
            return;
        }
        zombie.setNoAi(true);
        zombie.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        BlockPos zPos = origin.offset(8, 0, 5);
        zombie.moveTo(zPos.getX() + 0.5, zPos.getY(), zPos.getZ() + 0.5, 0f, 0f);
        helper.getLevel().addFreshEntity(zombie);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        helper.runAfterDelay(120, () -> {
            double dist = folk.distanceTo(zombie);
            boolean alive = folk.isAlive();
            Folks.despawn(server, name);
            zombie.discard();
            server.setDifficulty(prevDiff, true);
            if (!alive || dist < 6.0) {
                helper.fail("expected low-health folk to retreat from hostile, alive=" + alive + " dist=" + dist);
                return;
            }
            helper.succeed();
        });
    }

    @GameTest(template = "empty16", batch = "death_recovery", timeoutTicks = 320)
    public static void recoverDroppedEquipmentAfterDeath(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var rule = helper.getLevel().getGameRules().getRule(GameRules.RULE_KEEPINVENTORY);
        boolean prevKeep = rule.get();
        rule.set(false, server);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 10);
        // Low 1-block cobble curb around the perimeter so death drops never bounce off the floating test island.
        for (int dx = -1; dx <= 12; dx++) {
            helper.getLevel().setBlock(origin.offset(dx, 0, -1), Blocks.COBBLESTONE.defaultBlockState(), 3);
            helper.getLevel().setBlock(origin.offset(dx, 0, 10), Blocks.COBBLESTONE.defaultBlockState(), 3);
        }
        for (int dz = -1; dz <= 10; dz++) {
            helper.getLevel().setBlock(origin.offset(-1, 0, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            helper.getLevel().setBlock(origin.offset(12, 0, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
        }
        BlockPos deathSpot = origin.offset(6, 0, 5);
        BlockPos respawnSpot = origin.offset(2, 0, 5);

        String name = "RecoverFolk";
        FolkPlayer folk = spawnAt(helper, name, deathSpot);
        if (folk == null) {
            rule.set(prevKeep, server);
            return;
        }

        // Give custom-named, enchanted diamond pickaxe and iron chestplate.
        ItemStack luckyPick = new ItemStack(Items.DIAMOND_PICKAXE, 1);
        luckyPick.enchant(Enchantments.BLOCK_EFFICIENCY, 3);
        luckyPick.setHoverName(Component.literal("Lucky Pick"));
        folk.getInventory().add(luckyPick);
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));

        // Kill the folk at deathSpot so vanilla drops items and Folks.recordDeath records coordinates.
        helper.runAfterDelay(5, () -> {
            folk.hurt(folk.damageSources().genericKill(), 1000.0f);
        });

        // Wait for Folks.respawnDead to respawn RecoverFolk, place at respawnSpot, and run recover_death().
        helper.runAfterDelay(45, () -> {
            FolkPlayer respawned = Folks.get(name);
            if (respawned == null || !respawned.isAlive()) {
                rule.set(prevKeep, server);
                Folks.despawn(server, name);
                helper.fail("RecoverFolk did not respawn cleanly after death");
                return;
            }
            respawned.teleportTo(helper.getLevel(), respawnSpot.getX() + 0.5, respawnSpot.getY(), respawnSpot.getZ() + 0.5, 0f, 0f);
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.recover_death()");
            if (!"true".equals(res)) {
                rule.set(prevKeep, server);
                Folks.despawn(server, name);
                helper.fail("bot.recover_death failed: " + res);
            }
        });

        helper.runAfterDelay(260, () -> {
            FolkPlayer respawned = Folks.get(name);
            boolean gotLuckyPick = false;
            boolean wearingChestplate = false;
            if (respawned != null) {
                for (ItemStack s : respawned.getInventory().items) {
                    if (s.is(Items.DIAMOND_PICKAXE)
                            && "Lucky Pick".equals(s.getHoverName().getString())
                            && EnchantmentHelper.getItemEnchantmentLevel(Enchantments.BLOCK_EFFICIENCY, s) >= 3) {
                        gotLuckyPick = true;
                    }
                }
                wearingChestplate = respawned.getItemBySlot(EquipmentSlot.CHEST).is(Items.IRON_CHESTPLATE);
            }
            Folks.despawn(server, name);
            rule.set(prevKeep, server);
            if (!gotLuckyPick || !wearingChestplate) {
                helper.fail("death recovery incomplete: gotLuckyPick=" + gotLuckyPick
                    + " wearingChestplate=" + wearingChestplate);
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Real creeper explosion destroys a base storage chest and scatters diamonds, iron, and tools;
     * verifies the bot automatically detects the spilled drops, sweeps them up before despawn,
     * and stashes them safely into a surviving chest.
     */
    @GameTest(template = "empty16", batch = "creeper_chest_salvage", timeoutTicks = 320)
    public static void creeperBlowsUpChestAndBotRescuesLoot(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var level = helper.getLevel();
        var mobGrief = level.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        mobGrief.set(true, server);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 4, 2));
        // Solid obsidian subfloor + stone floor + cobble walls so explosion drops stay inside the test arena.
        for (int dx = -1; dx <= 12; dx++) {
            for (int dz = -1; dz <= 10; dz++) {
                level.setBlock(origin.offset(dx, -2, dz), Blocks.OBSIDIAN.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, -1, dz), Blocks.STONE.defaultBlockState(), 3);
                for (int dy = 0; dy <= 4; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                if (dx == -1 || dx == 12 || dz == -1 || dz == 10) {
                    level.setBlock(origin.offset(dx, 0, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                    level.setBlock(origin.offset(dx, 1, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                }
            }
        }

        // Surviving backup chest on the west side (safe from blast).
        BlockPos safeChestPos = origin.offset(1, 0, 2);
        level.setBlock(safeChestPos, Blocks.CHEST.defaultBlockState(), 3);

        // Victim storage chest on the east side stocked with valuables.
        BlockPos victimChestPos = origin.offset(9, 0, 5);
        level.setBlock(victimChestPos, Blocks.CHEST.defaultBlockState(), 3);
        if (level.getBlockEntity(victimChestPos) instanceof ChestBlockEntity chest) {
            chest.setItem(0, new ItemStack(Items.DIAMOND, 8));
            chest.setItem(1, new ItemStack(Items.IRON_INGOT, 16));
            chest.setItem(2, new ItemStack(Items.IRON_PICKAXE, 1));
            chest.setChanged();
        }

        String name = "SalvageFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, 0, 7));
        if (folk == null) {
            mobGrief.set(prevMobGrief, server);
            return;
        }

        // Real creeper explosion right next to the victim chest at tick 5.
        helper.runAfterDelay(5, () -> {
            Creeper creeper = EntityType.CREEPER.create(level);
            if (creeper != null) {
                creeper.moveTo(victimChestPos.getX() + 0.5, victimChestPos.getY(), victimChestPos.getZ() + 1.1, 0f, 0f);
                level.addFreshEntity(creeper);
                level.explode(creeper, creeper.getX(), creeper.getY() + 0.5, creeper.getZ(), 2.5f, Level.ExplosionInteraction.MOB);
                creeper.discard();
            }
        });

        helper.runAfterDelay(260, () -> {
            int chestDiamonds = 0;
            int chestIron = 0;
            int chestPick = 0;
            if (level.getBlockEntity(safeChestPos) instanceof ChestBlockEntity safe) {
                for (int i = 0; i < safe.getContainerSize(); i++) {
                    ItemStack s = safe.getItem(i);
                    if (s.is(Items.DIAMOND)) chestDiamonds += s.getCount();
                    else if (s.is(Items.IRON_INGOT)) chestIron += s.getCount();
                    else if (s.is(Items.IRON_PICKAXE)) chestPick += s.getCount();
                }
            }
            AABB arena = new AABB(origin.offset(-1, -2, -1), origin.offset(13, 5, 11));
            int groundValuables = 0;
            for (ItemEntity ie : level.getEntitiesOfClass(ItemEntity.class, arena)) {
                ItemStack s = ie.getItem();
                if (s.is(Items.DIAMOND) || s.is(Items.IRON_INGOT) || s.is(Items.IRON_PICKAXE)) {
                    groundValuables += s.getCount();
                }
            }
            boolean victimDestroyed = !level.getBlockState(victimChestPos).is(Blocks.CHEST);
            Folks.despawn(server, name);
            mobGrief.set(prevMobGrief, server);
            if (!victimDestroyed) {
                helper.fail("test setup invalid: creeper explosion did not destroy victim chest");
                return;
            }
            if (groundValuables > 0 || chestDiamonds < 8 || chestIron < 16 || chestPick < 1) {
                helper.fail("creeper chest salvage incomplete: groundValuables=" + groundValuables
                    + " safeChest(diamonds=" + chestDiamonds + ", iron=" + chestIron + ", pick=" + chestPick + ")");
                return;
            }
            helper.succeed();
        });
    }
}
