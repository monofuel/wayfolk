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
import net.minecraft.world.level.block.DoorBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.state.properties.DoubleBlockHalf;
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
        server.getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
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
        var level = helper.getLevel();
        for (int dx = -2; dx <= width + 1; dx++) {
            for (int dz = -2; dz <= depth + 1; dz++) {
                boolean rim = (dx == -2 || dx == width + 1 || dz == -2 || dz == depth + 1);
                if (rim) {
                    for (int dy = -3; dy <= 5; dy++) {
                        BlockPos p = origin.offset(dx, dy, dz);
                        var st = level.getBlockState(p);
                        if (!st.getFluidState().isEmpty()
                                || st.getBlock() instanceof net.minecraft.world.level.block.FallingBlock) {
                            level.setBlock(p, Blocks.STONE.defaultBlockState(), 3);
                        }
                    }
                    continue;
                }
                level.setBlock(origin.offset(dx, -3, dz), Blocks.STONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, -2, dz), Blocks.STONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, -1, dz), Blocks.GRASS_BLOCK.defaultBlockState(), 3);
                for (int dy = 0; dy < 5; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                // Solid ceiling cap at dy=5 blocks underground aquifers, gravel, sand, and falling dripstone.
                level.setBlock(origin.offset(dx, 5, dz), Blocks.STONE.defaultBlockState(), 3);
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
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        if (prevDiff == Difficulty.PEACEFUL) {
            server.setDifficulty(Difficulty.NORMAL, true);
        }

        BlockPos origin = helper.absolutePos(new BlockPos(2, 4, 2));
        // Solid obsidian subfloor + stone floor + cobble walls so explosion drops stay inside the test arena.
        for (int dx = -1; dx <= 12; dx++) {
            for (int dz = -1; dz <= 10; dz++) {
                level.setBlock(origin.offset(dx, -2, dz), Blocks.OBSIDIAN.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, -1, dz), Blocks.STONE.defaultBlockState(), 3);
                for (int dy = 0; dy <= 4; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                level.setBlock(origin.offset(dx, 5, dz), Blocks.GLASS.defaultBlockState(), 3);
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
            server.setDifficulty(prevDiff, true);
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
            // Clear safeChestPos inventory before removing block so no spilled items leak into adjacent GameTest slots.
            if (level.getBlockEntity(safeChestPos) instanceof ChestBlockEntity c) c.clearContent();
            level.setBlock(safeChestPos, Blocks.AIR.defaultBlockState(), 3);
            Folks.despawn(server, name);
            mobGrief.set(prevMobGrief, server);
            server.setDifficulty(prevDiff, true);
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

    /**
     * Corpse-camping death recovery: keepInventory=false, bot dies dropping custom-named enchanted
     * gear + armor; a live full-health Zombie (no setNoAi) camps on the death spot; respawned
     * unarmed bot returns from 13 blocks away, lures the camper clear without dying in a loop,
     * and recovers & re-equips its gear.
     */
    @GameTest(template = "empty16", batch = "death_recovery_camper", timeoutTicks = 440)
    public static void deathRecoveryWithMobCampingDrops(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        var keepRule = level.getGameRules().getRule(GameRules.RULE_KEEPINVENTORY);
        boolean prevKeep = keepRule.get();
        keepRule.set(false, server);
        var spawnRule = level.getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING);
        boolean prevSpawn = spawnRule.get();
        spawnRule.set(false, server);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(0, 2, 0));
        flatFloor(helper, origin, 20, 16);
        for (int dx = -1; dx <= 20; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, -1), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 16), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = -1; dz <= 16; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(-1, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(20, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        BlockPos deathSpot = origin.offset(14, 0, 8);
        BlockPos respawnSpot = origin.offset(1, 0, 8);

        String name = "CamperRecoverFolk";
        FolkPlayer folk = spawnAt(helper, name, deathSpot);
        if (folk == null) {
            keepRule.set(prevKeep, server);
            spawnRule.set(prevSpawn, server);
            server.setDifficulty(prevDiff, true);
            return;
        }

        ItemStack luckyPick = new ItemStack(Items.DIAMOND_PICKAXE, 1);
        luckyPick.enchant(Enchantments.BLOCK_EFFICIENCY, 3);
        luckyPick.setHoverName(Component.literal("Lucky Pick"));
        folk.getInventory().add(luckyPick);
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));

        // Kill folk at deathSpot so vanilla drops all gear and records lastDeath.
        helper.runAfterDelay(5, () -> {
            folk.hurt(folk.damageSources().genericKill(), 1000.0f);
        });

        final Zombie[] camperRef = {null};
        helper.runAfterDelay(45, () -> {
            FolkPlayer respawned = Folks.get(name);
            if (respawned == null || !respawned.isAlive()) {
                keepRule.set(prevKeep, server);
                spawnRule.set(prevSpawn, server);
                server.setDifficulty(prevDiff, true);
                Folks.despawn(server, name);
                helper.fail("CamperRecoverFolk did not respawn cleanly after death");
                return;
            }
            respawned.teleportTo(level, respawnSpot.getX() + 0.5, respawnSpot.getY(), respawnSpot.getZ() + 0.5, 0f, 0f);
            Zombie camper = EntityType.ZOMBIE.create(level);
            if (camper != null) {
                camper.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
                camper.setPersistenceRequired();
                camper.moveTo(deathSpot.getX() + 0.5, deathSpot.getY(), deathSpot.getZ() + 0.5, 0f, 0f);
                level.addFreshEntity(camper);
                camperRef[0] = camper;
            }
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.recover_death()");
            if (!"true".equals(res)) {
                keepRule.set(prevKeep, server);
                spawnRule.set(prevSpawn, server);
                server.setDifficulty(prevDiff, true);
                Folks.despawn(server, name);
                if (camper != null && camper.isAlive()) camper.discard();
                helper.fail("bot.recover_death failed: " + res);
            }
        });

        helper.runAfterDelay(360, () -> {
            FolkPlayer respawned = Folks.get(name);
            boolean alive = respawned != null && respawned.isAlive();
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
            StringBuilder invDiag = new StringBuilder();
            if (respawned != null) {
                for (ItemStack s : respawned.getInventory().items) {
                    if (!s.isEmpty()) invDiag.append(s.getItem()).append("x").append(s.getCount()).append(",");
                }
            }
            var groundDrops = level.getEntitiesOfClass(ItemEntity.class,
                new net.minecraft.world.phys.AABB(origin.offset(-2, -2, -2), origin.offset(22, 4, 18)));
            StringBuilder dropDiag = new StringBuilder();
            for (ItemEntity ie : groundDrops) {
                dropDiag.append(ie.getItem().getItem()).append("@")
                    .append(String.format("(%.1f,%.1f,%.1f)", ie.getX(), ie.getY(), ie.getZ())).append(",");
            }
            boolean zAlive = camperRef[0] != null && camperRef[0].isAlive();
            String zChest = camperRef[0] != null ? String.valueOf(camperRef[0].getItemBySlot(EquipmentSlot.CHEST).getItem()) : "none";
            Folks.despawn(server, name);
            if (camperRef[0] != null && camperRef[0].isAlive()) camperRef[0].discard();
            keepRule.set(prevKeep, server);
            spawnRule.set(prevSpawn, server);
            server.setDifficulty(prevDiff, true);
            if (!alive || !gotLuckyPick || !wearingChestplate) {
                helper.fail("corpse-camper death recovery failed: alive=" + alive
                    + " gotLuckyPick=" + gotLuckyPick + " wearingChestplate=" + wearingChestplate
                    + " inv=[" + invDiag + "] drops=[" + dropDiag + "] zAlive=" + zAlive + " zChest=" + zChest);
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Real creeper explosion destroys the ONLY storage chest (zero surviving chests, zero crafting
     * tables) while the bot is busy on a routine walking chore. Verifies priority salvage interrupts
     * the chore, sweeps all valuables off the floor, crafts a crafting table + replacement chest from
     * salvaged wood, stashes the rescued valuables inside it, and fills the blast crater floor.
     */
    @GameTest(template = "empty16", batch = "creeper_only_chest_repair", timeoutTicks = 440)
    public static void creeperBlowsUpOnlyChestCraftsReplacementAndRepairs(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        var mobGrief = level.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        mobGrief.set(true, server);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        if (prevDiff == Difficulty.PEACEFUL) {
            server.setDifficulty(Difficulty.NORMAL, true);
        }

        BlockPos origin = helper.absolutePos(new BlockPos(2, 4, 2));
        for (int dx = -1; dx <= 12; dx++) {
            for (int dz = -1; dz <= 10; dz++) {
                level.setBlock(origin.offset(dx, -2, dz), Blocks.OBSIDIAN.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, -1, dz), Blocks.STONE.defaultBlockState(), 3);
                for (int dy = 0; dy <= 4; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                level.setBlock(origin.offset(dx, 5, dz), Blocks.GLASS.defaultBlockState(), 3);
                if (dx == -1 || dx == 12 || dz == -1 || dz == 10) {
                    level.setBlock(origin.offset(dx, 0, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                    level.setBlock(origin.offset(dx, 1, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                }
            }
        }

        // ONLY ONE chest in the whole arena (no surviving chest, no crafting table).
        BlockPos victimChestPos = origin.offset(8, 0, 5);
        level.setBlock(victimChestPos, Blocks.CHEST.defaultBlockState(), 3);
        if (level.getBlockEntity(victimChestPos) instanceof ChestBlockEntity chest) {
            chest.setItem(0, new ItemStack(Items.DIAMOND, 8));
            chest.setItem(1, new ItemStack(Items.IRON_INGOT, 16));
            chest.setItem(2, new ItemStack(Items.IRON_PICKAXE, 1));
            chest.setItem(3, new ItemStack(Items.OAK_PLANKS, 16));
            chest.setItem(4, new ItemStack(Items.COBBLESTONE, 16));
            chest.setChanged();
        }

        String name = "SoloSalvageFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, 0, 5));
        if (folk == null) {
            mobGrief.set(prevMobGrief, server);
            server.setDifficulty(prevDiff, true);
            return;
        }

        // Put the bot on a routine walking task so priority salvage must interrupt it promptly.
        helper.runAfterDelay(2, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                "return bot.goto_pos(" + (origin.getX() + 2) + ", " + origin.getY() + ", " + (origin.getZ() + 9) + ", 0.5)");
        });

        final int[] initialCraterHoles = {0};
        // Real creeper explosion right next to the only chest at tick 5.
        helper.runAfterDelay(5, () -> {
            Creeper creeper = EntityType.CREEPER.create(level);
            if (creeper != null) {
                creeper.moveTo(victimChestPos.getX() + 0.5, victimChestPos.getY(), victimChestPos.getZ() + 1.1, 0f, 0f);
                level.addFreshEntity(creeper);
                level.explode(creeper, creeper.getX(), creeper.getY() + 0.5, creeper.getZ(), 2.5f, Level.ExplosionInteraction.MOB);
                creeper.discard();
            }
            // Strip any lucky dropped chest block item so the bot must genuinely craft its replacement chest from wood.
            AABB arena = new AABB(origin.offset(-1, -2, -1), origin.offset(13, 5, 11));
            for (ItemEntity ie : level.getEntitiesOfClass(ItemEntity.class, arena)) {
                if (ie.getItem().is(Items.CHEST)) ie.discard();
            }
            int holes = 0;
            for (int dx = 0; dx <= 11; dx++) {
                for (int dz = 0; dz <= 9; dz++) {
                    if (level.getBlockState(origin.offset(dx, -1, dz)).isAir()) holes++;
                }
            }
            initialCraterHoles[0] = holes;
        });

        helper.runAfterDelay(370, () -> {
            int chestCount = 0;
            int chestDiamonds = 0;
            int chestIron = 0;
            int chestPick = 0;
            int remainingCraterHoles = 0;
            for (int dx = 0; dx <= 11; dx++) {
                for (int dz = 0; dz <= 9; dz++) {
                    if (level.getBlockState(origin.offset(dx, -1, dz)).isAir()) {
                        remainingCraterHoles++;
                    }
                    for (int dy = 0; dy <= 2; dy++) {
                        BlockPos bp = origin.offset(dx, dy, dz);
                        if (level.getBlockState(bp).is(Blocks.CHEST)) {
                            chestCount++;
                            if (level.getBlockEntity(bp) instanceof ChestBlockEntity c) {
                                for (int i = 0; i < c.getContainerSize(); i++) {
                                    ItemStack s = c.getItem(i);
                                    if (s.is(Items.DIAMOND)) chestDiamonds += s.getCount();
                                    else if (s.is(Items.IRON_INGOT)) chestIron += s.getCount();
                                    else if (s.is(Items.IRON_PICKAXE)) chestPick += s.getCount();
                                }
                            }
                        }
                    }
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
            // Clean up crafted chests/tables so adjacent GameTest slots never pick them up.
            for (int dx = -1; dx <= 12; dx++) {
                for (int dz = -1; dz <= 10; dz++) {
                    for (int dy = 0; dy <= 2; dy++) {
                        BlockPos bp = origin.offset(dx, dy, dz);
                        var st = level.getBlockState(bp);
                        if (st.is(Blocks.CHEST) || st.is(Blocks.CRAFTING_TABLE)) {
                            if (level.getBlockEntity(bp) instanceof ChestBlockEntity c) c.clearContent();
                            level.setBlock(bp, Blocks.AIR.defaultBlockState(), 3);
                        }
                    }
                }
            }
            Folks.despawn(server, name);
            mobGrief.set(prevMobGrief, server);
            server.setDifficulty(prevDiff, true);
            if (initialCraterHoles[0] == 0) {
                helper.fail("test setup invalid: creeper explosion did not create a floor crater");
                return;
            }
            if (chestCount < 1 || groundValuables > 0 || chestDiamonds < 8 || chestIron < 16 || chestPick < 1
                    || remainingCraterHoles > 0) {
                helper.fail("only-chest replacement & crater repair incomplete: chests=" + chestCount
                    + " groundValuables=" + groundValuables
                    + " stored(diamonds=" + chestDiamonds + ", iron=" + chestIron + ", pick=" + chestPick + ")"
                    + " craterHoles=" + remainingCraterHoles + "/" + initialCraterHoles[0]);
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Wave 3: Real creeper explosion blows a hole through a small oak house wall AND destroys a chest
     * next to it; verifies the bot salvages all valuables into a chest, patches the blown-out wall breach
     * cleanly, and never walls off the existing doorway.
     */
    @GameTest(template = "empty16", batch = "creeper_wall_breach_repair", timeoutTicks = 500)
    public static void creeperBreachesWallAndBotPatchesBreach(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        var mobGrief = level.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        mobGrief.set(true, server);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        if (prevDiff == Difficulty.PEACEFUL) {
            server.setDifficulty(Difficulty.NORMAL, true);
        }

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 13, 11);

        // Build a small 5x5 oak-plank house at dx=4..8, dz=3..7 with solid walls (dy=0..2), roof (dy=3),
        // and a closed wooden door on the west wall at (4, 0..1, 5).
        for (int dx = 4; dx <= 8; dx++) {
            for (int dz = 3; dz <= 7; dz++) {
                boolean wall = (dx == 4 || dx == 8 || dz == 3 || dz == 7);
                if (wall) {
                    for (int dy = 0; dy <= 2; dy++) {
                        level.setBlock(origin.offset(dx, dy, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                    }
                }
                level.setBlock(origin.offset(dx, 3, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
            }
        }
        BlockPos doorPos = origin.offset(4, 0, 5);
        level.setBlock(doorPos, Blocks.OAK_DOOR.defaultBlockState()
            .setValue(DoorBlock.FACING, net.minecraft.core.Direction.EAST)
            .setValue(DoorBlock.HALF, DoubleBlockHalf.LOWER)
            .setValue(DoorBlock.OPEN, false), 2);
        level.setBlock(doorPos.above(), Blocks.OAK_DOOR.defaultBlockState()
            .setValue(DoorBlock.FACING, net.minecraft.core.Direction.EAST)
            .setValue(DoorBlock.HALF, DoubleBlockHalf.UPPER)
            .setValue(DoorBlock.OPEN, false), 2);

        // Surviving backup chest on the west side + victim chest right outside the east wall.
        BlockPos safeChestPos = origin.offset(2, 0, 5);
        BlockPos victimChestPos = origin.offset(9, 0, 5);
        level.setBlock(safeChestPos, Blocks.CHEST.defaultBlockState(), 3);
        level.setBlock(victimChestPos, Blocks.CHEST.defaultBlockState(), 3);
        if (level.getBlockEntity(victimChestPos) instanceof ChestBlockEntity chest) {
            chest.setItem(0, new ItemStack(Items.DIAMOND, 8));
            chest.setItem(1, new ItemStack(Items.IRON_INGOT, 16));
            chest.setItem(2, new ItemStack(Items.OAK_PLANKS, 24));
            chest.setItem(3, new ItemStack(Items.COBBLESTONE, 16));
            chest.setChanged();
        }

        String name = "BreachFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(11, 0, 9));
        if (folk == null) {
            mobGrief.set(prevMobGrief, server);
            server.setDifficulty(prevDiff, true);
            return;
        }

        final java.util.List<BlockPos> breachedWallCells = new java.util.ArrayList<>();
        // Real creeper explosion against the east house wall + victim chest at tick 5.
        helper.runAfterDelay(5, () -> {
            Creeper creeper = EntityType.CREEPER.create(level);
            if (creeper != null) {
                creeper.moveTo(origin.getX() + 9.0, origin.getY() + 0.5, origin.getZ() + 5.5, 0f, 0f);
                level.addFreshEntity(creeper);
                level.explode(creeper, creeper.getX(), creeper.getY(), creeper.getZ(), 2.6f, Level.ExplosionInteraction.MOB);
                creeper.discard();
            }
            for (int dz = 4; dz <= 6; dz++) {
                for (int dy = 0; dy <= 1; dy++) {
                    BlockPos wp = origin.offset(8, dy, dz);
                    if (level.getBlockState(wp).isAir()) {
                        breachedWallCells.add(wp);
                    }
                }
            }
        });

        helper.runAfterDelay(440, () -> {
            int storedDiamonds = 0;
            int storedIron = 0;
            if (level.getBlockEntity(safeChestPos) instanceof ChestBlockEntity safe) {
                for (int i = 0; i < safe.getContainerSize(); i++) {
                    ItemStack s = safe.getItem(i);
                    if (s.is(Items.DIAMOND)) storedDiamonds += s.getCount();
                    else if (s.is(Items.IRON_INGOT)) storedIron += s.getCount();
                }
            }
            AABB arena = new AABB(origin.offset(-1, -2, -1), origin.offset(14, 5, 12));
            int groundValuables = 0;
            for (ItemEntity ie : level.getEntitiesOfClass(ItemEntity.class, arena)) {
                ItemStack s = ie.getItem();
                if (s.is(Items.DIAMOND) || s.is(Items.IRON_INGOT)) {
                    groundValuables += s.getCount();
                }
            }
            int remainingBreaches = 0;
            StringBuilder missingWall = new StringBuilder();
            for (BlockPos wp : breachedWallCells) {
                if (level.getBlockState(wp).isAir()) {
                    remainingBreaches++;
                    missingWall.append("(").append(wp.getX() - origin.getX()).append(",")
                        .append(wp.getY() - origin.getY()).append(",")
                        .append(wp.getZ() - origin.getZ()).append(")");
                }
            }
            boolean doorIntact = level.getBlockState(doorPos).getBlock() instanceof DoorBlock
                && level.getBlockState(doorPos.west()).isAir();
            if (level.getBlockEntity(safeChestPos) instanceof ChestBlockEntity c) c.clearContent();
            level.setBlock(safeChestPos, Blocks.AIR.defaultBlockState(), 3);
            Folks.despawn(server, name);
            mobGrief.set(prevMobGrief, server);
            server.setDifficulty(prevDiff, true);
            if (breachedWallCells.isEmpty()) {
                helper.fail("test setup invalid: creeper explosion did not breach east wall");
                return;
            }
            if (groundValuables > 0 || storedDiamonds < 8 || storedIron < 16 || remainingBreaches > 0 || !doorIntact) {
                helper.fail("wall breach salvage & repair failed: groundValuables=" + groundValuables
                    + " stored(diamonds=" + storedDiamonds + ", iron=" + storedIron + ")"
                    + " remainingBreaches=" + remainingBreaches + "/" + breachedWallCells.size()
                    + " missing=" + missingWall + " doorIntact=" + doorIntact
                    + " door=" + level.getBlockState(doorPos).getBlock()
                    + " west=" + level.getBlockState(doorPos.west()).getBlock());
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Wave 6: Adversarial disaster combo — a real Creeper explosion destroys a storage chest at night
     * while a live full-health Zombie is actively attacking right beside the spilled valuables.
     * Verifies autonomous reflexes: bot fights/clears the surviving Zombie first (never dying while
     * blindly looting mid-fight), then immediately rescues all scattered valuables into the safe chest!
     */
    @GameTest(template = "empty16", batch = "mob_explode_hostile_salvage", timeoutTicks = 560)
    public static void creeperExplosionWithSurvivingHostileSalvage(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        long prevTime = level.getDayTime();
        var mobGrief = server.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        server.setDifficulty(Difficulty.NORMAL, true);
        mobGrief.set(true, server);
        level.setDayTime(14000L);
        level.updateSkyBrightness();

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        for (int i = 0; i <= 13; i++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(i, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(i, dy, 13), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(0, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        BlockPos safeChestPos = origin.offset(2, 0, 6);
        BlockPos doomedChestPos = origin.offset(8, 0, 6);
        level.setBlock(safeChestPos, Blocks.CHEST.defaultBlockState(), 3);
        level.setBlock(origin.offset(2, 0, 5), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(doomedChestPos, Blocks.CHEST.defaultBlockState(), 3);
        if (level.getBlockEntity(doomedChestPos) instanceof ChestBlockEntity c) {
            c.setItem(0, new ItemStack(Items.DIAMOND, 8));
            c.setItem(1, new ItemStack(Items.IRON_INGOT, 16));
            c.setItem(2, new ItemStack(Items.OAK_PLANKS, 16));
            c.setItem(3, new ItemStack(Items.COBBLESTONE, 16));
        }

        String name = "DisasterFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(4, 0, 9));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            level.setDayTime(prevTime);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_LEGGINGS, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));

        final Zombie[] survivor = {null};
        helper.runAfterDelay(5, () -> {
            Creeper cr = EntityType.CREEPER.create(level);
            if (cr != null) {
                cr.moveTo(doomedChestPos.getX() + 0.5, doomedChestPos.getY(), doomedChestPos.getZ() + 0.5, 0f, 0f);
                level.addFreshEntity(cr);
                level.explode(cr, doomedChestPos.getX() + 0.5, doomedChestPos.getY() + 0.5,
                    doomedChestPos.getZ() + 0.5, 3.0f, Level.ExplosionInteraction.MOB);
                cr.discard();
            }
            // Spawn a live full-health Zombie right beside the spilled valuables attacking the bot!
            Zombie z = EntityType.ZOMBIE.create(level);
            if (z != null) {
                z.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
                z.setPersistenceRequired();
                z.moveTo(origin.getX() + 9.5, origin.getY(), origin.getZ() + 7.5, 0f, 0f);
                z.setTarget(folk);
                level.addFreshEntity(z);
                survivor[0] = z;
            }
        });

        helper.runAfterDelay(480, () -> {
            boolean alive = folk.isAlive();
            boolean zombieDead = survivor[0] != null && !survivor[0].isAlive();
            int storedDiamonds = 0;
            int storedIron = 0;
            if (level.getBlockEntity(safeChestPos) instanceof ChestBlockEntity safe) {
                for (int i = 0; i < safe.getContainerSize(); i++) {
                    ItemStack s = safe.getItem(i);
                    if (s.is(Items.DIAMOND)) storedDiamonds += s.getCount();
                    else if (s.is(Items.IRON_INGOT)) storedIron += s.getCount();
                }
                safe.clearContent();
            }
            AABB arena = new AABB(origin.offset(-1, -3, -1), origin.offset(15, 6, 15));
            int groundValuables = 0;
            for (ItemEntity ie : level.getEntitiesOfClass(ItemEntity.class, arena)) {
                ItemStack s = ie.getItem();
                if (s.is(Items.DIAMOND) || s.is(Items.IRON_INGOT)) {
                    groundValuables += s.getCount();
                }
            }
            int carriedDiamonds = 0;
            int carriedIron = 0;
            for (int i = 0; i < folk.getInventory().getContainerSize(); i++) {
                ItemStack s = folk.getInventory().getItem(i);
                if (s.is(Items.DIAMOND)) carriedDiamonds += s.getCount();
                else if (s.is(Items.IRON_INGOT)) carriedIron += s.getCount();
            }
            level.setBlock(safeChestPos, Blocks.AIR.defaultBlockState(), 3);
            if (survivor[0] != null && survivor[0].isAlive()) survivor[0].discard();
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            level.setDayTime(prevTime);
            level.updateSkyBrightness();
            if (!alive || !zombieDead || groundValuables > 0 || storedDiamonds < 8 || storedIron < 16) {
                helper.fail("hostile-during-explosion salvage failed: alive=" + alive
                    + " zombieDead=" + zombieDead
                    + " groundValuables=" + groundValuables
                    + " stored=(" + storedDiamonds + "d," + storedIron + "i)"
                    + " carried=(" + carriedDiamonds + "d," + carriedIron + "i)");
                return;
            }
            helper.succeed();
        });
    }
}
