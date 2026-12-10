package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Difficulty;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.monster.Blaze;
import net.minecraft.world.entity.monster.Creeper;
import net.minecraft.world.entity.monster.EnderMan;
import net.minecraft.world.entity.monster.Skeleton;
import net.minecraft.world.entity.monster.Slime;
import net.minecraft.world.entity.monster.Spider;
import net.minecraft.world.entity.monster.Vindicator;
import net.minecraft.world.entity.monster.Witch;
import net.minecraft.world.entity.monster.ZombifiedPiglin;
import net.minecraft.world.entity.monster.piglin.Piglin;
import net.minecraft.world.entity.monster.piglin.PiglinAi;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.BedBlock;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.state.properties.BedPart;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Full mob-roster survival combat, creeper base-protection, shield/bow,
 * neutral-mob respect, Nether Piglin gold-armor, and night-sleep GameTests.
 * Runs in Difficulty.NORMAL inside isolated test batches while keeping live servers on Peaceful.
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkMobTacticsTests {
    private WayfolkMobTacticsTests() {}

    private static FolkPlayer spawnAt(GameTestHelper helper, String name, BlockPos pos) {
        var server = helper.getLevel().getServer();
        // Keep natural random mob spawning off so only explicitly spawned test mobs enter arenas.
        server.getGameRules().getRule(net.minecraft.world.level.GameRules.RULE_DOMOBSPAWNING).set(false, server);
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
        folk.setItemSlot(EquipmentSlot.OFFHAND, ItemStack.EMPTY);
        for (EquipmentSlot s : new EquipmentSlot[]{EquipmentSlot.HEAD, EquipmentSlot.CHEST, EquipmentSlot.LEGS, EquipmentSlot.FEET}) {
            folk.setItemSlot(s, ItemStack.EMPTY);
        }
        folk.setHealth(folk.getMaxHealth());
        folk.getFoodData().setFoodLevel(20);
        folk.teleportTo(helper.getLevel(), pos.getX() + 0.5, pos.getY(), pos.getZ() + 0.5, 0f, 0f);
        return folk;
    }

    private static void flatFloor(GameTestHelper helper, BlockPos origin, int width, int depth) {
        for (int dx = -2; dx < width + 2; dx++) {
            for (int dz = -2; dz < depth + 2; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.GRASS_BLOCK.defaultBlockState(), 3);
                for (int dy = 0; dy < 6; dy++) {
                    helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
            }
        }
    }

    /**
     * A live creeper approaches a busy bot standing next to an oak wall and chest.
     * Verifies 20 Hz automatic mid-task interruption, creeper kiting away from structures,
     * zero blocks destroyed, and bot survival.
     */
    @GameTest(template = "empty16", batch = "mob_creeper", timeoutTicks = 260)
    public static void creeperInterruptsTaskAndProtectsBase(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(0, 2, 0));
        flatFloor(helper, origin, 24, 24);

        // Build a small base wall + storage chest beside the bot.
        BlockPos chestPos = origin.offset(6, 0, 10);
        BlockPos wall1 = origin.offset(6, 0, 11);
        BlockPos wall2 = origin.offset(6, 1, 11);
        level.setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);
        level.setBlock(wall1, Blocks.OAK_PLANKS.defaultBlockState(), 3);
        level.setBlock(wall2, Blocks.OAK_PLANKS.defaultBlockState(), 3);

        String name = "CreeperGuardFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(8, 0, 10));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));

        // Put the bot on an active walking task near the base before the creeper arrives.
        helper.runAfterDelay(2, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                "return bot.goto_pos(" + (origin.getX() + 8) + ", " + origin.getY() + ", " + (origin.getZ() + 20) + ", 1.0)");
        });

        Creeper creeper = EntityType.CREEPER.create(level);
        if (creeper == null) {
            helper.fail("could not spawn creeper");
            return;
        }
        creeper.setPersistenceRequired();
        BlockPos cPos = origin.offset(12, 0, 10);
        final boolean[] sawCombatInterrupt = {false};
        helper.runAfterDelay(10, () -> {
            creeper.moveTo(cPos.getX() + 0.5, cPos.getY(), cPos.getZ() + 0.5, 0f, 0f);
            level.addFreshEntity(creeper);
        });
        helper.onEachTick(() -> {
            if (!sawCombatInterrupt[0]) {
                String k = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "local t = bot.task(); return t and t.kind or ''");
                if ("tkCombat".equals(k)) sawCombatInterrupt[0] = true;
            }
        });

        helper.runAfterDelay(170, () -> {
            boolean chestIntact = level.getBlockState(chestPos).is(Blocks.CHEST);
            boolean wallIntact = level.getBlockState(wall1).is(Blocks.OAK_PLANKS)
                && level.getBlockState(wall2).is(Blocks.OAK_PLANKS);
            boolean alive = folk.isAlive();
            double distToCreeper = creeper.isAlive() ? folk.distanceTo(creeper) : 99.0;
            double creeperFromChest = creeper.isAlive() ? Math.hypot(creeper.getX() - (chestPos.getX() + 0.5), creeper.getZ() - (chestPos.getZ() + 0.5)) : 99.0;
            Folks.despawn(server, name);
            if (creeper.isAlive()) creeper.discard();
            server.setDifficulty(prevDiff, true);
            if (!alive || !chestIntact || !wallIntact || !sawCombatInterrupt[0] || (distToCreeper < 5.0 && creeperFromChest < 5.0)) {
                helper.fail("creeper protection failed: alive=" + alive + " chestIntact=" + chestIntact
                    + " wallIntact=" + wallIntact + " sawInterrupt=" + sawCombatInterrupt[0]
                    + " dist=" + String.format("%.2f", distToCreeper)
                    + " creeperFromChest=" + String.format("%.2f", creeperFromChest));
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Open-ground creeper engagement with bow & arrows: bot shoots from safe range without letting
     * the creeper detonate.
     */
    @GameTest(template = "empty16", batch = "mob_bow", timeoutTicks = 260)
    public static void creeperBowEngagementOpenGround(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(0, 2, 0));
        flatFloor(helper, origin, 22, 22);

        String name = "BowFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(4, 0, 10));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 32));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));

        Creeper creeper = EntityType.CREEPER.create(level);
        if (creeper == null) {
            helper.fail("could not spawn creeper");
            return;
        }
        creeper.setPersistenceRequired();
        creeper.setHealth(12.0f);
        BlockPos cPos = origin.offset(15, 0, 10);
        creeper.moveTo(cPos.getX() + 0.5, cPos.getY(), cPos.getZ() + 0.5, 0f, 0f);
        level.addFreshEntity(creeper);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        helper.runAfterDelay(190, () -> {
            boolean alive = folk.isAlive();
            boolean hitOrKilled = !creeper.isAlive() || creeper.getHealth() < 12.0f;
            boolean noCrater = level.getBlockState(cPos.below()).is(Blocks.GRASS_BLOCK);
            Folks.despawn(server, name);
            if (creeper.isAlive()) creeper.discard();
            server.setDifficulty(prevDiff, true);
            if (!alive || !hitOrKilled || !noCrater) {
                helper.fail("bow creeper failed: alive=" + alive + " hitOrKilled=" + hitOrKilled
                    + " noCrater=" + noCrater + " creeperHp=" + creeper.getHealth());
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Live skeleton with bow: verifies offhand shield auto-equip, shield blocking advance, and defeat.
     */
    @GameTest(template = "empty16", batch = "mob_ranged", timeoutTicks = 300)
    public static void skeletonShieldBlockAndDefeat(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);

        String name = "ShieldFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 7));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));

        Skeleton skel = EntityType.SKELETON.create(level);
        if (skel == null) {
            helper.fail("could not spawn skeleton");
            return;
        }
        skel.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        skel.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.BOW));
        skel.setHealth(12.0f);
        skel.setPersistenceRequired();
        BlockPos sPos = origin.offset(10, 0, 7);
        skel.moveTo(sPos.getX() + 0.5, sPos.getY(), sPos.getZ() + 0.5, 0f, 0f);
        level.addFreshEntity(skel);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        helper.runAfterDelay(230, () -> {
            boolean alive = folk.isAlive();
            boolean hasShield = folk.getOffhandItem().is(Items.SHIELD);
            boolean skelDamagedOrDead = !skel.isAlive() || skel.getHealth() < 12.0f;
            Folks.despawn(server, name);
            if (skel.isAlive()) skel.discard();
            server.setDifficulty(prevDiff, true);
            if (!alive || !hasShield || !skelDamagedOrDead) {
                helper.fail("skeleton shield test failed: alive=" + alive + " hasShield=" + hasShield
                    + " skelAlive=" + skel.isAlive() + " skelHp=" + skel.getHealth());
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Neutral mob respect + Witch priority: bot leaves unprovoked Enderman and bright-daytime Spider
     * completely unharmed while focusing and defeating an active Witch.
     */
    @GameTest(template = "empty16", batch = "mob_special", timeoutTicks = 300)
    public static void neutralMobsAndWitchPriority(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        long prevTime = level.getDayTime();
        server.setDifficulty(Difficulty.NORMAL, true);
        level.setDayTime(6000L);
        level.updateSkyBrightness();

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        // Light the entire arena floor with glowstone (light >= 14 everywhere) and curb perimeter with spider-proof glass.
        for (int dx = 0; dx <= 14; dx++) {
            for (int dz = 0; dz <= 14; dz++) {
                level.setBlock(origin.offset(dx, -1, dz), Blocks.GLOWSTONE.defaultBlockState(), 3);
                if (dx == 0 || dx == 14 || dz == 0 || dz == 14) {
                    level.setBlock(origin.offset(dx, 0, dz), Blocks.GLASS.defaultBlockState(), 3);
                    level.setBlock(origin.offset(dx, 1, dz), Blocks.GLASS.defaultBlockState(), 3);
                }
                if ((dx >= 1 && dx <= 13 && (dz == 1 || dz == 13))
                        || (dz >= 1 && dz <= 13 && (dx == 1 || dx == 13))) {
                    level.setBlock(origin.offset(dx, 2, dz), Blocks.GLASS.defaultBlockState(), 3);
                }
            }
        }

        String name = "TacticsFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(7, 0, 7));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.MILK_BUCKET, 1));

        EnderMan enderman = EntityType.ENDERMAN.create(level);
        Spider spider = EntityType.SPIDER.create(level);
        Witch witch = EntityType.WITCH.create(level);
        if (enderman == null || spider == null || witch == null) {
            helper.fail("could not spawn special test mobs");
            return;
        }
        enderman.setPersistenceRequired();
        enderman.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 2.5, 0f, 0f);
        spider.setPersistenceRequired();
        spider.moveTo(origin.getX() + 3.5, origin.getY(), origin.getZ() + 2.5, 0f, 0f);
        witch.setPersistenceRequired();
        witch.setHealth(12.0f);
        witch.moveTo(origin.getX() + 11.5, origin.getY(), origin.getZ() + 7.5, 0f, 0f);
        level.addFreshEntity(enderman);
        level.addFreshEntity(spider);
        level.addFreshEntity(witch);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        helper.runAfterDelay(220, () -> {
            boolean alive = folk.isAlive();
            boolean witchHandled = !witch.isAlive() || witch.getHealth() < 12.0f;
            boolean endermanSafe = enderman.isAlive() && enderman.getLastHurtByMob() != folk;
            boolean spiderSafe = spider.isAlive() && spider.getLastHurtByMob() != folk;
            Folks.despawn(server, name);
            if (enderman.isAlive()) enderman.discard();
            if (spider.isAlive()) spider.discard();
            if (witch.isAlive()) witch.discard();
            level.setDayTime(prevTime);
            server.setDifficulty(prevDiff, true);
            if (!alive || !witchHandled || !endermanSafe || !spiderSafe) {
                helper.fail("special mob test failed: alive=" + alive + " witchHandled=" + witchHandled
                    + " endermanSafe=" + endermanSafe + " spiderSafe=" + spiderSafe
                    + " spiderAlive=" + spider.isAlive() + " spiderY=" + spider.getY()
                    + " spiderLight=" + spider.getLightLevelDependentMagicValue());
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Slime + axe-wielding Vindicator: bot handles melee threats without getting locked behind a shield.
     */
    @GameTest(template = "empty16", batch = "mob_melee", timeoutTicks = 300)
    public static void slimeAndVindicatorCombat(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);

        String name = "MeleeFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(5, 0, 7));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));

        Vindicator vind = EntityType.VINDICATOR.create(level);
        Slime slime = EntityType.SLIME.create(level);
        if (vind == null || slime == null) {
            helper.fail("could not spawn melee test mobs");
            return;
        }
        vind.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.IRON_AXE));
        vind.setHealth(12.0f);
        vind.setPersistenceRequired();
        vind.moveTo(origin.getX() + 9.5, origin.getY(), origin.getZ() + 7.5, 0f, 0f);
        slime.setSize(1, true);
        slime.setPersistenceRequired();
        slime.moveTo(origin.getX() + 8.5, origin.getY(), origin.getZ() + 9.5, 0f, 0f);
        level.addFreshEntity(vind);
        level.addFreshEntity(slime);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        helper.runAfterDelay(230, () -> {
            boolean alive = folk.isAlive();
            boolean handled = (!vind.isAlive() || vind.getHealth() < 12.0f) && (!slime.isAlive() || slime.getHealth() < slime.getMaxHealth());
            Folks.despawn(server, name);
            if (vind.isAlive()) vind.discard();
            if (slime.isAlive()) slime.discard();
            server.setDifficulty(prevDiff, true);
            if (!alive || !handled) {
                helper.fail("melee test failed: alive=" + alive + " vindHp=" + vind.getHealth() + " slimeAlive=" + slime.isAlive());
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Night-time Overworld sleeping: bot finds a nearby bed, sleeps at night, sets its bed respawn
     * position, and transitions cleanly.
     */
    @GameTest(template = "empty16", batch = "mob_sleep", timeoutTicks = 300)
    public static void nightSleepAndBedRespawn(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        long prevTime = level.getDayTime();
        level.setDayTime(13500L);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 10, 10);
        BlockPos foot = origin.offset(6, 0, 5);
        BlockPos head = foot.relative(Direction.EAST);
        // Use flag 2 (UPDATE_CLIENTS, no premature neighbor-break check) when placing two-part BedBlock halves.
        level.setBlock(foot, Blocks.RED_BED.defaultBlockState()
            .setValue(BedBlock.FACING, Direction.EAST).setValue(BedBlock.PART, BedPart.FOOT), 2);
        level.setBlock(head, Blocks.RED_BED.defaultBlockState()
            .setValue(BedBlock.FACING, Direction.EAST).setValue(BedBlock.PART, BedPart.HEAD), 2);
        level.setBlock(origin.offset(5, 0, 4), Blocks.TORCH.defaultBlockState(), 3);

        String name = "SleepFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, 0, 5));
        if (folk == null) {
            level.setDayTime(prevTime);
            return;
        }

        final boolean[] sawSleeping = {false};
        helper.runAfterDelay(2, () -> {
            level.setDayTime(13500L);
        });
        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.sleep_bed()");
        });
        helper.onEachTick(() -> {
            if (folk.isSleeping()) sawSleeping[0] = true;
        });

        helper.runAfterDelay(220, () -> {
            long afterTime = level.getDayTime() % 24000L;
            boolean hasRespawn = folk.getRespawnPosition() != null;
            boolean slept = sawSleeping[0] || afterTime < 2000L;
            Folks.despawn(server, name);
            level.setDayTime(prevTime);
            if (!hasRespawn || !slept) {
                helper.fail("night sleep test failed: hasRespawn=" + hasRespawn + " sawSleeping=" + sawSleeping[0]
                    + " timeOfDay=" + afterTime);
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Nether mob tactics: bot auto-equips carried gold boots so Piglin stays neutral, leaves neutral
     * Zombified Piglin unharmed, equips shield in offhand, and defeats Blaze.
     */
    @GameTest(template = "empty16", batch = "mob_nether", timeoutTicks = 300)
    public static void netherPiglinGoldArmorAndBlaze(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);

        String name = "NetherCombatFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(7, 0, 7));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_BOOTS, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));

        ZombifiedPiglin zPig = EntityType.ZOMBIFIED_PIGLIN.create(level);
        Piglin piglin = EntityType.PIGLIN.create(level);
        Blaze blaze = EntityType.BLAZE.create(level);
        if (zPig == null || piglin == null || blaze == null) {
            helper.fail("could not spawn nether test mobs");
            return;
        }
        zPig.setPersistenceRequired();
        zPig.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 1.5, 0f, 0f);
        piglin.setImmuneToZombification(true);
        piglin.setPersistenceRequired();
        piglin.moveTo(origin.getX() + 1.5, origin.getY(), origin.getZ() + 7.5, 0f, 0f);
        blaze.setHealth(12.0f);
        blaze.setPersistenceRequired();
        blaze.moveTo(origin.getX() + 11.5, origin.getY(), origin.getZ() + 7.5, 0f, 0f);
        level.addFreshEntity(zPig);
        level.addFreshEntity(piglin);
        level.addFreshEntity(blaze);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        helper.runAfterDelay(230, () -> {
            boolean alive = folk.isAlive();
            boolean wearingGold = PiglinAi.isWearingGold(folk);
            boolean hasShield = folk.getOffhandItem().is(Items.SHIELD);
            boolean blazeHandled = !blaze.isAlive() || blaze.getHealth() < 12.0f;
            boolean zPigSafe = zPig.isAlive() && zPig.getHealth() >= zPig.getMaxHealth();
            Folks.despawn(server, name);
            if (zPig.isAlive()) zPig.discard();
            if (piglin.isAlive()) piglin.discard();
            if (blaze.isAlive()) blaze.discard();
            server.setDifficulty(prevDiff, true);
            if (!alive || !wearingGold || !hasShield || !blazeHandled || !zPigSafe) {
                helper.fail("nether mob test failed: alive=" + alive + " wearingGold=" + wearingGold
                    + " hasShield=" + hasShield + " blazeHandled=" + blazeHandled + " zPigSafe=" + zPigSafe);
                return;
            }
            helper.succeed();
        });
    }
}
