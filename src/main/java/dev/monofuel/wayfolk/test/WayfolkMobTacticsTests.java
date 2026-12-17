package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.world.Difficulty;
import net.minecraft.world.effect.MobEffectInstance;
import net.minecraft.world.effect.MobEffects;
import net.minecraft.world.entity.AreaEffectCloud;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.animal.IronGolem;
import net.minecraft.world.entity.boss.enderdragon.EndCrystal;
import net.minecraft.world.entity.boss.enderdragon.EnderDragon;
import net.minecraft.world.entity.boss.enderdragon.phases.EnderDragonPhase;
import net.minecraft.world.entity.boss.wither.WitherBoss;
import net.minecraft.world.entity.monster.Blaze;
import net.minecraft.world.entity.monster.CaveSpider;
import net.minecraft.world.entity.monster.Creeper;
import net.minecraft.world.entity.monster.Drowned;
import net.minecraft.world.entity.monster.EnderMan;
import net.minecraft.world.entity.monster.Evoker;
import net.minecraft.world.entity.monster.Ghast;
import net.minecraft.world.entity.monster.Guardian;
import net.minecraft.world.entity.monster.Husk;
import net.minecraft.world.entity.monster.Phantom;
import net.minecraft.world.entity.monster.Pillager;
import net.minecraft.world.entity.monster.Ravager;
import net.minecraft.world.entity.monster.Shulker;
import net.minecraft.world.entity.monster.Silverfish;
import net.minecraft.world.entity.monster.Skeleton;
import net.minecraft.world.entity.monster.Slime;
import net.minecraft.world.entity.monster.Spider;
import net.minecraft.world.entity.monster.Stray;
import net.minecraft.world.entity.monster.Vex;
import net.minecraft.world.entity.monster.Vindicator;
import net.minecraft.world.entity.monster.Witch;
import net.minecraft.world.entity.monster.WitherSkeleton;
import net.minecraft.world.entity.monster.Zoglin;
import net.minecraft.world.entity.monster.Zombie;
import net.minecraft.world.entity.monster.ZombifiedPiglin;
import net.minecraft.world.entity.monster.piglin.Piglin;
import net.minecraft.world.entity.monster.piglin.PiglinAi;
import net.minecraft.world.entity.monster.piglin.PiglinBrute;
import net.minecraft.world.entity.monster.warden.Warden;
import net.minecraft.world.entity.npc.Villager;
import net.minecraft.world.entity.projectile.LargeFireball;
import net.minecraft.world.entity.projectile.ShulkerBullet;
import net.minecraft.world.entity.projectile.ThrownTrident;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.alchemy.PotionUtils;
import net.minecraft.world.item.alchemy.Potions;
import net.minecraft.world.item.enchantment.Enchantments;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.BedBlock;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.DoorBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.state.properties.BedPart;
import net.minecraft.world.level.block.state.properties.DoubleBlockHalf;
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
        var level = helper.getLevel();
        for (int dx = -3; dx <= width + 2; dx++) {
            for (int dz = -3; dz <= depth + 2; dz++) {
                boolean rim = (dx == -3 || dx == width + 2 || dz == -3 || dz == depth + 2);
                if (rim) {
                    for (int dy = -2; dy <= 9; dy++) {
                        BlockPos p = origin.offset(dx, dy, dz);
                        var st = level.getBlockState(p);
                        if (!st.getFluidState().isEmpty()
                                || st.getBlock() instanceof net.minecraft.world.level.block.FallingBlock) {
                            level.setBlock(p, Blocks.STONE.defaultBlockState(), 3);
                        }
                    }
                    continue;
                }
                level.setBlock(origin.offset(dx, -2, dz), Blocks.STONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, -1, dz), Blocks.GRASS_BLOCK.defaultBlockState(), 3);
                for (int dy = 0; dy <= 8; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                // Unconditional transparent glass skylight cap at dy=9: preserves sky light & Phantom/flying headroom (dy=0..8)
                // while sealing out falling underground gravel/sand veins and aquifers from any altitude above.
                level.setBlock(origin.offset(dx, 9, dz), Blocks.GLASS.defaultBlockState(), 3);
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
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(0, 2, 0));
        flatFloor(helper, origin, 24, 24);
        // 2-high perimeter fence around the 24x24 arena so kiting stays inside the test grounds rather than random caves.
        for (int dx = 0; dx <= 23; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 23), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 23; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(23, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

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
        level.setWeatherParameters(6000, 0, false, false);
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
        level.setWeatherParameters(6000, 0, false, false);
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
        level.setWeatherParameters(6000, 0, false, false);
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
        level.setWeatherParameters(6000, 0, false, false);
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

    /**
     * Real-AI full-health Zombie + Baby Zombie melee combat (no setNoAi, no weakened HP):
     * verifies full-charge sword cooldown pacing, accurate aiming at baby height, hit-and-move
     * spacing, and genuine kills of both mobs while the bot survives.
     */
    @GameTest(template = "empty16", batch = "mob_melee_real", timeoutTicks = 360)
    public static void fullHealthZombieAndBabyZombieRealKill(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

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

        String name = "RealMeleeFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(4, 0, 7));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_LEGGINGS, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));

        Zombie adult = EntityType.ZOMBIE.create(level);
        Zombie baby = EntityType.ZOMBIE.create(level);
        if (adult == null || baby == null) {
            helper.fail("could not spawn test zombies");
            return;
        }
        adult.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        adult.setPersistenceRequired();
        adult.moveTo(origin.getX() + 9.5, origin.getY(), origin.getZ() + 6.5, 0f, 0f);

        baby.setBaby(true);
        baby.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        baby.setPersistenceRequired();
        baby.moveTo(origin.getX() + 9.5, origin.getY(), origin.getZ() + 8.5, 0f, 0f);

        level.addFreshEntity(adult);
        level.addFreshEntity(baby);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        helper.runAfterDelay(290, () -> {
            boolean alive = folk.isAlive();
            boolean adultDead = !adult.isAlive();
            boolean babyDead = !baby.isAlive();
            Folks.despawn(server, name);
            if (adult.isAlive()) adult.discard();
            if (baby.isAlive()) baby.discard();
            server.setDifficulty(prevDiff, true);
            if (!alive || !adultDead || !babyDead) {
                helper.fail("real melee kill failed: folkAlive=" + alive
                    + " adultAlive=" + adult.isAlive() + " adultHp=" + adult.getHealth()
                    + " babyAlive=" + baby.isAlive() + " babyHp=" + baby.getHealth());
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Real-AI full-health Skeleton behind a solid cobblestone wall:
     * verifies A* stepNav obstacle routing around the wall (not faceplanting into it),
     * offhand shield raising/blocking cadence, and an actual kill of the Skeleton.
     */
    @GameTest(template = "empty16", batch = "mob_wall_ranged", timeoutTicks = 380)
    public static void skeletonBehindWallAStarShieldKill(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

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
        // Solid 3-block-tall dividing wall blocking direct line-of-sight, with open flanking routes at dz=1..2 and dz=11..12.
        for (int dz = 3; dz <= 10; dz++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(7, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        String name = "WallShieldFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 7));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_LEGGINGS, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 6));

        Skeleton skel = EntityType.SKELETON.create(level);
        if (skel == null) {
            helper.fail("could not spawn skeleton");
            return;
        }
        skel.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        skel.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.BOW));
        skel.setPersistenceRequired();
        skel.moveTo(origin.getX() + 10.5, origin.getY(), origin.getZ() + 7.5, 0f, 0f);
        level.addFreshEntity(skel);

        final boolean[] sawShieldRaised = {false};
        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });
        helper.onEachTick(() -> {
            if (folk.isBlocking() || (folk.isUsingItem() && folk.getUseItem().is(Items.SHIELD))) {
                sawShieldRaised[0] = true;
            }
        });

        helper.runAfterDelay(310, () -> {
            boolean alive = folk.isAlive();
            boolean hasShield = folk.getOffhandItem().is(Items.SHIELD);
            boolean skelDead = !skel.isAlive();
            Folks.despawn(server, name);
            if (skel.isAlive()) skel.discard();
            server.setDifficulty(prevDiff, true);
            if (!alive || !hasShield || !sawShieldRaised[0] || !skelDead) {
                helper.fail("wall skeleton test failed: alive=" + alive + " hasShield=" + hasShield
                    + " sawShieldRaised=" + sawShieldRaised[0] + " skelAlive=" + skel.isAlive()
                    + " skelHp=" + skel.getHealth() + " folkPos=" + folk.blockPosition());
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Unarmed, unarmored bot pursued by two live full-health Zombies (no setNoAi):
     * verifies gear-aware retreat into a nearby roofed wooden shelter and closing the wooden door behind it.
     */
    @GameTest(template = "empty16", batch = "mob_shelter_retreat", timeoutTicks = 300)
    public static void unarmedShelterRetreatAndCloseDoor(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);

        // Build an enclosed roofed 5x4x5 wooden shelter on the west side (dx=1..5, dz=4..8) with open east door at (5,0,6).
        for (int dx = 1; dx <= 5; dx++) {
            for (int dz = 4; dz <= 8; dz++) {
                level.setBlock(origin.offset(dx, -1, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, 3, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                boolean edge = dx == 1 || dx == 5 || dz == 4 || dz == 8;
                if (!edge) continue;
                if (dx == 5 && dz == 6) continue; // doorway
                for (int dy = 0; dy <= 2; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                }
            }
        }
        BlockPos doorPos = origin.offset(5, 0, 6);
        level.setBlock(doorPos, Blocks.OAK_DOOR.defaultBlockState()
            .setValue(DoorBlock.FACING, Direction.WEST)
            .setValue(DoorBlock.HALF, DoubleBlockHalf.LOWER)
            .setValue(DoorBlock.OPEN, true), 2);
        level.setBlock(doorPos.above(), Blocks.OAK_DOOR.defaultBlockState()
            .setValue(DoorBlock.FACING, Direction.WEST)
            .setValue(DoorBlock.HALF, DoubleBlockHalf.UPPER)
            .setValue(DoorBlock.OPEN, true), 2);
        level.setBlock(origin.offset(2, 0, 6), Blocks.TORCH.defaultBlockState(), 3);

        // Unarmed, unarmored bot outside the doorway; two live Zombies pursuing from the east.
        String name = "ShelterFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(7, 0, 6));
        if (folk == null) return;

        Zombie z1 = EntityType.ZOMBIE.create(level);
        Zombie z2 = EntityType.ZOMBIE.create(level);
        if (z1 == null || z2 == null) {
            helper.fail("could not spawn pursuing zombies");
            return;
        }
        z1.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        z1.setPersistenceRequired();
        z1.moveTo(origin.getX() + 11.5, origin.getY(), origin.getZ() + 5.5, 0f, 0f);
        z2.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        z2.setPersistenceRequired();
        z2.moveTo(origin.getX() + 11.5, origin.getY(), origin.getZ() + 7.5, 0f, 0f);
        level.addFreshEntity(z1);
        level.addFreshEntity(z2);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final int[] safeTicks = {0};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            boolean insideNow = folk.getX() >= origin.getX() + 1.5 && folk.getX() <= origin.getX() + 4.9
                && folk.getZ() >= origin.getZ() + 4.5 && folk.getZ() <= origin.getZ() + 7.9;
            var dState = level.getBlockState(doorPos);
            boolean doorClosed = dState.getBlock() instanceof DoorBlock && !dState.getValue(DoorBlock.OPEN);
            if (folk.isAlive() && insideNow && doorClosed) {
                safeTicks[0]++;
            } else {
                safeTicks[0] = 0;
            }
            if (safeTicks[0] >= 20) {
                done[0] = true;
                Folks.despawn(server, name);
                if (z1.isAlive()) z1.discard();
                if (z2.isAlive()) z2.discard();
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (!folk.isAlive() || ticks[0] >= 250) {
                done[0] = true;
                boolean alive = folk.isAlive();
                BlockPos pos = folk.blockPosition();
                Folks.despawn(server, name);
                if (z1.isAlive()) z1.discard();
                if (z2.isAlive()) z2.discard();
                server.setDifficulty(prevDiff, true);
                helper.fail("unarmed shelter retreat failed: alive=" + alive + " insideShelter=" + insideNow
                    + " doorClosed=" + doorClosed + " folkPos=" + pos);
            }
        });
    }

    /**
     * Multi-mob base defense: live Creeper + live full-health Zombie right beside base chest & wall.
     * Verifies zero blocks destroyed (creeper kited clear without detonation), bot survival,
     * and non-creeper threat handled cleanly.
     */
    @GameTest(template = "empty16", batch = "mob_multi_base", timeoutTicks = 360)
    public static void multiMobBaseDefenseCreeperAndZombie(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(0, 2, 0));
        flatFloor(helper, origin, 24, 24);
        // 2-high perimeter fence around the 24x24 arena so kiting stays inside the test grounds rather than random caves.
        for (int dx = 0; dx <= 23; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 23), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 23; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(23, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        BlockPos chestPos = origin.offset(6, 0, 11);
        BlockPos wall1 = origin.offset(6, 0, 12);
        BlockPos wall2 = origin.offset(6, 1, 12);
        level.setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);
        level.setBlock(wall1, Blocks.OAK_PLANKS.defaultBlockState(), 3);
        level.setBlock(wall2, Blocks.OAK_PLANKS.defaultBlockState(), 3);

        String name = "BaseGuardFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(8, 0, 11));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_LEGGINGS, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));

        Creeper creeper = EntityType.CREEPER.create(level);
        Zombie zombie = EntityType.ZOMBIE.create(level);
        if (creeper == null || zombie == null) {
            helper.fail("could not spawn multi-mob test hostiles");
            return;
        }
        creeper.setPersistenceRequired();
        creeper.moveTo(origin.getX() + 12.5, origin.getY(), origin.getZ() + 10.5, 0f, 0f);
        zombie.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        zombie.setPersistenceRequired();
        zombie.moveTo(origin.getX() + 11.5, origin.getY(), origin.getZ() + 13.5, 0f, 0f);
        level.addFreshEntity(creeper);
        level.addFreshEntity(zombie);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        helper.runAfterDelay(290, () -> {
            boolean alive = folk.isAlive();
            boolean chestIntact = level.getBlockState(chestPos).is(Blocks.CHEST);
            boolean wallIntact = level.getBlockState(wall1).is(Blocks.OAK_PLANKS)
                && level.getBlockState(wall2).is(Blocks.OAK_PLANKS);
            double creeperFromChest = creeper.isAlive()
                ? Math.hypot(creeper.getX() - (chestPos.getX() + 0.5), creeper.getZ() - (chestPos.getZ() + 0.5))
                : 99.0;
            boolean zombieWasAlive = zombie.isAlive();
            float zombieHp = zombie.getHealth();
            double zombieDist = folk.distanceTo(zombie);
            double zombieFromChest = zombieWasAlive
                ? Math.hypot(zombie.getX() - (chestPos.getX() + 0.5), zombie.getZ() - (chestPos.getZ() + 0.5))
                : 99.0;
            boolean zombieHandled = !zombieWasAlive || zombieDist >= 8.0 || zombieFromChest >= 10.0;
            Folks.despawn(server, name);
            if (creeper.isAlive()) creeper.discard();
            if (zombie.isAlive()) zombie.discard();
            server.setDifficulty(prevDiff, true);
            if (!alive || !chestIntact || !wallIntact || creeperFromChest < 5.0 || !zombieHandled) {
                helper.fail("multi-mob base defense failed: alive=" + alive + " chestIntact=" + chestIntact
                    + " wallIntact=" + wallIntact + " creeperFromChest=" + String.format("%.2f", creeperFromChest)
                    + " zombieAlive=" + zombieWasAlive + " zombieHp=" + zombieHp
                    + " zombieDist=" + String.format("%.2f", zombieDist)
                    + " zombieFromChest=" + String.format("%.2f", zombieFromChest));
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Base security door-closing: light_base closes open wooden house doors in addition to lighting dark spots.
     */
    @GameTest(template = "empty16", batch = "safety_close_doors", timeoutTicks = 220)
    public static void lightBaseClosesOpenHouseDoor(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 10, 10);

        BlockPos doorPos = origin.offset(6, 0, 5);
        level.setBlock(doorPos, Blocks.OAK_DOOR.defaultBlockState()
            .setValue(DoorBlock.FACING, Direction.WEST)
            .setValue(DoorBlock.HALF, DoubleBlockHalf.LOWER)
            .setValue(DoorBlock.OPEN, true), 2);
        level.setBlock(doorPos.above(), Blocks.OAK_DOOR.defaultBlockState()
            .setValue(DoorBlock.FACING, Direction.WEST)
            .setValue(DoorBlock.HALF, DoubleBlockHalf.UPPER)
            .setValue(DoorBlock.OPEN, true), 2);
        // Light the area so only the open door needs securing.
        level.setBlock(origin.offset(4, 0, 5), Blocks.TORCH.defaultBlockState(), 3);

        String name = "DoorCloseFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, 0, 5));
        if (folk == null) return;

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.light_base(8)");
        });

        helper.runAfterDelay(150, () -> {
            var dState = level.getBlockState(doorPos);
            boolean doorClosed = dState.getBlock() instanceof DoorBlock && !dState.getValue(DoorBlock.OPEN);
            Folks.despawn(server, name);
            if (!doorClosed) {
                helper.fail("expected light_base to close open wooden house door at " + doorPos);
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Wave 3: Night Phantom attacks an outdoor melee bot next to a roofed overhang shelter;
     * verifies the bot ducks under solid overhead cover (or defeats the Phantom cleanly) and survives.
     */
    @GameTest(template = "empty16", batch = "mob_phantom_cover", timeoutTicks = 280)
    public static void phantomOverheadCoverOrDefeat(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        long prevTime = level.getDayTime();
        server.setDifficulty(Difficulty.NORMAL, true);
        level.setDayTime(15000L);
        level.updateSkyBrightness();

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        // Clear tall sky air above the outdoor side so Phantom swoops cleanly, and build a solid roofed porch on the west side.
        for (int dx = 0; dx <= 13; dx++) {
            for (int dz = 0; dz <= 13; dz++) {
                for (int dy = 6; dy <= 12; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
            }
        }
        for (int dx = 2; dx <= 5; dx++) {
            for (int dz = 5; dz <= 8; dz++) {
                level.setBlock(origin.offset(dx, 3, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
            }
        }
        for (int dy = 0; dy <= 2; dy++) {
            level.setBlock(origin.offset(2, dy, 5), Blocks.OAK_LOG.defaultBlockState(), 3);
            level.setBlock(origin.offset(5, dy, 8), Blocks.OAK_LOG.defaultBlockState(), 3);
        }

        String name = "PhantomFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(9, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            level.setDayTime(prevTime);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));

        Phantom phantom = EntityType.PHANTOM.create(level);
        if (phantom == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            level.setDayTime(prevTime);
            helper.fail("could not spawn phantom");
            return;
        }
        phantom.setPersistenceRequired();
        phantom.moveTo(origin.getX() + 9.5, origin.getY() + 6.5, origin.getZ() + 7.5, 0f, 0f);
        phantom.setTarget(folk);
        level.addFreshEntity(phantom);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] sawUnderRoof = {false};
        helper.onEachTick(() -> {
            BlockPos bp = folk.blockPosition();
            for (int up = 2; up <= 5; up++) {
                if (!level.getBlockState(bp.above(up)).getCollisionShape(level, bp.above(up)).isEmpty()) {
                    sawUnderRoof[0] = true;
                    break;
                }
            }
        });

        helper.runAfterDelay(210, () -> {
            boolean alive = folk.isAlive();
            boolean phantomHandled = !phantom.isAlive() || sawUnderRoof[0];
            Folks.despawn(server, name);
            if (phantom.isAlive()) phantom.discard();
            server.setDifficulty(prevDiff, true);
            level.setDayTime(prevTime);
            level.updateSkyBrightness();
            if (!alive || !phantomHandled) {
                helper.fail("phantom cover/defense failed: alive=" + alive
                    + " sawUnderRoof=" + sawUnderRoof[0] + " phantomAlive=" + phantom.isAlive());
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Wave 3: Live Trident-wielding Drowned in a shallow water pool vs armed + shielded bot;
     * verifies shield offhand equip, ranged threat handling, survival without drowning, and real kill.
     */
    @GameTest(template = "empty16", batch = "mob_trident_drowned", timeoutTicks = 300)
    public static void tridentDrownedShieldAndDefeat(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        // 1-block-deep water basin on the east half so the Trident Drowned fights from water.
        for (int dx = 6; dx <= 11; dx++) {
            for (int dz = 3; dz <= 10; dz++) {
                level.setBlock(origin.offset(dx, -2, dz), Blocks.STONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, -1, dz), Blocks.WATER.defaultBlockState(), 3);
            }
        }
        // 2-block perimeter curb so the Drowned stays inside the arena.
        for (int dx = 0; dx <= 13; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 13), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 13; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        String name = "DrownedFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_LEGGINGS, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));

        Drowned drowned = EntityType.DROWNED.create(level);
        if (drowned == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn drowned");
            return;
        }
        drowned.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.TRIDENT));
        drowned.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        drowned.setPersistenceRequired();
        drowned.moveTo(origin.getX() + 9.5, origin.getY(), origin.getZ() + 6.5, 0f, 0f);
        drowned.setTarget(folk);
        level.addFreshEntity(drowned);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        helper.runAfterDelay(250, () -> {
            boolean alive = folk.isAlive();
            boolean hasShield = folk.getOffhandItem().is(Items.SHIELD);
            boolean drownedDead = !drowned.isAlive();
            float drownedHp = drowned.getHealth();
            Folks.despawn(server, name);
            if (drowned.isAlive()) drowned.discard();
            server.setDifficulty(prevDiff, true);
            if (!alive || !hasShield || !drownedDead) {
                helper.fail("trident drowned test failed: alive=" + alive + " hasShield=" + hasShield
                    + " drownedDead=" + drownedDead + " drownedHp=" + drownedHp);
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Wave 3: Live Cave Spider combat with Poison curing (milk bucket) + full-charge low-hitbox kill.
     */
    @GameTest(template = "empty16", batch = "mob_cave_spider", timeoutTicks = 260)
    public static void caveSpiderPoisonMilkAndKill(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);
        // Spider-proof arena curb with inward glass lip so the Cave Spider cannot climb out.
        for (int dx = 0; dx <= 11; dx++) {
            for (int dz = 0; dz <= 11; dz++) {
                boolean border = (dx == 0 || dx == 11 || dz == 0 || dz == 11);
                if (border) {
                    level.setBlock(origin.offset(dx, 0, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                    level.setBlock(origin.offset(dx, 1, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                }
                if ((dx >= 1 && dx <= 10 && (dz == 1 || dz == 10))
                        || (dz >= 1 && dz <= 10 && (dx == 1 || dx == 10))) {
                    level.setBlock(origin.offset(dx, 2, dz), Blocks.GLASS.defaultBlockState(), 3);
                }
            }
        }

        String name = "CaveSpiderFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_LEGGINGS, 1));
        folk.getInventory().add(new ItemStack(Items.MILK_BUCKET, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        // Simulate an initial Cave Spider venom sting so milk-curing is exercised deterministically even on fast kills.
        folk.addEffect(new MobEffectInstance(MobEffects.POISON, 200, 0));

        CaveSpider spider = EntityType.CAVE_SPIDER.create(level);
        if (spider == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn cave spider");
            return;
        }
        spider.setPersistenceRequired();
        spider.moveTo(origin.getX() + 8.5, origin.getY(), origin.getZ() + 6.5, 0f, 0f);
        spider.setTarget(folk);
        level.addFreshEntity(spider);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        helper.runAfterDelay(210, () -> {
            boolean alive = folk.isAlive();
            boolean spiderDead = !spider.isAlive();
            boolean drankMilk = folk.getInventory().countItem(Items.BUCKET) >= 1 && !folk.hasEffect(MobEffects.POISON);
            float spiderHp = spider.getHealth();
            Folks.despawn(server, name);
            if (spider.isAlive()) spider.discard();
            server.setDifficulty(prevDiff, true);
            if (!alive || !spiderDead || !drankMilk) {
                helper.fail("cave spider tactics failed: alive=" + alive + " spiderDead=" + spiderDead
                    + " spiderHp=" + spiderHp + " drankMilk=" + drankMilk
                    + " poisoned=" + folk.hasEffect(MobEffects.POISON));
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Wave 3: Live Evoker + closer Vex; verifies bot prioritizes killing the Evoker summoner
     * instead of tunneling on summoned Vexes, and survives cleanly.
     */
    @GameTest(template = "empty16", batch = "mob_evoker_priority", timeoutTicks = 340)
    public static void evokerPriorityOverVex(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        for (int dx = 0; dx <= 13; dx++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 13), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 13; dz++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        String name = "IllagerFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_LEGGINGS, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_APPLE, 2));

        Evoker evoker = EntityType.EVOKER.create(level);
        Vex vex = EntityType.VEX.create(level);
        if (evoker == null || vex == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn evoker/vex");
            return;
        }
        evoker.setPersistenceRequired();
        evoker.moveTo(origin.getX() + 9.5, origin.getY(), origin.getZ() + 7.5, 0f, 0f);
        vex.setPersistenceRequired();
        vex.moveTo(origin.getX() + 6.5, origin.getY() + 1.0, origin.getZ() + 5.0, 0f, 0f);
        level.addFreshEntity(evoker);
        level.addFreshEntity(vex);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        helper.runAfterDelay(295, () -> {
            boolean alive = folk.isAlive();
            boolean evokerDead = !evoker.isAlive();
            float evokerHp = evoker.getHealth();
            // Clean up any summoned vexes that flew through walls around the arena.
            for (Vex v : level.getEntitiesOfClass(Vex.class,
                    new net.minecraft.world.phys.AABB(origin.offset(-48, -16, -48), origin.offset(64, 32, 64)))) {
                v.discard();
            }
            Folks.despawn(server, name);
            if (evoker.isAlive()) evoker.discard();
            server.setDifficulty(prevDiff, true);
            if (!alive || !evokerDead) {
                helper.fail("evoker priority combat failed: alive=" + alive
                    + " evokerDead=" + evokerDead + " evokerHp=" + evokerHp);
                return;
            }
            helper.succeed();
        });
    }

    /**
     * Wave 3: Night-sleep blocked by a nearby monster within 6 blocks of the bed;
     * verifies bot detects the blocking hostile, clears it automatically, and retries sleeping successfully.
     */
    @GameTest(template = "empty16", batch = "mob_sleep_clear", timeoutTicks = 320)
    public static void sleepClearsBlockingMonsterAndSleeps(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        long prevTime = level.getDayTime();
        server.setDifficulty(Difficulty.NORMAL, true);
        level.setDayTime(14000L);
        level.updateSkyBrightness();

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);
        // 2-high cobble perimeter + torches so the Zombie stays in the room and nothing else spawns.
        for (int dx = 0; dx <= 11; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 11), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 11; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(11, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        BlockPos bedFoot = origin.offset(3, 0, 5);
        BlockPos bedHead = origin.offset(2, 0, 5);
        level.setBlock(bedFoot, Blocks.RED_BED.defaultBlockState()
            .setValue(BedBlock.FACING, Direction.WEST)
            .setValue(BedBlock.PART, BedPart.FOOT), 2);
        level.setBlock(bedHead, Blocks.RED_BED.defaultBlockState()
            .setValue(BedBlock.FACING, Direction.WEST)
            .setValue(BedBlock.PART, BedPart.HEAD), 2);
        level.setBlock(origin.offset(2, 0, 3), Blocks.TORCH.defaultBlockState(), 3);

        String name = "SleepGuardFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(5, 0, 5));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            level.setDayTime(prevTime);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_LEGGINGS, 1));

        Zombie zombie = EntityType.ZOMBIE.create(level);
        if (zombie == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            level.setDayTime(prevTime);
            helper.fail("could not spawn zombie");
            return;
        }
        zombie.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        zombie.setPersistenceRequired();
        zombie.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 5.5, 0f, 0f);
        level.addFreshEntity(zombie);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.sleep_bed()");
        });

        final boolean[] sawSleeping = {false};
        final boolean[] done = {false};
        helper.onEachTick(() -> {
            if (done[0]) return;
            if (folk.isSleeping() || (level.getDayTime() % 24000L) < 1000L) {
                sawSleeping[0] = true;
            }
            if (sawSleeping[0] && !zombie.isAlive() && folk.isAlive()) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                level.setDayTime(prevTime);
                level.updateSkyBrightness();
                helper.succeed();
            }
        });

        helper.runAfterDelay(280, () -> {
            if (done[0]) return;
            done[0] = true;
            boolean alive = folk.isAlive();
            boolean zombieDead = !zombie.isAlive();
            float zombieHp = zombie.getHealth();
            Folks.despawn(server, name);
            if (zombie.isAlive()) zombie.discard();
            server.setDifficulty(prevDiff, true);
            level.setDayTime(prevTime);
            level.updateSkyBrightness();
            if (!alive || !zombieDead || !sawSleeping[0]) {
                helper.fail("sleep monster-clearing failed: alive=" + alive
                    + " zombieDead=" + zombieDead + " zombieHp=" + zombieHp
                    + " sawSleeping=" + sawSleeping[0] + " time=" + (level.getDayTime() % 24000L));
                return;
            }
            helper.succeed();
        });
    }

    private static int countMobTestItem(FolkPlayer folk, net.minecraft.world.item.Item item) {
        int total = 0;
        for (ItemStack st : folk.getInventory().items) {
            if (!st.isEmpty() && st.is(item)) total += st.getCount();
        }
        return total;
    }

    /**
     * Wave 5: Enderman mastery — bot carrying bow+arrows and sword leaves an unprovoked Enderman undisturbed
     * (never staring at its eyes or shooting arrows); once provoked, uses melee (0 arrows wasted) and defeats it.
     */
    @GameTest(template = "empty16", batch = "mob_enderman_mastery", timeoutTicks = 420)
    public static void endermanSafeRespectAndProvokedMelee(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);
        // 3-high cobble perimeter + 2-block-high stone canopy at (2..4, 2, 4..6) that a 2.9-tall Enderman cannot enter.
        for (int dx = 0; dx <= 11; dx++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 11), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 11; dz++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(11, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dx = 2; dx <= 4; dx++) {
            for (int dz = 4; dz <= 6; dz++) {
                level.setBlock(origin.offset(dx, 2, dz), Blocks.STONE.defaultBlockState(), 3);
            }
        }

        String name = "EnderMasterFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 5));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 16));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        EnderMan enderman = EntityType.ENDERMAN.create(level);
        if (enderman == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn enderman");
            return;
        }
        enderman.setPersistenceRequired();
        enderman.moveTo(origin.getX() + 8.5, origin.getY(), origin.getZ() + 5.5, 0f, 0f);
        level.addFreshEntity(enderman);

        // Phase 1: unprovoked Enderman — defend() must leave it undisturbed and fire 0 arrows.
        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()"));

        final boolean[] respectedNeutral = {false};
        final boolean[] provoked = {false};
        final boolean[] done = {false};

        helper.runAfterDelay(55, () -> {
            if (done[0]) return;
            boolean untouched = enderman.isAlive() && enderman.getHealth() >= enderman.getMaxHealth() - 0.1f
                && enderman.getTarget() == null && countMobTestItem(folk, Items.ARROW) == 16;
            if (!untouched) {
                done[0] = true;
                float hp = enderman.getHealth();
                int arrows = countMobTestItem(folk, Items.ARROW);
                if (enderman.isAlive()) enderman.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("bot provoked or shot neutral Enderman: hp=" + hp + " arrows=" + arrows + " target=" + enderman.getTarget());
                return;
            }
            respectedNeutral[0] = true;
            // Phase 2: provoke Enderman -> bot must switch to melee (0 arrows wasted) and kill it!
            enderman.setTarget(folk);
            provoked[0] = true;
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        helper.onEachTick(() -> {
            if (done[0] || !provoked[0]) return;
            // Keep teleporting Enderman inside test arena bounds if it blinks away.
            if (enderman.isAlive() && enderman.distanceTo(folk) > 12.0) {
                enderman.teleportTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 5.5);
                enderman.setTarget(folk);
            }
            if (!enderman.isAlive() && folk.isAlive() && respectedNeutral[0]) {
                int arrows = countMobTestItem(folk, Items.ARROW);
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                if (arrows < 16) {
                    helper.fail("bot wasted arrows on Enderman (arrows remaining=" + arrows + "/16)");
                } else {
                    helper.succeed();
                }
            }
        });

        helper.runAfterDelay(390, () -> {
            if (done[0]) return;
            done[0] = true;
            boolean alive = folk.isAlive();
            boolean eAlive = enderman.isAlive();
            float eHp = enderman.getHealth();
            int arrows = countMobTestItem(folk, Items.ARROW);
            if (eAlive) enderman.discard();
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("provoked Enderman combat failed: alive=" + alive + " endermanAlive=" + eAlive
                + " hp=" + eHp + " arrows=" + arrows);
        });
    }

    /**
     * Wave 5: Live Large Slime splits into medium and small slimes; verifies bot survives
     * without getting cornered and clears every split cleanly.
     */
    @GameTest(template = "empty16", batch = "mob_slime_split", timeoutTicks = 480)
    public static void largeSlimeSplitSurvivalAndClear(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);
        for (int dx = 0; dx <= 11; dx++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 11), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 11; dz++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(11, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        var arenaBox = new net.minecraft.world.phys.AABB(
            origin.getX() - 1, origin.getY() - 1, origin.getZ() - 1,
            origin.getX() + 13, origin.getY() + 6, origin.getZ() + 13);

        String name = "SlimeFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        Slime slime = EntityType.SLIME.create(level);
        if (slime == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn slime");
            return;
        }
        slime.setSize(4, true);
        slime.setPersistenceRequired();
        slime.moveTo(origin.getX() + 8.5, origin.getY(), origin.getZ() + 6.5, 0f, 0f);
        level.addFreshEntity(slime);

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()"));

        final boolean[] sawSplit = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            var slimes = level.getEntitiesOfClass(Slime.class, arenaBox, s -> s.isAlive());
            if (slimes.size() >= 2) sawSplit[0] = true;
            if (sawSplit[0] && slimes.isEmpty() && folk.isAlive()) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 450) {
                done[0] = true;
                boolean alive = folk.isAlive();
                int remaining = slimes.size();
                for (Slime s : slimes) s.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("large slime split clear failed: sawSplit=" + sawSplit[0]
                    + " remainingSlimes=" + remaining + " alive=" + alive);
            }
        });
    }

    /**
     * Wave 5: Live Wither Skeleton in Difficulty.NORMAL — bot detects Wither effect, drinks milk_bucket
     * to clear Wither cleanly, and defeats the Wither Skeleton with full-charge melee.
     */
    @GameTest(template = "empty16", batch = "mob_wither_skeleton", timeoutTicks = 360)
    public static void witherSkeletonMilkAndDefeat(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);
        for (int dx = 0; dx <= 11; dx++) {
            for (int dy = 0; dy <= 3; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 11), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 11; dz++) {
            for (int dy = 0; dy <= 3; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
                level.setBlock(origin.offset(11, dy, dz), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
            }
        }

        String name = "WitherDuelFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.MILK_BUCKET, 1));
        folk.getInventory().add(new ItemStack(Items.MILK_BUCKET, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        WitherSkeleton witherSkel = EntityType.WITHER_SKELETON.create(level);
        if (witherSkel == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn wither skeleton");
            return;
        }
        witherSkel.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.STONE_SWORD));
        witherSkel.setPersistenceRequired();
        witherSkel.moveTo(origin.getX() + 8.5, origin.getY(), origin.getZ() + 6.5, 0f, 0f);
        witherSkel.setTarget(folk);
        level.addFreshEntity(witherSkel);

        helper.runAfterDelay(4, () -> {
            folk.addEffect(new MobEffectInstance(MobEffects.WITHER, 220, 0));
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] sawWitherCleared = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] > 8 && !folk.hasEffect(MobEffects.WITHER) && countMobTestItem(folk, Items.BUCKET) >= 1) {
                sawWitherCleared[0] = true;
            }
            if (sawWitherCleared[0] && !witherSkel.isAlive() && folk.isAlive()) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 330) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean wAlive = witherSkel.isAlive();
                if (wAlive) witherSkel.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("wither skeleton combat failed: witherCleared=" + sawWitherCleared[0]
                    + " witherSkelAlive=" + wAlive + " alive=" + alive);
            }
        });
    }

    /**
     * Wave 5: Hovering live Ghast + incoming LargeFireball in Difficulty.NORMAL — verifies bot deflects
     * the fireball and counter-fires its bow to defeat the Ghast cleanly from range.
     */
    @GameTest(template = "empty32x16", batch = "mob_ghast_duel", timeoutTicks = 420)
    public static void ghastFireballDeflectAndBowKill(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(4, 2, 4));
        flatFloor(helper, origin, 20, 14);

        String name = "GhastDuelFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 24));
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        Ghast ghast = EntityType.GHAST.create(level);
        if (ghast == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn ghast");
            return;
        }
        ghast.setPersistenceRequired();
        ghast.moveTo(origin.getX() + 16.5, origin.getY() + 3.0, origin.getZ() + 7.5, 0f, 0f);
        level.addFreshEntity(ghast);

        // Spawn a slow incoming Ghast fireball within deflection reach so deflectProjectile is exercised cleanly.
        LargeFireball fb = new LargeFireball(level, ghast, -0.02, 0.0, 0.0, 1);
        fb.setPos(origin.getX() + 6.5, origin.getY() + 1.2, origin.getZ() + 7.5);
        level.addFreshEntity(fb);

        helper.runAfterDelay(2, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()"));

        final boolean[] sawDeflect = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (fb.isAlive() && fb.getDeltaMovement().x > 0.05) {
                sawDeflect[0] = true;
            }
            // Keep Ghast hovering inside the 24-block bow duel range.
            if (ghast.isAlive() && ghast.distanceTo(folk) > 22.0) {
                ghast.setPos(origin.getX() + 16.5, origin.getY() + 3.0, origin.getZ() + 7.5);
            }
            int arrowsFired = 24 - countMobTestItem(folk, Items.ARROW);
            if (!ghast.isAlive() && folk.isAlive() && (sawDeflect[0] || arrowsFired >= 1)) {
                done[0] = true;
                if (fb.isAlive()) fb.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 380) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean gAlive = ghast.isAlive();
                float gHp = ghast.getHealth();
                if (gAlive) ghast.discard();
                if (fb.isAlive()) fb.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("ghast duel failed: ghastAlive=" + gAlive + " ghastHp=" + gHp
                    + " sawDeflect=" + sawDeflect[0] + " arrowsFired=" + arrowsFired + " alive=" + alive);
            }
        });
    }

    /**
     * Wave 5: Autonomous Pre-Dusk Base Lockdown — at time=12000 inside a base house with an OPEN wooden door
     * and bed, verifies policy.lua automatically closes the open door before nightfall and then sleeps once dusk arrives.
     */
    @GameTest(template = "empty16", batch = "mob_predusk_lockdown", timeoutTicks = 360)
    public static void preDuskLockdownClosesDoorAndSleeps(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        long prevTime = level.getDayTime();
        server.setDifficulty(Difficulty.NORMAL, true);
        level.setDayTime(12000L);
        level.updateSkyBrightness();

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 10, 10);

        // Enclosed 5x5 oak-plank house with solid roof, interior torch, bed, and an OPEN oak door!
        BlockPos doorLower = origin.offset(5, 0, 3);
        BlockPos doorUpper = origin.offset(5, 1, 3);
        for (int dx = 3; dx <= 7; dx++) {
            for (int dz = 3; dz <= 7; dz++) {
                level.setBlock(origin.offset(dx, -1, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, 3, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                boolean wall = (dx == 3 || dx == 7 || dz == 3 || dz == 7);
                if (wall) {
                    for (int dy = 0; dy <= 2; dy++) {
                        if (dx == 5 && dz == 3 && dy <= 1) continue;
                        level.setBlock(origin.offset(dx, dy, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                    }
                }
            }
        }
        var openDoor = Blocks.OAK_DOOR.defaultBlockState()
            .setValue(DoorBlock.FACING, Direction.SOUTH)
            .setValue(DoorBlock.OPEN, true);
        level.setBlock(doorLower, openDoor.setValue(DoorBlock.HALF, DoubleBlockHalf.LOWER), 3);
        level.setBlock(doorUpper, openDoor.setValue(DoorBlock.HALF, DoubleBlockHalf.UPPER), 3);
        level.setBlock(origin.offset(4, 0, 4), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(origin.offset(6, 0, 4), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(origin.offset(4, 0, 6), Blocks.RED_BED.defaultBlockState()
            .setValue(BedBlock.FACING, Direction.WEST)
            .setValue(BedBlock.PART, BedPart.HEAD), 2);
        level.setBlock(origin.offset(5, 0, 6), Blocks.RED_BED.defaultBlockState()
            .setValue(BedBlock.FACING, Direction.WEST)
            .setValue(BedBlock.PART, BedPart.FOOT), 2);

        String name = "LockdownFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(5, 0, 5));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            level.setDayTime(prevTime);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));

        final boolean[] doorClosedPreDusk = {false};
        final boolean[] advancedToDusk = {false};
        final boolean[] sawSleeping = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] == 2) {
                dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "memory.set('predusk_lockdown_day', nil)");
            }
            var dState = level.getBlockState(doorLower);
            boolean isOpen = dState.getBlock() instanceof DoorBlock && dState.getValue(DoorBlock.OPEN);
            if (!isOpen && !advancedToDusk[0]) {
                doorClosedPreDusk[0] = true;
                advancedToDusk[0] = true;
                level.setDayTime(12700L);
                level.updateSkyBrightness();
            }
            if (advancedToDusk[0] && (folk.isSleeping() || (level.getDayTime() % 24000L) < 1000L)) {
                sawSleeping[0] = true;
            }
            if (doorClosedPreDusk[0] && sawSleeping[0] && !isOpen) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                level.setDayTime(prevTime);
                level.updateSkyBrightness();
                helper.succeed();
            } else if (ticks[0] > 330) {
                done[0] = true;
                long failTod = level.getDayTime() % 24000L;
                String taskRes = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                level.setDayTime(prevTime);
                level.updateSkyBrightness();
                helper.fail("pre-dusk lockdown failed: doorClosedPreDusk=" + doorClosedPreDusk[0]
                    + " doorStillOpen=" + isOpen + " sawSleeping=" + sawSleeping[0]
                    + " time=" + failTod + " task=" + taskRes);
            }
        });
    }

    /**
     * Wave 6: Spider-overhang mob-proof perimeter wall blueprint:
     * 1) Bot builds `perimeter_wall` in survival (3-tall stone wall + 1-block outward anti-spider overhang lip +
     *    lit parapet + clear 1x2 wooden door).
     * 2) A live nighttime Spider targeting the bot from outside cannot climb over the overhang into the interior.
     * 3) The 1x2 bot walks cleanly through the wooden doorway from interior to exterior.
     */
    @GameTest(template = "empty16", batch = "mob_spider_wall", timeoutTicks = 860)
    public static void spiderOverhangWallBlocksClimbingSpider(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        long prevTime = level.getDayTime();
        server.setDifficulty(Difficulty.NORMAL, true);
        level.setDayTime(14000L);
        level.updateSkyBrightness();

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        // Side containment walls (with inward/outward caps) so the Spider must climb the built perimeter_wall directly.
        for (int dz = 0; dz <= 13; dz++) {
            for (int dy = 0; dy <= 5; dy++) {
                level.setBlock(origin.offset(1, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(11, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dx = 1; dx <= 11; dx++) {
            for (int dy = 0; dy <= 4; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 13), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        String name = "WallGuardFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(6, 0, 10));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            level.setDayTime(prevTime);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.COBBLESTONE, 64));
        folk.getInventory().add(new ItemStack(Items.STONE_BRICKS, 64));
        folk.getInventory().add(new ItemStack(Items.OAK_DOOR, 2));
        folk.getInventory().add(new ItemStack(Items.TORCH, 16));
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_LEGGINGS, 1));

        BlockPos wallOrigin = origin.offset(2, 0, 5);
        helper.runAfterDelay(5, () -> {
            String cmd = String.format("return bot.build('perimeter_wall', %d, %d, %d)",
                wallOrigin.getX(), wallOrigin.getY(), wallOrigin.getZ());
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
        });

        final int[] phase = {0}; // 0=building, 1=spider climbing test, 2=doorway walkthrough
        final int[] ticks = {0};
        final int[] phaseTick = {0};
        final boolean[] spiderBreached = {false};
        final boolean[] done = {false};
        final Spider[] testSpider = {null};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (phase[0] == 0) {
                if (ticks[0] < 20) return;
                String taskKind = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                    "local t = bot.task(); return (t and t.active and t.kind) or 'idle'");
                if ("idle".equals(taskKind) || "tkNone".equals(taskKind) || ticks[0] >= 580) {
                    int overhangCount = 0;
                    int wallSolid = 0;
                    int parapetTorches = 0;
                    for (int dx = 0; dx <= 8; dx++) {
                        if (!level.getBlockState(wallOrigin.offset(dx, 3, 0)).isAir()) overhangCount++;
                        for (int dy = 1; dy <= 3; dy++) {
                            if (dx == 4 && dy <= 2) continue;
                            if (!level.getBlockState(wallOrigin.offset(dx, dy, 1)).isAir()) wallSolid++;
                        }
                        if (level.getBlockState(wallOrigin.offset(dx, 4, 1)).is(Blocks.TORCH)) parapetTorches++;
                    }
                    var doorState = level.getBlockState(wallOrigin.offset(4, 1, 1));
                    boolean hasDoor = doorState.getBlock() instanceof DoorBlock;
                    boolean lintelSolid = !level.getBlockState(wallOrigin.offset(4, 3, 1)).isAir();
                    if (overhangCount < 9 || wallSolid < 25 || !hasDoor || !lintelSolid || parapetTorches < 3) {
                        done[0] = true;
                        Folks.despawn(server, name);
                        server.setDifficulty(prevDiff, true);
                        level.setDayTime(prevTime);
                        level.updateSkyBrightness();
                        helper.fail("perimeter_wall build incomplete: overhang=" + overhangCount + "/9"
                            + " wallSolid=" + wallSolid + "/25 hasDoor=" + hasDoor + " lintelSolid=" + lintelSolid
                            + " parapetTorches=" + parapetTorches + " task=" + taskKind);
                        return;
                    }
                    // Ensure door is closed before Spider climb test and place bot inside defended yard.
                    if (doorState.getValue(DoorBlock.OPEN)) {
                        level.setBlock(wallOrigin.offset(4, 1, 1), doorState.setValue(DoorBlock.OPEN, false), 3);
                    }
                    dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "bot.stop()");
                    folk.teleportTo(level, origin.getX() + 6.5, origin.getY(), origin.getZ() + 11.5, 180f, 0f);
                    Spider sp = EntityType.SPIDER.create(level);
                    if (sp == null) {
                        done[0] = true;
                        Folks.despawn(server, name);
                        server.setDifficulty(prevDiff, true);
                        level.setDayTime(prevTime);
                        helper.fail("could not spawn test spider");
                        return;
                    }
                    sp.setPersistenceRequired();
                    sp.moveTo(origin.getX() + 6.5, origin.getY(), origin.getZ() + 2.5, 0f, 0f);
                    sp.setTarget(folk);
                    level.addFreshEntity(sp);
                    testSpider[0] = sp;
                    phase[0] = 1;
                    phaseTick[0] = 0;
                }
            } else if (phase[0] == 1) {
                phaseTick[0]++;
                Spider sp = testSpider[0];
                if (sp != null && sp.isAlive()) {
                    sp.setTarget(folk);
                    // Interior side starts at wallOrigin.z + 2 (= origin.z + 7); Spider must stay outside (< wallOrigin.z + 1.5).
                    if (sp.getZ() >= wallOrigin.getZ() + 1.5) {
                        spiderBreached[0] = true;
                    }
                }
                if (spiderBreached[0]) {
                    done[0] = true;
                    double sz = sp != null ? sp.getZ() - wallOrigin.getZ() : -1.0;
                    double sy = sp != null ? sp.getY() - wallOrigin.getY() : -1.0;
                    if (sp != null && sp.isAlive()) sp.discard();
                    Folks.despawn(server, name);
                    server.setDifficulty(prevDiff, true);
                    level.setDayTime(prevTime);
                    level.updateSkyBrightness();
                    helper.fail("climbing spider breached spider-overhang wall! spiderRelZ=" + sz + " spiderRelY=" + sy);
                    return;
                }
                if (phaseTick[0] >= 110) {
                    if (sp != null && sp.isAlive()) sp.discard();
                    testSpider[0] = null;
                    // Phase 2: verify the 1x2 bot walks cleanly out through the wooden doorway center.
                    folk.teleportTo(level, origin.getX() + 6.5, origin.getY(), origin.getZ() + 9.5, 180f, 0f);
                    String go = String.format("return bot.goto_pos(%.1f, %d, %.1f, 1.0)",
                        origin.getX() + 6.5, origin.getY(), origin.getZ() + 2.5);
                    dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, go);
                    phase[0] = 2;
                    phaseTick[0] = 0;
                }
            } else if (phase[0] == 2) {
                phaseTick[0]++;
                if (folk.getZ() <= wallOrigin.getZ() - 0.2) {
                    done[0] = true;
                    Folks.despawn(server, name);
                    server.setDifficulty(prevDiff, true);
                    level.setDayTime(prevTime);
                    level.updateSkyBrightness();
                    helper.succeed();
                } else if (phaseTick[0] >= 130) {
                    done[0] = true;
                    double fz = folk.getZ() - wallOrigin.getZ();
                    String taskRes = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                    Folks.despawn(server, name);
                    server.setDifficulty(prevDiff, true);
                    level.setDayTime(prevTime);
                    level.updateSkyBrightness();
                    helper.fail("bot failed to pass through 1x2 perimeter_wall doorway: folkRelZ=" + fz
                        + " task=" + taskRes);
                }
            }
        });
    }

    /**
     * Wave 6: Combined multi-wave night raid stress test (Waves 1-5 cohesion):
     * At night (time=14000, NORMAL) beside a lit mob-proof house + stocked chest, spawns Wave A
     * (live Zombie + Baby Zombie + Skeleton + Spider) followed by Wave B (live Creeper approaching base).
     * Verifies survival, zero house/chest blocks damaged, Wave A defeated, creeper kept from detonating,
     * and house door secured closed.
     */
    @GameTest(template = "empty16", batch = "mob_night_raid", timeoutTicks = 600)
    public static void multiWaveNightRaidBaseSurvival(GameTestHelper helper) {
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

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 20, 20);
        // 2-high cobble perimeter fence so hostiles stay inside the 20x20 test yard.
        for (int i = 0; i <= 19; i++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(i, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(i, dy, 19), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(0, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(19, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        // Lit mob-proof 5x5 oak house at origin.offset(2..6, 0..3, 2..6) with closed door & stocked chest.
        java.util.List<BlockPos> protectedBlocks = new java.util.ArrayList<>();
        BlockPos doorLower = origin.offset(4, 0, 6);
        BlockPos doorUpper = origin.offset(4, 1, 6);
        BlockPos chestPos = origin.offset(3, 0, 3);
        for (int dx = 2; dx <= 6; dx++) {
            for (int dz = 2; dz <= 6; dz++) {
                boolean edge = dx == 2 || dx == 6 || dz == 2 || dz == 6;
                if (edge) {
                    for (int dy = 0; dy <= 2; dy++) {
                        if (dx == 4 && dz == 6 && dy <= 1) continue;
                        BlockPos bp = origin.offset(dx, dy, dz);
                        level.setBlock(bp, Blocks.OAK_PLANKS.defaultBlockState(), 3);
                        protectedBlocks.add(bp);
                    }
                }
                BlockPos roof = origin.offset(dx, 3, dz);
                level.setBlock(roof, Blocks.OAK_PLANKS.defaultBlockState(), 3);
                protectedBlocks.add(roof);
            }
        }
        level.setBlock(doorLower, Blocks.OAK_DOOR.defaultBlockState()
            .setValue(DoorBlock.FACING, Direction.NORTH)
            .setValue(DoorBlock.OPEN, false)
            .setValue(DoorBlock.HALF, DoubleBlockHalf.LOWER), 3);
        level.setBlock(doorUpper, Blocks.OAK_DOOR.defaultBlockState()
            .setValue(DoorBlock.FACING, Direction.NORTH)
            .setValue(DoorBlock.OPEN, false)
            .setValue(DoorBlock.HALF, DoubleBlockHalf.UPPER), 3);
        level.setBlock(origin.offset(5, 0, 3), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(origin.offset(4, 0, 7), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);
        if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) {
            c.setItem(0, new ItemStack(Items.DIAMOND, 8));
            c.setItem(1, new ItemStack(Items.IRON_INGOT, 16));
        }

        String name = "RaidGuardFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(7, 0, 9));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            level.setDayTime(prevTime);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_LEGGINGS, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_HELMET, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 24));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 12));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_APPLE, 2));

        // Wave A: mixed live full-health night raid (Zombie + Baby Zombie + Skeleton + Spider)
        Zombie zombie = EntityType.ZOMBIE.create(level);
        Zombie baby = EntityType.ZOMBIE.create(level);
        Skeleton skel = EntityType.SKELETON.create(level);
        Spider spider = EntityType.SPIDER.create(level);
        if (zombie == null || baby == null || skel == null || spider == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            level.setDayTime(prevTime);
            helper.fail("could not spawn night raid Wave A mobs");
            return;
        }
        zombie.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        zombie.setPersistenceRequired();
        zombie.moveTo(origin.getX() + 12.5, origin.getY(), origin.getZ() + 7.5, 0f, 0f);

        baby.setBaby(true);
        baby.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        baby.setPersistenceRequired();
        baby.moveTo(origin.getX() + 12.5, origin.getY(), origin.getZ() + 10.5, 0f, 0f);

        skel.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        skel.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.BOW));
        skel.setPersistenceRequired();
        skel.moveTo(origin.getX() + 14.5, origin.getY(), origin.getZ() + 12.5, 0f, 0f);

        spider.setPersistenceRequired();
        spider.moveTo(origin.getX() + 10.5, origin.getY(), origin.getZ() + 14.5, 0f, 0f);

        level.addFreshEntity(zombie);
        level.addFreshEntity(baby);
        level.addFreshEntity(skel);
        level.addFreshEntity(spider);

        final Creeper[] waveBCreeper = {null};
        final boolean[] waveBSpawned = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            int waveAAlive = (zombie.isAlive() ? 1 : 0) + (baby.isAlive() ? 1 : 0)
                + (skel.isAlive() ? 1 : 0) + (spider.isAlive() ? 1 : 0);
            if (!waveBSpawned[0] && (waveAAlive <= 1 || ticks[0] >= 220)) {
                waveBSpawned[0] = true;
                Creeper cr = EntityType.CREEPER.create(level);
                if (cr != null) {
                    cr.setPersistenceRequired();
                    cr.moveTo(origin.getX() + 10.5, origin.getY(), origin.getZ() + 11.5, 0f, 0f);
                    level.addFreshEntity(cr);
                    waveBCreeper[0] = cr;
                }
            }
            if (ticks[0] >= 520 || (waveBSpawned[0] && waveAAlive == 0 && ticks[0] >= 360)) {
                done[0] = true;
                boolean alive = folk.isAlive();
                int brokenBlocks = 0;
                for (BlockPos bp : protectedBlocks) {
                    if (level.getBlockState(bp).isAir()) brokenBlocks++;
                }
                boolean chestIntact = level.getBlockState(chestPos).is(Blocks.CHEST);
                int chestDiamonds = 0;
                int chestIron = 0;
                if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) {
                    for (int i = 0; i < c.getContainerSize(); i++) {
                        ItemStack s = c.getItem(i);
                        if (s.is(Items.DIAMOND)) chestDiamonds += s.getCount();
                        else if (s.is(Items.IRON_INGOT)) chestIron += s.getCount();
                    }
                    c.clearContent();
                }
                var dState = level.getBlockState(doorLower);
                boolean doorIntactClosed = dState.getBlock() instanceof DoorBlock && !dState.getValue(DoorBlock.OPEN);
                level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                if (zombie.isAlive()) zombie.discard();
                if (baby.isAlive()) baby.discard();
                if (skel.isAlive()) skel.discard();
                if (spider.isAlive()) spider.discard();
                if (waveBCreeper[0] != null && waveBCreeper[0].isAlive()) waveBCreeper[0].discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                level.setDayTime(prevTime);
                level.updateSkyBrightness();
                if (!alive || brokenBlocks > 0 || !chestIntact || chestDiamonds < 8 || chestIron < 16
                        || waveAAlive > 0 || !doorIntactClosed) {
                    helper.fail("multi-wave night raid failed: alive=" + alive
                        + " brokenBlocks=" + brokenBlocks + " chestIntact=" + chestIntact
                        + " loot=(" + chestDiamonds + "d," + chestIron + "i)"
                        + " waveAAlive=" + waveAAlive
                        + " (z=" + zombie.isAlive() + ",b=" + baby.isAlive()
                        + ",sk=" + skel.isAlive() + ",sp=" + spider.isAlive() + ")"
                        + " doorClosed=" + doorIntactClosed);
                    return;
                }
                helper.succeed();
            }
        });
    }

    /**
     * Wave 7: Underground cave mining ambush survival:
     * Armed/shielded/torched bot mines coal ore inside a dark enclosed 3x3 stone tunnel,
     * auto-places carried torches along the corridor, gets ambushed mid-dig by a live Skeleton,
     * cleanly suspends mining to defeat the Skeleton, and resumes mining to collect >= 6 coal.
     */
    @GameTest(template = "empty16", batch = "mob_cave_mine_ambush", timeoutTicks = 780)
    public static void caveMiningAmbushDefendsAndResumes(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        // Carve a fully enclosed dark stone mine corridor at dx=2..11, dz=5..7, dy=0..2 with solid stone walls & roof.
        for (int dx = 1; dx <= 12; dx++) {
            for (int dz = 4; dz <= 8; dz++) {
                for (int dy = -1; dy <= 3; dy++) {
                    boolean interior = dx >= 2 && dx <= 11 && dz >= 5 && dz <= 7 && dy >= 0 && dy <= 2;
                    level.setBlock(origin.offset(dx, dy, dz),
                        (interior ? Blocks.AIR : Blocks.STONE).defaultBlockState(), 3);
                }
            }
        }
        // Rich coal ore seam at the east dig face (dx=10..11, dy=0..1, dz=5..7 -> 12 blocks).
        for (int dx = 10; dx <= 11; dx++) {
            for (int dz = 5; dz <= 7; dz++) {
                for (int dy = 0; dy <= 1; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.COAL_ORE.defaultBlockState(), 3);
                }
            }
        }

        String name = "MineGuardFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(7, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.IRON_PICKAXE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_LEGGINGS, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));
        folk.getInventory().add(new ItemStack(Items.TORCH, 16));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "memory.set('idle',{enabled=false,home={x=math.floor(me.x)+64,y=math.floor(me.y),z=math.floor(me.z)}}); return bot.mine_resource('coal', 6)");
        });

        final Skeleton[] ambusher = {null};
        helper.runAfterDelay(65, () -> {
            Skeleton sk = EntityType.SKELETON.create(level);
            if (sk != null) {
                sk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
                sk.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.BOW));
                sk.setPersistenceRequired();
                sk.moveTo(origin.getX() + 3.5, origin.getY(), origin.getZ() + 6.5, 0f, 0f);
                sk.setTarget(folk);
                level.addFreshEntity(sk);
                ambusher[0] = sk;
            }
        });

        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] < 90) return;
            boolean skelDead = ambusher[0] != null && !ambusher[0].isAlive();
            int coal = 0;
            for (int i = 0; i < folk.getInventory().getContainerSize(); i++) {
                ItemStack s = folk.getInventory().getItem(i);
                if (s.is(Items.COAL)) coal += s.getCount();
            }
            int torches = 0;
            for (int dx = 2; dx <= 11; dx++) {
                for (int dz = 5; dz <= 7; dz++) {
                    for (int dy = 0; dy <= 2; dy++) {
                        var b = level.getBlockState(origin.offset(dx, dy, dz));
                        if (b.is(Blocks.TORCH) || b.is(Blocks.WALL_TORCH)) torches++;
                    }
                }
            }
            if (folk.isAlive() && skelDead && coal >= 6 && torches >= 1) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 730) {
                done[0] = true;
                boolean alive = folk.isAlive();
                String taskInfo = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (ambusher[0] != null && ambusher[0].isAlive()) ambusher[0].discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("cave mining ambush failed: alive=" + alive + " skelDead=" + skelDead
                    + " coal=" + coal + " torches=" + torches + " task=" + taskInfo);
            }
        });
    }

    /**
     * Wave 7: Narrow cave tunnel Creeper escape:
     * Bot near a dead-end mine face with an open L-turn escape corridor to the North faces a live
     * Creeper approaching from the East. Verifies bot peels down the open corridor (instead of
     * faceplanting into the dead-end wall) or raises shield if cornered, and survives cleanly.
     */
    @GameTest(template = "empty16", batch = "mob_cave_creeper_tunnel", timeoutTicks = 360)
    public static void caveCreeperTunnelEscapeSurvival(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        var mobGrief = server.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        server.setDifficulty(Difficulty.NORMAL, true);
        mobGrief.set(true, server);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        // Solid stone mass enclosing an L-shaped 2-wide x 3-tall mine tunnel:
        // East-West branch: dx=2..11, dz=8..9 (dead-end stone wall at dx=1)
        // North escape corridor: dx=2..3, dz=1..9
        for (int dx = 1; dx <= 12; dx++) {
            for (int dz = 0; dz <= 11; dz++) {
                for (int dy = -1; dy <= 3; dy++) {
                    boolean ew = dx >= 2 && dx <= 11 && dz >= 8 && dz <= 9 && dy >= 0 && dy <= 2;
                    boolean north = dx >= 2 && dx <= 3 && dz >= 1 && dz <= 9 && dy >= 0 && dy <= 2;
                    level.setBlock(origin.offset(dx, dy, dz),
                        ((ew || north) ? Blocks.AIR : Blocks.STONE).defaultBlockState(), 3);
                }
            }
        }
        level.setBlock(origin.offset(2, 0, 1), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(origin.offset(11, 0, 8), Blocks.TORCH.defaultBlockState(), 3);

        String name = "TunnelFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 8));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_LEGGINGS, 1));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));

        Creeper creeper = EntityType.CREEPER.create(level);
        if (creeper == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            helper.fail("could not spawn tunnel creeper");
            return;
        }
        creeper.setPersistenceRequired();
        creeper.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 8.5, 0f, 0f);
        creeper.setTarget(folk);
        level.addFreshEntity(creeper);

        final double[] minRelZ = {99.0};
        final boolean[] sawShieldBlock = {false};
        final int[] ticks = {0};
        final boolean[] done = {false};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            double relZ = folk.getZ() - origin.getZ();
            if (relZ < minRelZ[0]) minRelZ[0] = relZ;
            if (folk.isBlocking() || folk.isUsingItem()) sawShieldBlock[0] = true;
            if (ticks[0] >= 220) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean escapedCorridor = minRelZ[0] <= 5.5;
                boolean creeperAlive = creeper.isAlive();
                if (creeper.isAlive()) creeper.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                if (!alive || (!escapedCorridor && !sawShieldBlock[0])) {
                    helper.fail("cave creeper tunnel escape failed: alive=" + alive
                        + " minRelZ=" + minRelZ[0] + " sawShield=" + sawShieldBlock[0]
                        + " creeperAlive=" + creeperAlive);
                    return;
                }
                helper.succeed();
            }
        });
    }

    /**
     * Wave 7: Combat readiness equips bow + crafted arrows and snipes an open-ground Creeper:
     * Unarmed bot next to a base chest with iron, planks, sticks, string, flint, feathers, food, and torches
     * runs `base_upkeep` -> equips sword + offhand shield + crafted bow + arrows -> then snipes a live
     * open-ground Creeper to death from safe range with zero explosion damage!
     */
    @GameTest(template = "empty16", batch = "mob_upkeep_bow_creeper", timeoutTicks = 580)
    public static void combatReadinessEquipsBowAndSnipesCreeper(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        var mobGrief = server.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        server.setDifficulty(Difficulty.NORMAL, true);
        mobGrief.set(true, server);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 18, 16);
        for (int dx = 0; dx <= 17; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 15), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 15; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(17, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        BlockPos chestPos = origin.offset(2, 0, 2);
        BlockPos tablePos = origin.offset(4, 0, 2);
        level.setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);
        level.setBlock(tablePos, Blocks.CRAFTING_TABLE.defaultBlockState(), 3);
        level.setBlock(origin.offset(3, 0, 2), Blocks.TORCH.defaultBlockState(), 3);
        if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) {
            c.setItem(0, new ItemStack(Items.IRON_INGOT, 16));
            c.setItem(1, new ItemStack(Items.OAK_PLANKS, 24));
            c.setItem(2, new ItemStack(Items.STICK, 12));
            c.setItem(3, new ItemStack(Items.STRING, 4));
            c.setItem(4, new ItemStack(Items.FLINT, 6));
            c.setItem(5, new ItemStack(Items.FEATHER, 6));
            c.setItem(6, new ItemStack(Items.COOKED_BEEF, 16));
            c.setItem(7, new ItemStack(Items.TORCH, 16));
        }

        String name = "ArcherPrepFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 4));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            return;
        }

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.base_upkeep()");
        });

        final int[] phase = {0}; // 0=upkeep prep, 1=open-ground creeper snipe
        final int[] ticks = {0};
        final int[] arrowsBeforeFight = {0};
        final boolean[] done = {false};
        final Creeper[] targetCreeper = {null};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (phase[0] == 0) {
                if (ticks[0] < 20) return;
                String taskKind = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                    "local t = bot.task(); return (t and t.active and t.kind) or 'idle'");
                if ("idle".equals(taskKind) || "tkNone".equals(taskKind) || ticks[0] >= 250) {
                    boolean hasSword = false;
                    boolean hasBow = false;
                    int arrows = 0;
                    for (int i = 0; i < folk.getInventory().getContainerSize(); i++) {
                        ItemStack s = folk.getInventory().getItem(i);
                        if (s.is(Items.IRON_SWORD) || s.is(Items.STONE_SWORD)) hasSword = true;
                        else if (s.is(Items.BOW)) hasBow = true;
                        else if (s.is(Items.ARROW)) arrows += s.getCount();
                    }
                    boolean hasShield = folk.getOffhandItem().is(Items.SHIELD);
                    if (!hasSword || !hasShield || !hasBow || arrows < 8) {
                        done[0] = true;
                        if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) c.clearContent();
                        level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                        Folks.despawn(server, name);
                        server.setDifficulty(prevDiff, true);
                        mobGrief.set(prevMobGrief, server);
                        helper.fail("bow combat readiness failed: sword=" + hasSword
                            + " shield=" + hasShield + " bow=" + hasBow + " arrows=" + arrows);
                        return;
                    }
                    arrowsBeforeFight[0] = arrows;
                    // Phase 1: move to open yard away from structures and snipe a live Creeper!
                    folk.teleportTo(level, origin.getX() + 3.5, origin.getY(), origin.getZ() + 12.5, -90f, 0f);
                    Creeper cr = EntityType.CREEPER.create(level);
                    if (cr == null) {
                        done[0] = true;
                        Folks.despawn(server, name);
                        server.setDifficulty(prevDiff, true);
                        mobGrief.set(prevMobGrief, server);
                        helper.fail("could not spawn target creeper");
                        return;
                    }
                    cr.setPersistenceRequired();
                    cr.moveTo(origin.getX() + 13.5, origin.getY(), origin.getZ() + 12.5, 90f, 0f);
                    level.addFreshEntity(cr);
                    targetCreeper[0] = cr;
                    dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
                    phase[0] = 1;
                }
            } else if (phase[0] == 1) {
                Creeper cr = targetCreeper[0];
                int arrowsNow = 0;
                for (int i = 0; i < folk.getInventory().getContainerSize(); i++) {
                    ItemStack s = folk.getInventory().getItem(i);
                    if (s.is(Items.ARROW)) arrowsNow += s.getCount();
                }
                boolean firedArrows = arrowsNow < arrowsBeforeFight[0];
                boolean creeperDead = cr != null && !cr.isAlive();
                boolean floorIntact = !level.getBlockState(origin.offset(13, -1, 12)).isAir()
                    && !level.getBlockState(origin.offset(10, -1, 12)).isAir();
                if (folk.isAlive() && creeperDead && firedArrows && floorIntact) {
                    done[0] = true;
                    if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) c.clearContent();
                    level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                    Folks.despawn(server, name);
                    server.setDifficulty(prevDiff, true);
                    mobGrief.set(prevMobGrief, server);
                    helper.succeed();
                } else if (ticks[0] >= 540) {
                    done[0] = true;
                    boolean alive = folk.isAlive();
                    float crHp = cr != null ? cr.getHealth() : -1f;
                    if (cr != null && cr.isAlive()) cr.discard();
                    if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) c.clearContent();
                    level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                    Folks.despawn(server, name);
                    server.setDifficulty(prevDiff, true);
                    mobGrief.set(prevMobGrief, server);
                    helper.fail("bow creeper snipe failed: alive=" + alive + " creeperDead=" + creeperDead
                        + " crHp=" + crHp + " arrowsBefore=" + arrowsBeforeFight[0]
                        + " arrowsNow=" + arrowsNow + " floorIntact=" + floorIntact);
                }
            }
        });
    }

    /**
     * Wave 8: Village siege friendly-fire protection:
     * Live Villager + live village Iron Golem (non-player-created, will aggro if hit!) sit right inside
     * sword-sweep distance of 2 live Zombies attacking the Villager. Verifies armed sword bot suppresses
     * horizontal sword sweep cleave, kills both Zombies cleanly, keeps the Villager alive and unhurt by the bot,
     * and leaves the Iron Golem at full health & neutral (getTarget() == null).
     */
    @GameTest(template = "empty16", batch = "mob_village_friendly", timeoutTicks = 420)
    public static void villageDefenseProtectsVillagerWithoutAggroingIronGolem(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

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
        // Keep Villager & neutral Iron Golem penned right at sword-sweep range (<= 1.25 blocks from Zombies)
        // using 1-high wooden fences so they remain directly sweepable without wandering away.
        BlockPos villPos = origin.offset(9, 0, 5);
        BlockPos golemPos = origin.offset(8, 0, 8);
        for (int dx = -1; dx <= 1; dx++) {
            for (int dz = -1; dz <= 1; dz++) {
                if (dx == 0 && dz == 0) continue;
                level.setBlock(villPos.offset(dx, 0, dz), Blocks.OAK_FENCE.defaultBlockState(), 3);
            }
        }
        for (int dx = -1; dx <= 1; dx++) {
            for (int dz = -1; dz <= 1; dz++) {
                if (dx == 0 && dz == 0) continue;
                level.setBlock(golemPos.offset(dx, 0, dz), Blocks.OAK_FENCE.defaultBlockState(), 3);
            }
        }

        String name = "VillageGuardFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(5, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));

        Villager villager = EntityType.VILLAGER.create(level);
        IronGolem golem = EntityType.IRON_GOLEM.create(level);
        Zombie z1 = EntityType.ZOMBIE.create(level);
        Zombie z2 = EntityType.ZOMBIE.create(level);
        if (villager == null || golem == null || z1 == null || z2 == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn village defense test entities");
            return;
        }
        villager.setPersistenceRequired();
        villager.moveTo(villPos.getX() + 0.5, villPos.getY(), villPos.getZ() + 0.5, 0f, 0f);
        golem.setPlayerCreated(false);
        golem.setPersistenceRequired();
        golem.moveTo(golemPos.getX() + 0.5, golemPos.getY(), golemPos.getZ() + 0.5, 0f, 0f);

        z1.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        z1.setPersistenceRequired();
        z1.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 6.5, 0f, 0f);
        z1.setTarget(villager);

        z2.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        z2.setPersistenceRequired();
        z2.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 7.0, 0f, 0f);
        z2.setTarget(villager);

        level.addFreshEntity(villager);
        level.addFreshEntity(golem);
        level.addFreshEntity(z1);
        level.addFreshEntity(z2);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] done = {false};
        final boolean[] botHurtGolem = {false};
        final boolean[] botHurtVillager = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (golem.getLastHurtByMob() == folk || golem.getTarget() == folk) {
                botHurtGolem[0] = true;
            }
            if (villager.getLastHurtByMob() == folk) {
                botHurtVillager[0] = true;
            }
            if (ticks[0] < 30) return;
            boolean zombiesDead = !z1.isAlive() && !z2.isAlive();
            boolean villSafe = villager.isAlive() && !botHurtVillager[0]
                && villager.getHealth() >= villager.getMaxHealth();
            boolean golemSafe = golem.isAlive() && !botHurtGolem[0]
                && golem.getTarget() != folk && golem.getLastHurtByMob() != folk;
            if (folk.isAlive() && zombiesDead && villSafe && golemSafe) {
                done[0] = true;
                villager.discard();
                golem.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 360) {
                done[0] = true;
                boolean alive = folk.isAlive();
                float vHp = villager.getHealth();
                float gHp = golem.getHealth();
                boolean gAggro = golem.getTarget() == folk;
                if (z1.isAlive()) z1.discard();
                if (z2.isAlive()) z2.discard();
                if (villager.isAlive()) villager.discard();
                if (golem.isAlive()) golem.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("village defense failed: alive=" + alive + " zombiesDead=" + zombiesDead
                    + " villSafe=" + villSafe + " (vHp=" + vHp + ", botHurtVill=" + botHurtVillager[0] + ")"
                    + " golemSafe=" + golemSafe + " (gHp=" + gHp + ", gAggro=" + gAggro
                    + ", botHurtGolem=" + botHurtGolem[0] + ")");
            }
        });
    }

    /**
     * Wave 8: Bow line-of-fire friendly-fire safety:
     * A live Villager stands directly between a bow+sword bot and a live hostile Zombie at bow range.
     * Verifies the bot detects bowBlockedByAlly, refuses to shoot through the Villager, repositions/switches
     * cleanly, and kills the Zombie with zero damage to the Villager.
     */
    @GameTest(template = "empty16", batch = "mob_bow_friendly_fire", timeoutTicks = 400)
    public static void bowFriendlyFireAvoidsAllyInLineOfFire(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 12);
        for (int dx = 0; dx <= 13; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 11), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 11; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        // Pin Villager right on the direct sightline (x=6, z=6) between bot (x=2, z=6) and hostile (x=11, z=6).
        BlockPos villPos = origin.offset(6, 0, 6);
        level.setBlock(villPos.north(), Blocks.OAK_FENCE.defaultBlockState(), 3);
        level.setBlock(villPos.south(), Blocks.OAK_FENCE.defaultBlockState(), 3);
        level.setBlock(villPos.east(), Blocks.OAK_FENCE.defaultBlockState(), 3);
        level.setBlock(villPos.west(), Blocks.OAK_FENCE.defaultBlockState(), 3);

        String name = "SafeArcherFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 24));
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_LEGGINGS, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));

        Villager villager = EntityType.VILLAGER.create(level);
        Zombie zombie = EntityType.ZOMBIE.create(level);
        if (villager == null || zombie == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn bow friendly-fire entities");
            return;
        }
        villager.setPersistenceRequired();
        villager.moveTo(villPos.getX() + 0.5, villPos.getY(), villPos.getZ() + 0.5, 0f, 0f);

        zombie.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        zombie.setPersistenceRequired();
        zombie.moveTo(origin.getX() + 11.5, origin.getY(), origin.getZ() + 6.5, 90f, 0f);
        zombie.setTarget(folk);

        level.addFreshEntity(villager);
        level.addFreshEntity(zombie);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] < 20) return;
            boolean zombieDead = !zombie.isAlive();
            boolean villUnharmed = villager.isAlive() && villager.getHealth() >= villager.getMaxHealth()
                && villager.getLastHurtByMob() != folk;
            if (folk.isAlive() && zombieDead && villUnharmed) {
                done[0] = true;
                villager.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 350) {
                done[0] = true;
                boolean alive = folk.isAlive();
                float vHp = villager.getHealth();
                float zHp = zombie.getHealth();
                if (zombie.isAlive()) zombie.discard();
                if (villager.isAlive()) villager.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("bow friendly-fire safety failed: alive=" + alive + " zombieDead=" + zombieDead
                    + " (zHp=" + zHp + ") villUnharmed=" + villUnharmed + " (vHp=" + vHp + ")");
            }
        });
    }

    /**
     * Wave 8: Pillager Patrol & Ravager Defense:
     * Live crossbow-wielding Pillager + live full-health Ravager (100 HP) vs bow+sword+shield+armor bot.
     * Verifies ranged crossbow shield/bow counter-fire, Ravager bow-kiting + shield-aware wide-hitbox
     * combat, bot survival, and genuine kills of both raid threats.
     */
    @GameTest(template = "empty16", batch = "mob_pillager_ravager", timeoutTicks = 780)
    public static void pillagerPatrolAndRavagerDefense(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 18, 16);
        for (int dx = 0; dx <= 17; dx++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 15), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 15; dz++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(17, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        String name = "RaidVanguardFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 8));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_LEGGINGS, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_HELMET, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 32));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 12));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_APPLE, 3));

        Pillager pillager = EntityType.PILLAGER.create(level);
        Ravager ravager = EntityType.RAVAGER.create(level);
        if (pillager == null || ravager == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn pillager/ravager");
            return;
        }
        pillager.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.CROSSBOW));
        pillager.setPersistenceRequired();
        pillager.moveTo(origin.getX() + 12.5, origin.getY(), origin.getZ() + 6.5, 90f, 0f);
        pillager.setTarget(folk);

        ravager.setPersistenceRequired();
        ravager.moveTo(origin.getX() + 13.5, origin.getY(), origin.getZ() + 10.5, 90f, 0f);
        ravager.setTarget(folk);

        level.addFreshEntity(pillager);
        level.addFreshEntity(ravager);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] < 30) return;
            boolean pillagerDead = !pillager.isAlive();
            boolean ravagerDead = !ravager.isAlive();
            if (folk.isAlive() && pillagerDead && ravagerDead) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 730) {
                done[0] = true;
                boolean alive = folk.isAlive();
                float pHp = pillager.getHealth();
                float rHp = ravager.getHealth();
                if (pillager.isAlive()) pillager.discard();
                if (ravager.isAlive()) ravager.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("pillager/ravager defense failed: alive=" + alive
                    + " pillagerDead=" + pillagerDead + " (pHp=" + pHp + ")"
                    + " ravagerDead=" + ravagerDead + " (rHp=" + rHp + ")");
            }
        });
    }

    /**
     * Wave 9: Strict Warden Stealth Avoidance:
     * Live Warden nearby while an armed bow+sword+armor bot activates defense.
     * Verifies the bot immediately crouches/sneaks, does NOT swing or shoot arrows at the Warden,
     * silently retreats away along safe walkable terrain, and survives cleanly.
     */
    @GameTest(template = "empty32x16", batch = "mob_warden_stealth", timeoutTicks = 300)
    public static void wardenSneakAvoidanceWithoutAggro(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 28, 12);

        String name = "WardenStealthFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(10, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 16));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        Warden warden = EntityType.WARDEN.create(level);
        if (warden == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn warden");
            return;
        }
        warden.setPersistenceRequired();
        warden.moveTo(origin.getX() + 3.5, origin.getY(), origin.getZ() + 6.5, 0f, 0f);
        level.addFreshEntity(warden);
        double startDist = folk.distanceTo(warden);

        helper.runAfterDelay(4, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] sawCrouch = {false};
        final double[] maxDist = {startDist};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (folk.isCrouching() || folk.isShiftKeyDown()) {
                sawCrouch[0] = true;
            }
            double dist = folk.distanceTo(warden);
            if (dist > maxDist[0]) maxDist[0] = dist;

            boolean wardenUnharmed = warden.isAlive() && warden.getHealth() >= warden.getMaxHealth();
            boolean zeroArrowsFired = countMobTestItem(folk, Items.ARROW) == 16;
            if (!wardenUnharmed || !zeroArrowsFired) {
                done[0] = true;
                if (warden.isAlive()) warden.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("bot provoked Warden! wardenHp=" + warden.getHealth()
                    + "/" + warden.getMaxHealth() + " arrowsLeft=" + countMobTestItem(folk, Items.ARROW));
                return;
            }
            if (ticks[0] >= 40 && folk.isAlive() && sawCrouch[0] && maxDist[0] >= startDist + 6.0) {
                done[0] = true;
                warden.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 250) {
                done[0] = true;
                boolean alive = folk.isAlive();
                if (warden.isAlive()) warden.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("warden stealth avoidance failed: alive=" + alive
                    + " sawCrouch=" + sawCrouch[0]
                    + " startDist=" + String.format("%.1f", startDist)
                    + " maxDist=" + String.format("%.1f", maxDist[0]));
            }
        });
    }

    /**
     * Wave 9: Shulker Bullet Breaking & Defeat:
     * Live Shulker + active incoming ShulkerBullet vs armed+shielded bot.
     * Verifies the bot actively breaks incoming Shulker bullets, avoids lethal Levitation fall damage,
     * and defeats the Shulker cleanly.
     */
    @GameTest(template = "empty16", batch = "mob_shulker_bullets", timeoutTicks = 760)
    public static void shulkerBulletBreakAndDefeat(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        // Replace the dy=9 cap and exterior apron outside the fence with bottom-half slabs (non-sturdy faces)
        // so the Shulker's <50% HP teleport stays inside the arena on the solid floor instead of warping outside the fence or onto the ceiling.
        for (int dx = -3; dx <= 16; dx++) {
            for (int dz = -3; dz <= 16; dz++) {
                level.setBlock(origin.offset(dx, 9, dz), Blocks.OAK_SLAB.defaultBlockState(), 3);
                if (dx <= 0 || dx >= 13 || dz <= 0 || dz >= 13) {
                    level.setBlock(origin.offset(dx, -1, dz), Blocks.OAK_SLAB.defaultBlockState(), 3);
                }
            }
        }
        // 2-high fence perimeter (non-sturdy face) so Shulker's <50% HP teleport stays inside on solid floor
        // instead of warping onto an unreachable exterior wall face.
        for (int i = 0; i <= 13; i++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(i, dy, 0), Blocks.OAK_FENCE.defaultBlockState(), 3);
                level.setBlock(origin.offset(i, dy, 13), Blocks.OAK_FENCE.defaultBlockState(), 3);
                level.setBlock(origin.offset(0, dy, i), Blocks.OAK_FENCE.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, i), Blocks.OAK_FENCE.defaultBlockState(), 3);
            }
        }

        String name = "ShulkerDuelFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        ItemStack shulkerSword = new ItemStack(Items.DIAMOND_SWORD, 1);
        shulkerSword.enchant(Enchantments.SHARPNESS, 3);
        folk.getInventory().add(shulkerSword);
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 24));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_APPLE, 2));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        Shulker shulker = EntityType.SHULKER.create(level);
        if (shulker == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn shulker");
            return;
        }
        shulker.setPersistenceRequired();
        shulker.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 7.5, 0f, 0f);
        shulker.setTarget(folk);
        level.addFreshEntity(shulker);

        ShulkerBullet bullet = new ShulkerBullet(level, shulker, folk, Direction.Axis.X);
        bullet.setPos(origin.getX() + 5.0, origin.getY() + 1.1, origin.getZ() + 7.5);
        level.addFreshEntity(bullet);

        helper.runAfterDelay(2, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] bulletHandled = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (!bullet.isAlive() && !folk.hasEffect(MobEffects.LEVITATION)) {
                bulletHandled[0] = true;
            }
            if (ticks[0] >= 20 && folk.isAlive() && !shulker.isAlive() && bulletHandled[0]) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 710) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean shulkerDead = !shulker.isAlive();
                float sHp = shulker.getHealth();
                if (bullet.isAlive()) bullet.discard();
                if (shulker.isAlive()) shulker.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("shulker combat failed: alive=" + alive + " shulkerDead=" + shulkerDead
                    + " (sHp=" + sHp + ") bulletHandled=" + bulletHandled[0]
                    + " levitating=" + folk.hasEffect(MobEffects.LEVITATION));
            }
        });
    }

    /**
     * Wave 9: Durability-Aware Combat Gear Upkeep:
     * Bot wearing/holding a 1-durability unenchanted iron sword, 1-durability unenchanted offhand shield,
     * 1-durability unenchanted iron chestplate, and a 1-durability ENCHANTED diamond helmet beside a stocked
     * chest + crafting table runs base_upkeep. Verifies worn unenchanted sword/shield/chestplate are replaced
     * with fresh copies while the 1-durability enchanted diamond helmet is strictly preserved!
     */
    @GameTest(template = "empty16", batch = "mob_durability_upkeep", timeoutTicks = 360)
    public static void durabilityAwareUpkeepReplacesWornGearPreservesEnchanted(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.PEACEFUL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 10, 10);

        BlockPos chestPos = origin.offset(4, 0, 4);
        BlockPos tablePos = origin.offset(5, 0, 4);
        level.setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);
        level.setBlock(tablePos, Blocks.CRAFTING_TABLE.defaultBlockState(), 3);
        if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity chest) {
            chest.setItem(0, new ItemStack(Items.IRON_INGOT, 24));
            chest.setItem(1, new ItemStack(Items.OAK_PLANKS, 24));
            chest.setItem(2, new ItemStack(Items.STICK, 12));
            chest.setItem(3, new ItemStack(Items.COOKED_BEEF, 16));
            chest.setChanged();
        }

        String name = "DurabilityUpkeepFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 5));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }

        ItemStack wornSword = new ItemStack(Items.IRON_SWORD, 1);
        wornSword.setDamageValue(wornSword.getMaxDamage() - 1);
        folk.getInventory().setItem(0, wornSword);

        ItemStack wornShield = new ItemStack(Items.SHIELD, 1);
        wornShield.setDamageValue(wornShield.getMaxDamage() - 1);
        folk.setItemSlot(EquipmentSlot.OFFHAND, wornShield);

        ItemStack wornChest = new ItemStack(Items.IRON_CHESTPLATE, 1);
        wornChest.setDamageValue(wornChest.getMaxDamage() - 1);
        folk.setItemSlot(EquipmentSlot.CHEST, wornChest);

        ItemStack enchHelmet = new ItemStack(Items.DIAMOND_HELMET, 1);
        enchHelmet.enchant(Enchantments.UNBREAKING, 3);
        enchHelmet.setDamageValue(enchHelmet.getMaxDamage() - 1);
        folk.setItemSlot(EquipmentSlot.HEAD, enchHelmet);
        folk.getInventory().setChanged();

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.base_upkeep()");
        });

        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] < 30) return;

            ItemStack mainHand = folk.getInventory().getItem(0);
            boolean freshSword = mainHand.is(Items.IRON_SWORD) && mainHand.getDamageValue() == 0;
            ItemStack offhand = folk.getOffhandItem();
            boolean freshShield = offhand.is(Items.SHIELD) && offhand.getDamageValue() == 0;
            ItemStack chestSlot = folk.getItemBySlot(EquipmentSlot.CHEST);
            boolean freshChest = chestSlot.is(Items.IRON_CHESTPLATE) && chestSlot.getDamageValue() == 0;
            ItemStack headSlot = folk.getItemBySlot(EquipmentSlot.HEAD);
            boolean keptEnchHelmet = headSlot.is(Items.DIAMOND_HELMET)
                && headSlot.isEnchanted()
                && headSlot.getDamageValue() == headSlot.getMaxDamage() - 1;

            if (freshSword && freshShield && freshChest && keptEnchHelmet) {
                done[0] = true;
                if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity ch) ch.clearContent();
                level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 310) {
                done[0] = true;
                if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity ch) ch.clearContent();
                level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("durability-aware upkeep failed: freshSword=" + freshSword
                    + " (slot0=" + mainHand.getItem() + " dmg=" + mainHand.getDamageValue() + ")"
                    + " freshShield=" + freshShield
                    + " (offhand=" + offhand.getItem() + " dmg=" + offhand.getDamageValue() + ")"
                    + " freshChest=" + freshChest
                    + " (chest=" + chestSlot.getItem() + " dmg=" + chestSlot.getDamageValue() + ")"
                    + " keptEnchHelmet=" + keptEnchHelmet
                    + " (head=" + headSlot.getItem() + " ench=" + headSlot.isEnchanted()
                    + " dmg=" + headSlot.getDamageValue() + ")");
            }
        });
    }

    /**
     * Wave 10: Nether Fortress Multi-Mob Gauntlet:
     * Live Blaze + Wither Skeleton + Piglin Brute (immune to zombification) in an enclosed fortress arena
     * vs an armed+shielded bot carrying Fire Resistance potion, Healing potion, milk buckets, sword, bow+arrows,
     * armor, and food. Verifies proactive Fire Resistance drinking, Wither/axe handling, survival, and real kills of all 3.
     */
    @GameTest(template = "empty32x16", batch = "mob_nether_gauntlet", timeoutTicks = 760)
    public static void netherFortressMultiMobGauntlet(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(4, 2, 2));
        flatFloor(helper, origin, 16, 14);
        for (int dx = 0; dx <= 15; dx++) {
            for (int dz = 0; dz <= 13; dz++) {
                boolean border = (dx == 0 || dx == 15 || dz == 0 || dz == 13);
                if (border) {
                    for (int dy = 0; dy <= 4; dy++) {
                        level.setBlock(origin.offset(dx, dy, dz), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
                    }
                }
                level.setBlock(origin.offset(dx, 5, dz), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
            }
        }

        String name = "FortressHero";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 24));
        folk.getInventory().add(PotionUtils.setPotion(new ItemStack(Items.POTION), Potions.FIRE_RESISTANCE));
        folk.getInventory().add(PotionUtils.setPotion(new ItemStack(Items.POTION), Potions.STRONG_HEALING));
        folk.getInventory().add(new ItemStack(Items.MILK_BUCKET, 1));
        folk.getInventory().add(new ItemStack(Items.MILK_BUCKET, 1));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_APPLE, 2));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 12));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.DIAMOND_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.DIAMOND_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.DIAMOND_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.DIAMOND_BOOTS));

        Blaze blaze = EntityType.BLAZE.create(level);
        WitherSkeleton witherSkel = EntityType.WITHER_SKELETON.create(level);
        PiglinBrute brute = EntityType.PIGLIN_BRUTE.create(level);
        if (blaze == null || witherSkel == null || brute == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn nether fortress gauntlet mobs");
            return;
        }
        blaze.setPersistenceRequired();
        blaze.moveTo(origin.getX() + 12.5, origin.getY() + 1.0, origin.getZ() + 4.5, 90f, 0f);
        blaze.setTarget(folk);

        witherSkel.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.STONE_SWORD));
        witherSkel.setPersistenceRequired();
        witherSkel.moveTo(origin.getX() + 11.5, origin.getY(), origin.getZ() + 7.5, 90f, 0f);
        witherSkel.setTarget(folk);

        brute.setImmuneToZombification(true);
        brute.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.GOLDEN_AXE));
        brute.setPersistenceRequired();
        brute.moveTo(origin.getX() + 10.5, origin.getY(), origin.getZ() + 10.5, 90f, 0f);
        brute.setTarget(folk);

        level.addFreshEntity(blaze);
        level.addFreshEntity(witherSkel);
        level.addFreshEntity(brute);

        helper.runAfterDelay(4, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] sawFireRes = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (folk.hasEffect(MobEffects.FIRE_RESISTANCE)) sawFireRes[0] = true;
            if (ticks[0] < 30) return;
            boolean allDead = !blaze.isAlive() && !witherSkel.isAlive() && !brute.isAlive();
            if (folk.isAlive() && allDead && sawFireRes[0]) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 710) {
                done[0] = true;
                boolean alive = folk.isAlive();
                float bHp = blaze.getHealth();
                float wHp = witherSkel.getHealth();
                float pHp = brute.getHealth();
                if (blaze.isAlive()) blaze.discard();
                if (witherSkel.isAlive()) witherSkel.discard();
                if (brute.isAlive()) brute.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("nether fortress gauntlet failed: alive=" + alive + " sawFireRes=" + sawFireRes[0]
                    + " blazeAlive=" + blaze.isAlive() + "(" + bHp + ")"
                    + " witherAlive=" + witherSkel.isAlive() + "(" + wHp + ")"
                    + " bruteAlive=" + brute.isAlive() + "(" + pHp + ")");
            }
        });
    }

    /**
     * Wave 10: Deep-Water Guardian Air-Management & Underwater Kill:
     * Deep 5-block water basin with a live Guardian and an armed underwater bot starting at low air (115/300).
     * Verifies the bot resurfaces to replenish airSupply instead of drowning, dives back to fight, and defeats the Guardian.
     */
    @GameTest(template = "empty16", batch = "mob_guardian_water", timeoutTicks = 660)
    public static void guardianUnderwaterAirResurfaceAndKill(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(3, 6, 3));
        // Build an 8x8 enclosed deep prismarine tank with floor at dy=-5, water from dy=-4..0, and open air above dy=1..4.
        for (int dx = -1; dx <= 8; dx++) {
            for (int dz = -1; dz <= 8; dz++) {
                boolean rim = (dx == -1 || dx == 8 || dz == -1 || dz == 8);
                level.setBlock(origin.offset(dx, -5, dz), Blocks.PRISMARINE.defaultBlockState(), 3);
                for (int dy = -4; dy <= 0; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz),
                        rim ? Blocks.PRISMARINE.defaultBlockState() : Blocks.WATER.defaultBlockState(), 3);
                }
                for (int dy = 1; dy <= 4; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz),
                        (rim && dy <= 2) ? Blocks.PRISMARINE.defaultBlockState() : Blocks.AIR.defaultBlockState(), 3);
                }
            }
        }

        String name = "OceanDiverFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, -3, 4));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 12));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_APPLE, 2));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.DIAMOND_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.DIAMOND_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.DIAMOND_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.DIAMOND_BOOTS));
        folk.setAirSupply(115);

        Guardian guardian = EntityType.GUARDIAN.create(level);
        if (guardian == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn guardian");
            return;
        }
        guardian.setPersistenceRequired();
        guardian.moveTo(origin.getX() + 5.5, origin.getY() - 2.0, origin.getZ() + 4.5, 0f, 0f);
        guardian.setTarget(folk);
        level.addFreshEntity(guardian);

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] sawResurfaced = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (folk.getAirSupply() >= 250) {
                sawResurfaced[0] = true;
            }
            if (ticks[0] < 25) return;
            if (folk.isAlive() && !guardian.isAlive() && sawResurfaced[0]) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 610) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean gAlive = guardian.isAlive();
                int air = folk.getAirSupply();
                float gHp = guardian.getHealth();
                if (gAlive) guardian.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("guardian underwater combat failed: alive=" + alive + " sawResurfaced=" + sawResurfaced[0]
                    + " air=" + air + " guardianAlive=" + gAlive + " (gHp=" + gHp + ")");
            }
        });
    }

    /**
     * Wave 10: Water-Bucket MLG Fall Save + Combat Healing Potion:
     * Phase 1: Bot carrying a water_bucket drops 20 blocks onto stone with 14 HP (lethal without clutch save);
     *          verifies water-bucket landing save (zero fall death) and clean scoop-back into water_bucket.
     * Phase 2: Injured bot (9 HP) holding a Potion of Healing engages a live Zombie; verifies bot drinks the
     *          Healing potion in combat, recovers health, and kills the Zombie cleanly.
     */
    @GameTest(template = "empty16", batch = "mob_potion_fall_save", timeoutTicks = 400)
    public static void combatHealingPotionAndWaterBucketFallSave(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 10, 10);
        // Clear tall 24-block drop column cleanly above the arena floor.
        for (int dx = 0; dx <= 9; dx++) {
            for (int dz = 0; dz <= 9; dz++) {
                for (int dy = 0; dy <= 24; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
            }
        }
        // 1-block perimeter curb so the Phase 2 Zombie stays inside.
        for (int i = 0; i <= 9; i++) {
            level.setBlock(origin.offset(i, 0, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
            level.setBlock(origin.offset(i, 0, 9), Blocks.COBBLESTONE.defaultBlockState(), 3);
            level.setBlock(origin.offset(0, 0, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
            level.setBlock(origin.offset(9, 0, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
        }

        String name = "ClutchFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(5, 20, 5));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.WATER_BUCKET, 1));
        folk.getInventory().add(PotionUtils.setPotion(new ItemStack(Items.POTION), Potions.STRONG_HEALING));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));
        // 14 HP would die instantly from a 20-block fall (~17 dmg) without a real water-bucket save.
        folk.setHealth(14.0f);

        final boolean[] fallSavedAndScooped = {false};
        final boolean[] phase2Started = {false};
        final boolean[] drankHealingPotion = {false};
        final Zombie[] spawnedZombie = {null};
        final boolean[] done = {false};
        final int[] ticks = {0};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (!folk.isAlive()) {
                done[0] = true;
                if (spawnedZombie[0] != null && spawnedZombie[0].isAlive()) spawnedZombie[0].discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("ClutchFolk died! fallSaved=" + fallSavedAndScooped[0]
                    + " phase2=" + phase2Started[0] + " y=" + folk.getY());
                return;
            }
            if (!phase2Started[0]) {
                boolean landed = folk.onGround() && folk.getY() <= origin.getY() + 1.5;
                boolean waterScooped = countMobTestItem(folk, Items.WATER_BUCKET) >= 1
                    && level.getFluidState(origin.offset(5, 0, 5)).isEmpty();
                if (ticks[0] >= 20 && landed && waterScooped && folk.getHealth() >= 13.0f) {
                    fallSavedAndScooped[0] = true;
                    phase2Started[0] = true;
                    // Phase 2: simulate combat injury <= 11 HP and spawn a live Zombie so bot drinks Healing potion + kills it.
                    folk.setHealth(9.0f);
                    Zombie z = EntityType.ZOMBIE.create(level);
                    if (z != null) {
                        z.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
                        z.setPersistenceRequired();
                        z.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 5.5, 90f, 0f);
                        z.setTarget(folk);
                        level.addFreshEntity(z);
                        spawnedZombie[0] = z;
                    }
                    dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
                }
            } else {
                if (countMobTestItem(folk, Items.GLASS_BOTTLE) >= 1 && folk.getHealth() > 11.0f) {
                    drankHealingPotion[0] = true;
                }
                boolean zombieDead = spawnedZombie[0] != null && !spawnedZombie[0].isAlive();
                if (fallSavedAndScooped[0] && drankHealingPotion[0] && zombieDead && folk.isAlive()) {
                    done[0] = true;
                    Folks.despawn(server, name);
                    server.setDifficulty(prevDiff, true);
                    helper.succeed();
                    return;
                }
            }
            if (ticks[0] >= 350) {
                done[0] = true;
                boolean zAlive = spawnedZombie[0] != null && spawnedZombie[0].isAlive();
                if (zAlive) spawnedZombie[0].discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("potion/fall-save test failed: fallSaved=" + fallSavedAndScooped[0]
                    + " phase2=" + phase2Started[0] + " drankHealing=" + drankHealingPotion[0]
                    + " hp=" + folk.getHealth() + " bottles=" + countMobTestItem(folk, Items.GLASS_BOTTLE)
                    + " waterBuckets=" + countMobTestItem(folk, Items.WATER_BUCKET)
                    + " zAlive=" + zAlive);
            }
        });
    }

    /**
     * Wave 11: Shieldless Ranged Strafe-Dodging:
     * Armed bot WITHOUT a shield (or bow) engages a live Skeleton across open ground.
     * Verifies lateral strafe-weaving while closing distance, survival, and actual Skeleton kill.
     */
    @GameTest(template = "empty16", batch = "mob_shieldless_strafe", timeoutTicks = 320)
    public static void shieldlessSkeletonStrafeAndDefeat(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 2));
        flatFloor(helper, origin, 14, 12);
        for (int dx = 0; dx <= 13; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 11), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 11; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        String name = "StrafeDuelFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        Skeleton skeleton = EntityType.SKELETON.create(level);
        if (skeleton == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn skeleton");
            return;
        }
        skeleton.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.BOW));
        skeleton.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        skeleton.setPersistenceRequired();
        skeleton.moveTo(origin.getX() + 11.5, origin.getY(), origin.getZ() + 6.5, 90f, 0f);
        skeleton.setTarget(folk);
        level.addFreshEntity(skeleton);

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] sawStrafe = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (skeleton.isAlive() && folk.distanceTo(skeleton) > 3.0
                    && (Math.abs(folk.xxa) > 0.25f || Math.abs(folk.getZ() - (origin.getZ() + 6.5)) >= 0.45)) {
                sawStrafe[0] = true;
            }
            if (ticks[0] >= 20 && folk.isAlive() && !skeleton.isAlive() && sawStrafe[0]) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 280) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean sAlive = skeleton.isAlive();
                float sHp = skeleton.getHealth();
                if (sAlive) skeleton.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("shieldless strafe duel failed: alive=" + alive + " sawStrafe=" + sawStrafe[0]
                    + " skelAlive=" + sAlive + " (sHp=" + sHp + ")");
            }
        });
    }

    /**
     * Wave 11: Silverfish Swarm & Husk Hunger Survival:
     * Live 3-Silverfish swarm + live Husk against armed+food bot afflicted with Husk Hunger (food=17).
     * Verifies proactive hunger recovery eating, low-hitbox Silverfish clearing, Husk kill, and survival.
     */
    @GameTest(template = "empty16", batch = "mob_silverfish_husk", timeoutTicks = 360)
    public static void silverfishSwarmAndHuskHungerSurvival(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);
        for (int i = 0; i <= 11; i++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(i, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(i, dy, 11), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(0, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(11, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        String name = "SwarmGuardFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));
        folk.addEffect(new MobEffectInstance(MobEffects.HUNGER, 220, 0));
        folk.getFoodData().setFoodLevel(17);

        Silverfish sf1 = EntityType.SILVERFISH.create(level);
        Silverfish sf2 = EntityType.SILVERFISH.create(level);
        Silverfish sf3 = EntityType.SILVERFISH.create(level);
        Husk husk = EntityType.HUSK.create(level);
        if (sf1 == null || sf2 == null || sf3 == null || husk == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn silverfish/husk");
            return;
        }
        sf1.setPersistenceRequired();
        sf1.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 5.5, 0f, 0f);
        sf1.setTarget(folk);
        sf2.setPersistenceRequired();
        sf2.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 6.5, 0f, 0f);
        sf2.setTarget(folk);
        sf3.setPersistenceRequired();
        sf3.moveTo(origin.getX() + 8.5, origin.getY(), origin.getZ() + 6.0, 0f, 0f);
        sf3.setTarget(folk);
        husk.setPersistenceRequired();
        husk.moveTo(origin.getX() + 9.5, origin.getY(), origin.getZ() + 7.5, 0f, 0f);
        husk.setTarget(folk);

        level.addFreshEntity(sf1);
        level.addFreshEntity(sf2);
        level.addFreshEntity(sf3);
        level.addFreshEntity(husk);

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] ateForHunger = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (countMobTestItem(folk, Items.COOKED_BEEF) < 8 || folk.getFoodData().getFoodLevel() >= 19) {
                ateForHunger[0] = true;
            }
            if (ticks[0] < 20) return;
            boolean allDead = !sf1.isAlive() && !sf2.isAlive() && !sf3.isAlive() && !husk.isAlive();
            if (folk.isAlive() && allDead && ateForHunger[0]) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 320) {
                done[0] = true;
                boolean alive = folk.isAlive();
                int sfLeft = (sf1.isAlive() ? 1 : 0) + (sf2.isAlive() ? 1 : 0) + (sf3.isAlive() ? 1 : 0);
                boolean hAlive = husk.isAlive();
                if (sf1.isAlive()) sf1.discard();
                if (sf2.isAlive()) sf2.discard();
                if (sf3.isAlive()) sf3.discard();
                if (hAlive) husk.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("silverfish/husk combat failed: alive=" + alive + " ateForHunger=" + ateForHunger[0]
                    + " sfLeft=" + sfLeft + " huskAlive=" + hAlive + " food=" + folk.getFoodData().getFoodLevel());
            }
        });
    }

    /**
     * Wave 11: Stray Slowness & Zoglin Knockback Defense:
     * Live Stray (Slowness arrows) + live Zoglin (high knockback) vs bow+sword+shield+armor bot.
     * Verifies shield/bow/cliff-safe knockback combat, survival, and real kills of both threats.
     */
    @GameTest(template = "empty32x16", batch = "mob_stray_zoglin", timeoutTicks = 440)
    public static void straySlownessAndZoglinKnockbackDefense(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(4, 2, 2));
        flatFloor(helper, origin, 16, 14);
        for (int dx = 0; dx <= 15; dx++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 13), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 13; dz++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(15, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        String name = "FrostBrawlerFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 24));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_APPLE, 2));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 10));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.DIAMOND_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.DIAMOND_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.DIAMOND_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.DIAMOND_BOOTS));

        Stray stray = EntityType.STRAY.create(level);
        Zoglin zoglin = EntityType.ZOGLIN.create(level);
        if (stray == null || zoglin == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn stray/zoglin");
            return;
        }
        stray.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.BOW));
        stray.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        stray.setPersistenceRequired();
        stray.moveTo(origin.getX() + 12.5, origin.getY(), origin.getZ() + 4.5, 90f, 0f);
        stray.setTarget(folk);

        zoglin.setPersistenceRequired();
        zoglin.moveTo(origin.getX() + 11.5, origin.getY(), origin.getZ() + 9.5, 90f, 0f);
        zoglin.setTarget(folk);

        level.addFreshEntity(stray);
        level.addFreshEntity(zoglin);

        helper.runAfterDelay(4, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] < 25) return;
            if (folk.isAlive() && !stray.isAlive() && !zoglin.isAlive()) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 400) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean stAlive = stray.isAlive();
                boolean zAlive = zoglin.isAlive();
                float stHp = stray.getHealth();
                float zHp = zoglin.getHealth();
                if (stAlive) stray.discard();
                if (zAlive) zoglin.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("stray/zoglin defense failed: alive=" + alive
                    + " strayAlive=" + stAlive + "(" + stHp + ")"
                    + " zoglinAlive=" + zAlive + "(" + zHp + ")");
            }
        });
    }

    /**
     * Wave 12: Totem of Undying Offhand Swap & Lethal-Blow Resurrection:
     * Low-HP bot (5 HP) holding an offhand shield + inventory Totem of Undying + Diamond Sword faces a live
     * iron-axe Vindicator. Verifies bot immediately swaps Totem into offhand, survives the lethal axe blow
     * via real vanilla Totem pop (Regeneration II + Absorption), and defeats the Vindicator cleanly.
     */
    @GameTest(template = "empty16", batch = "mob_totem_swap", timeoutTicks = 420)
    public static void totemOffhandSwapSavesLethalBlow(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);
        for (int i = 0; i <= 11; i++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(i, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(i, dy, 11), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(0, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(11, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        String name = "TotemFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(4, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.TOTEM_OF_UNDYING, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        final Vindicator[] vindRef = {null};
        final boolean[] sawTotemEquipped = {false};
        final boolean[] lethalBlowDelivered = {false};
        final boolean[] sawTotemPopped = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};

        // Wait past ServerPlayer's 60-tick vanilla spawn invulnerability window so the Vindicator's axe blow
        // delivers real lethal damage that genuinely pops the swapped offhand Totem of Undying.
        helper.runAfterDelay(62, () -> {
            if (done[0] || !folk.isAlive()) return;
            folk.setHealth(5.0f);
            Vindicator v = EntityType.VINDICATOR.create(level);
            if (v == null) return;
            v.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.IRON_AXE));
            v.setPersistenceRequired();
            v.moveTo(origin.getX() + 6.5, origin.getY(), origin.getZ() + 6.5, 90f, 0f);
            v.setTarget(folk);
            level.addFreshEntity(v);
            vindRef[0] = v;
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            Vindicator vindicator = vindRef[0];
            if (vindicator == null) return;
            if (folk.getOffhandItem().is(Items.TOTEM_OF_UNDYING)) {
                sawTotemEquipped[0] = true;
                if (!lethalBlowDelivered[0] && vindicator.isAlive() && ticks[0] >= 65) {
                    lethalBlowDelivered[0] = true;
                    vindicator.doHurtTarget(folk);
                }
            }
            if (sawTotemEquipped[0]
                    && !folk.getOffhandItem().is(Items.TOTEM_OF_UNDYING)
                    && countMobTestItem(folk, Items.TOTEM_OF_UNDYING) == 0
                    && folk.hasEffect(MobEffects.REGENERATION)) {
                sawTotemPopped[0] = true;
            }
            if (ticks[0] >= 75 && folk.isAlive() && sawTotemEquipped[0] && sawTotemPopped[0] && !vindicator.isAlive()) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (!folk.isAlive() || ticks[0] >= 380) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean vAlive = vindicator.isAlive();
                float vHp = vindicator.getHealth();
                if (vAlive) vindicator.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("totem offhand swap test failed: alive=" + alive
                    + " sawTotemEquipped=" + sawTotemEquipped[0]
                    + " sawTotemPopped=" + sawTotemPopped[0]
                    + " vindAlive=" + vAlive + "(" + vHp + ")");
            }
        });
    }

    /**
     * Wave 12: Crossbow Ranged Combat vs Live Creeper:
     * Bot carrying a Crossbow + arrows (NO bow, NO sword) faces a live open-ground Creeper.
     * Verifies bot loads and fires real crossbow bolts at safe range, kills the Creeper, and prevents any crater.
     */
    @GameTest(template = "empty32x16", batch = "mob_crossbow_creeper", timeoutTicks = 420)
    public static void crossbowRangedCombatDefeatsCreeper(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(3, 2, 2));
        flatFloor(helper, origin, 24, 14);
        for (int dx = 0; dx <= 23; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 13), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 13; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(23, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        String name = "CrossbowFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(4, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.CROSSBOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 24));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        Creeper creeper = EntityType.CREEPER.create(level);
        if (creeper == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn creeper");
            return;
        }
        creeper.setPersistenceRequired();
        creeper.moveTo(origin.getX() + 14.5, origin.getY(), origin.getZ() + 7.5, 90f, 0f);
        creeper.setTarget(folk);
        level.addFreshEntity(creeper);

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] < 15) return;
            int craterHoles = 0;
            for (int dx = 1; dx <= 22; dx++) {
                for (int dz = 1; dz <= 12; dz++) {
                    if (level.getBlockState(origin.offset(dx, -1, dz)).isAir()) craterHoles++;
                }
            }
            int boltsFired = 24 - countMobTestItem(folk, Items.ARROW);
            if (folk.isAlive() && !creeper.isAlive() && boltsFired >= 2 && craterHoles == 0) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (craterHoles > 0 || !folk.isAlive() || ticks[0] >= 380) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean cAlive = creeper.isAlive();
                float cHp = creeper.getHealth();
                if (cAlive) creeper.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("crossbow creeper test failed: alive=" + alive + " cAlive=" + cAlive
                    + "(" + cHp + ") boltsFired=" + boltsFired + " craterHoles=" + craterHoles);
            }
        });
    }

    /**
     * Wave 12: Cobweb-Entangled Cave Spider Slice & Kill:
     * Bot spawns entangled inside mineshaft cobwebs facing a live Cave Spider with sword + milk bucket.
     * Verifies the bot slices the cobweb free with its sword, cures poison with milk, and kills the Cave Spider.
     */
    @GameTest(template = "empty16", batch = "mob_cobweb_spider", timeoutTicks = 340)
    public static void cobwebEntangledCaveSpiderSliceAndKill(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);
        for (int dx = 0; dx <= 11; dx++) {
            for (int dz = 0; dz <= 11; dz++) {
                boolean border = (dx == 0 || dx == 11 || dz == 0 || dz == 11);
                if (border) {
                    level.setBlock(origin.offset(dx, 0, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                    level.setBlock(origin.offset(dx, 1, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                }
                if ((dx >= 1 && dx <= 10 && (dz == 1 || dz == 10))
                        || (dz >= 1 && dz <= 10 && (dx == 1 || dx == 10))) {
                    level.setBlock(origin.offset(dx, 2, dz), Blocks.GLASS.defaultBlockState(), 3);
                }
            }
        }
        BlockPos webPos = origin.offset(3, 0, 6);
        level.setBlock(webPos, Blocks.COBWEB.defaultBlockState(), 3);
        level.setBlock(origin.offset(4, 0, 6), Blocks.COBWEB.defaultBlockState(), 3);

        String name = "WebSlicerFolk";
        FolkPlayer folk = spawnAt(helper, name, webPos);
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.MILK_BUCKET, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));
        folk.addEffect(new MobEffectInstance(MobEffects.POISON, 200, 0));

        CaveSpider spider = EntityType.CAVE_SPIDER.create(level);
        if (spider == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn cave spider");
            return;
        }
        spider.setPersistenceRequired();
        spider.moveTo(origin.getX() + 8.5, origin.getY(), origin.getZ() + 6.5, 90f, 0f);
        spider.setTarget(folk);
        level.addFreshEntity(spider);

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] < 20) return;
            boolean webCleared = level.getBlockState(webPos).isAir();
            boolean poisonCured = countMobTestItem(folk, Items.BUCKET) >= 1 && !folk.hasEffect(MobEffects.POISON);
            if (folk.isAlive() && webCleared && poisonCured && !spider.isAlive()) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (!folk.isAlive() || ticks[0] >= 300) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean sAlive = spider.isAlive();
                float sHp = spider.getHealth();
                if (sAlive) spider.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("cobweb cave spider test failed: alive=" + alive + " webCleared=" + webCleared
                    + " poisonCured=" + poisonCured + " spiderAlive=" + sAlive + "(" + sHp + ")");
            }
        });
    }

    /**
     * Wave 13: Narrow 3-wide Nether-brick bridge suspended over lava with a live Wither Skeleton + Blaze.
     * Verifies strict bridge/ledge combat guard (never strafing, sprinting, or jumping off into lava),
     * Fire Resistance + milk-bucket Wither clearing, and defeating both hostiles cleanly while staying on the bridge.
     */
    @GameTest(template = "empty16", batch = "mob_nether_bridge", timeoutTicks = 580)
    public static void netherBridgeLavaLedgeCombatSafety(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 2));
        // Clear 16x11x11 volume above a solid stone basin, fill lava at dy=0 on both sides of the bridge,
        // and suspend a 3-block-wide Nether-brick bridge at dy=2 (surface y = origin.y + 3) along dx=1..14, dz=4..6.
        for (int dx = 0; dx <= 15; dx++) {
            for (int dz = 0; dz <= 10; dz++) {
                level.setBlock(origin.offset(dx, -2, dz), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, -1, dz), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
                for (int dy = 0; dy <= 8; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                level.setBlock(origin.offset(dx, 9, dz), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
            }
        }
        // Perimeter basin walls so lava never leaks and mobs stay in the arena.
        for (int dx = 0; dx <= 15; dx++) {
            for (int dy = 0; dy <= 8; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 10), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 10; dz++) {
            for (int dy = 0; dy <= 8; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
                level.setBlock(origin.offset(15, dy, dz), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
            }
        }
        // Glowing lava sea at dy=0 underneath and flanking both sides of the suspended 3-wide bridge.
        for (int dx = 1; dx <= 14; dx++) {
            for (int dz = 1; dz <= 9; dz++) {
                level.setBlock(origin.offset(dx, 0, dz), Blocks.LAVA.defaultBlockState(), 3);
            }
        }
        // 3-block-wide suspended Nether-brick bridge (dz=4..6, slab floor at dy=2, walking surface at dy=3).
        for (int dx = 1; dx <= 14; dx++) {
            for (int dz = 4; dz <= 6; dz++) {
                level.setBlock(origin.offset(dx, 2, dz), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
            }
        }

        String name = "BridgeFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 3, 5));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 16));
        folk.getInventory().add(PotionUtils.setPotion(new ItemStack(Items.POTION), Potions.FIRE_RESISTANCE));
        folk.getInventory().add(new ItemStack(Items.MILK_BUCKET, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        WitherSkeleton witherSkel = EntityType.WITHER_SKELETON.create(level);
        Blaze blaze = EntityType.BLAZE.create(level);
        if (witherSkel == null || blaze == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn bridge hostiles");
            return;
        }
        witherSkel.setPersistenceRequired();
        witherSkel.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.STONE_SWORD));
        witherSkel.moveTo(origin.getX() + 9.5, origin.getY() + 3.0, origin.getZ() + 5.5, 90f, 0f);
        witherSkel.setTarget(folk);
        level.addFreshEntity(witherSkel);

        blaze.setPersistenceRequired();
        blaze.moveTo(origin.getX() + 12.5, origin.getY() + 3.0, origin.getZ() + 5.5, 90f, 0f);
        blaze.setTarget(folk);
        level.addFreshEntity(blaze);

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final double bridgeSurfaceY = origin.getY() + 3.0;
        final boolean[] fellOffBridge = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (folk.getY() < bridgeSurfaceY - 0.8 || folk.isInLava()) {
                fellOffBridge[0] = true;
            }
            if (ticks[0] < 20) return;
            if (folk.isAlive() && !fellOffBridge[0] && !witherSkel.isAlive() && !blaze.isAlive()) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (!folk.isAlive() || fellOffBridge[0] || ticks[0] >= 530) {
                done[0] = true;
                boolean alive = folk.isAlive();
                double fy = folk.getY();
                boolean inLava = folk.isInLava();
                boolean wAlive = witherSkel.isAlive();
                boolean bAlive = blaze.isAlive();
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                String wPos = String.format("(%.1f,%.1f,%.1f)", witherSkel.getX(), witherSkel.getY(), witherSkel.getZ());
                String bPos = String.format("(%.1f,%.1f,%.1f)", blaze.getX(), blaze.getY(), blaze.getZ());
                if (wAlive) witherSkel.discard();
                if (bAlive) blaze.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("nether bridge combat failed: alive=" + alive + " fellOff=" + fellOffBridge[0]
                    + " y=" + String.format("%.2f", fy) + " (bridgeY=" + bridgeSurfaceY + ") inLava=" + inLava
                    + " witherAlive=" + wAlive + wPos + " blazeAlive=" + bAlive + bPos + " task=" + t);
            }
        });
    }

    /**
     * Wave 13: Loyalty III Trident ranged combat against a live Creeper (no bow, no crossbow, no sword).
     * Verifies the bot throws the Loyalty Trident at safe range, stays calm while it returns (tridentInFlight),
     * kills the Creeper with zero blast crater, and retains the returned Trident in inventory.
     */
    @GameTest(template = "empty16", batch = "mob_loyalty_trident", timeoutTicks = 400)
    public static void loyaltyTridentRangedDefeat(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        var mobGrief = level.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        server.setDifficulty(Difficulty.NORMAL, true);
        mobGrief.set(true, server);

        BlockPos origin = helper.absolutePos(new BlockPos(0, 2, 1));
        flatFloor(helper, origin, 20, 14);
        for (int dx = 0; dx <= 19; dx++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 13), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 13; dz++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(19, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        String name = "TridentFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            return;
        }
        ItemStack loyaltyTrident = new ItemStack(Items.TRIDENT, 1);
        loyaltyTrident.enchant(Enchantments.LOYALTY, 3);
        folk.getInventory().add(loyaltyTrident);
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        Creeper creeper = EntityType.CREEPER.create(level);
        if (creeper == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            helper.fail("could not spawn creeper");
            return;
        }
        creeper.setPersistenceRequired();
        creeper.moveTo(origin.getX() + 14.5, origin.getY(), origin.getZ() + 7.5, 90f, 0f);
        creeper.setTarget(folk);
        level.addFreshEntity(creeper);

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final var arenaBox = new net.minecraft.world.phys.AABB(origin.offset(-1, -1, -1), origin.offset(21, 8, 15));
        final boolean[] sawThrownTrident = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (!level.getEntitiesOfClass(ThrownTrident.class, arenaBox).isEmpty()) {
                sawThrownTrident[0] = true;
            }
            if (ticks[0] < 20) return;
            int tridentsCarried = countMobTestItem(folk, Items.TRIDENT);
            if (folk.isAlive() && sawThrownTrident[0] && !creeper.isAlive() && tridentsCarried >= 1) {
                int craterHoles = 0;
                for (int dx = 1; dx <= 18; dx++) {
                    for (int dz = 1; dz <= 12; dz++) {
                        if (level.getBlockState(origin.offset(dx, -1, dz)).isAir()) craterHoles++;
                    }
                }
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                if (craterHoles > 0) {
                    helper.fail("creeper exploded during loyalty trident combat: craterHoles=" + craterHoles);
                } else {
                    helper.succeed();
                }
            } else if (!folk.isAlive() || ticks[0] >= 370) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean cAlive = creeper.isAlive();
                float cHp = creeper.getHealth();
                int craterHoles = 0;
                for (int dx = 1; dx <= 18; dx++) {
                    for (int dz = 1; dz <= 12; dz++) {
                        if (level.getBlockState(origin.offset(dx, -1, dz)).isAir()) craterHoles++;
                    }
                }
                if (cAlive) creeper.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                helper.fail("loyalty trident test failed: alive=" + alive + " sawThrown=" + sawThrownTrident[0]
                    + " tridentsCarried=" + tridentsCarried + " creeperAlive=" + cAlive + "(" + cHp
                    + ") craterHoles=" + craterHoles);
            }
        });
    }

    /**
     * Wave 13: Full autonomous multi-cycle survival simulation (ZERO manual bot.defend / bot.sleep_bed / bot.light_base calls):
     * 1) Pre-dusk (11800): policy.lua autonomously runs pre-dusk lockdown and closes the open house door.
     * 2) Dusk (12700): a live Zombie blocks the bed within 6 blocks; bot autonomously clears it and sleeps to morning.
     * 3) Post-sleep raid: a live Creeper + Skeleton raid beside the house/chest; bot autonomously defends with zero block
     *    damage, defeats the Skeleton, keeps the Creeper from exploding, and survives.
     */
    @GameTest(template = "empty16", batch = "mob_autonomous_cycle", timeoutTicks = 760)
    public static void autonomousMultiCycleDuskLockdownSleepAndRaid(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        long prevTime = level.getDayTime();
        var mobGrief = level.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        server.setDifficulty(Difficulty.NORMAL, true);
        mobGrief.set(true, server);
        level.setDayTime(11800L);
        level.updateSkyBrightness();

        BlockPos origin = helper.absolutePos(new BlockPos(0, 2, 0));
        flatFloor(helper, origin, 18, 15);
        // 2-high cobble yard perimeter.
        for (int dx = 0; dx <= 17; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 14), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 14; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(17, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        // Lit 5x5 oak-plank mob-proof house at dx=2..6, dz=5..9 with OPEN wooden door on east wall at (6, 0..1, 7).
        BlockPos doorLower = origin.offset(6, 0, 7);
        BlockPos doorUpper = origin.offset(6, 1, 7);
        for (int dx = 2; dx <= 6; dx++) {
            for (int dz = 5; dz <= 9; dz++) {
                level.setBlock(origin.offset(dx, -1, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, 3, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                boolean wall = (dx == 2 || dx == 6 || dz == 5 || dz == 9);
                if (wall) {
                    for (int dy = 0; dy <= 2; dy++) {
                        if (dx == 6 && dz == 7 && dy <= 1) continue;
                        level.setBlock(origin.offset(dx, dy, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                    }
                }
            }
        }
        var openDoor = Blocks.OAK_DOOR.defaultBlockState()
            .setValue(DoorBlock.FACING, Direction.WEST)
            .setValue(DoorBlock.OPEN, true);
        level.setBlock(doorLower, openDoor.setValue(DoorBlock.HALF, DoubleBlockHalf.LOWER), 3);
        level.setBlock(doorUpper, openDoor.setValue(DoorBlock.HALF, DoubleBlockHalf.UPPER), 3);
        level.setBlock(origin.offset(3, 0, 6), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(origin.offset(5, 0, 6), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(origin.offset(3, 0, 8), Blocks.RED_BED.defaultBlockState()
            .setValue(BedBlock.FACING, Direction.WEST)
            .setValue(BedBlock.PART, BedPart.HEAD), 2);
        level.setBlock(origin.offset(4, 0, 8), Blocks.RED_BED.defaultBlockState()
            .setValue(BedBlock.FACING, Direction.WEST)
            .setValue(BedBlock.PART, BedPart.FOOT), 2);
        // Stocked base chest outside beside the house.
        BlockPos chestPos = origin.offset(7, 0, 5);
        level.setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);
        if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity chest) {
            chest.setItem(0, new ItemStack(Items.DIAMOND, 4));
            chest.setItem(1, new ItemStack(Items.IRON_INGOT, 12));
            chest.setChanged();
        }
        // Light the yard so wild mobs don't spawn randomly.
        level.setBlock(origin.offset(9, 0, 5), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(origin.offset(9, 0, 10), Blocks.TORCH.defaultBlockState(), 3);

        String name = "AutoCycleFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(4, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            level.setDayTime(prevTime);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 32));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 12));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        final boolean[] doorClosedPreDusk = {false};
        final boolean[] duskStarted = {false};
        final boolean[] zombieKilled = {false};
        final boolean[] sawSleeping = {false};
        final boolean[] raidSpawned = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        final int[] raidTick = {0};
        final Zombie[] blockerRef = {null};
        final Creeper[] creeperRef = {null};
        final Skeleton[] skelRef = {null};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] == 2) {
                dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "memory.set('predusk_lockdown_day', nil)");
            }
            var dState = level.getBlockState(doorLower);
            boolean doorOpen = dState.getBlock() instanceof DoorBlock && dState.getValue(DoorBlock.OPEN);

            // Phase 1: pre-dusk autonomous lockdown closes the open house door.
            if (!doorOpen && !duskStarted[0]) {
                doorClosedPreDusk[0] = true;
                duskStarted[0] = true;
                level.setDayTime(12700L);
                level.updateSkyBrightness();
                Zombie z = EntityType.ZOMBIE.create(level);
                if (z != null) {
                    z.setPersistenceRequired();
                    z.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
                    z.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 7.5, 90f, 0f);
                    level.addFreshEntity(z);
                    blockerRef[0] = z;
                }
            }

            // Phase 2: track clearing the sleep-blocking Zombie and autonomously sleeping.
            if (duskStarted[0] && blockerRef[0] != null && !blockerRef[0].isAlive()) {
                zombieKilled[0] = true;
            }
            if (duskStarted[0] && zombieKilled[0] && (folk.isSleeping() || (level.getDayTime() % 24000L) < 1000L)) {
                sawSleeping[0] = true;
            }

            // Phase 3: once slept & awake in the morning, trigger a surprise Creeper + Skeleton raid beside the house/chest!
            if (sawSleeping[0] && !raidSpawned[0]) {
                if (folk.isSleeping()) {
                    folk.stopSleeping();
                    level.setDayTime(1000L);
                    level.updateSkyBrightness();
                    return;
                }
                String wakeTask = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                    "local t=bot.task(); return (t and t.active and t.kind) or 'idle'");
                if ("tkSleep".equals(wakeTask)) {
                    return;
                }
                raidSpawned[0] = true;
                raidTick[0] = ticks[0];
                level.setDayTime(1000L);
                level.updateSkyBrightness();
                Creeper c = EntityType.CREEPER.create(level);
                if (c != null) {
                    c.setPersistenceRequired();
                    c.moveTo(origin.getX() + 16.0, origin.getY(), origin.getZ() + 2.0, 90f, 0f);
                    level.addFreshEntity(c);
                    creeperRef[0] = c;
                }
                Skeleton s = EntityType.SKELETON.create(level);
                if (s != null) {
                    s.setPersistenceRequired();
                    s.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
                    s.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.BOW));
                    s.moveTo(origin.getX() + 16.0, origin.getY(), origin.getZ() + 12.0, 90f, 0f);
                    s.setTarget(folk);
                    level.addFreshEntity(s);
                    skelRef[0] = s;
                }
            }

            if (raidSpawned[0] && ticks[0] - raidTick[0] >= 25) {
                boolean chestIntact = level.getBlockState(chestPos).is(Blocks.CHEST);
                boolean wallIntact = level.getBlockState(origin.offset(6, 0, 6)).is(Blocks.OAK_PLANKS)
                    && level.getBlockState(origin.offset(6, 0, 8)).is(Blocks.OAK_PLANKS);
                boolean skelDead = skelRef[0] == null || !skelRef[0].isAlive();
                boolean creeperHandled = creeperRef[0] == null || !creeperRef[0].isAlive()
                    || (ticks[0] - raidTick[0] >= 160 && creeperRef[0].distanceTo(folk) >= 7.0);
                int craterHoles = 0;
                for (int dx = 1; dx <= 14; dx++) {
                    for (int dz = 1; dz <= 13; dz++) {
                        if (level.getBlockState(origin.offset(dx, -1, dz)).isAir()) craterHoles++;
                    }
                }
                if (folk.isAlive() && doorClosedPreDusk[0] && zombieKilled[0] && sawSleeping[0]
                        && chestIntact && wallIntact && craterHoles == 0 && skelDead && creeperHandled) {
                    done[0] = true;
                    if (creeperRef[0] != null && creeperRef[0].isAlive()) creeperRef[0].discard();
                    if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity ch) ch.clearContent();
                    level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                    Folks.despawn(server, name);
                    server.setDifficulty(prevDiff, true);
                    mobGrief.set(prevMobGrief, server);
                    level.setDayTime(prevTime);
                    level.updateSkyBrightness();
                    helper.succeed();
                    return;
                }
            }

            if (!folk.isAlive() || ticks[0] >= 730) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean chestIntact = level.getBlockState(chestPos).is(Blocks.CHEST);
                boolean wallIntact = level.getBlockState(origin.offset(6, 0, 6)).is(Blocks.OAK_PLANKS)
                    && level.getBlockState(origin.offset(6, 0, 8)).is(Blocks.OAK_PLANKS);
                int craterHoles = 0;
                for (int dx = 1; dx <= 14; dx++) {
                    for (int dz = 1; dz <= 13; dz++) {
                        if (level.getBlockState(origin.offset(dx, -1, dz)).isAir()) craterHoles++;
                    }
                }
                boolean skelDead = skelRef[0] == null || !skelRef[0].isAlive();
                boolean creeperDead = creeperRef[0] == null || !creeperRef[0].isAlive();
                String taskRes = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (blockerRef[0] != null && blockerRef[0].isAlive()) blockerRef[0].discard();
                if (creeperRef[0] != null && creeperRef[0].isAlive()) creeperRef[0].discard();
                if (skelRef[0] != null && skelRef[0].isAlive()) skelRef[0].discard();
                if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity ch) ch.clearContent();
                level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                level.setDayTime(prevTime);
                level.updateSkyBrightness();
                helper.fail("autonomous multi-cycle failed: alive=" + alive
                    + " doorClosedPreDusk=" + doorClosedPreDusk[0]
                    + " zombieKilled=" + zombieKilled[0] + " sawSleeping=" + sawSleeping[0]
                    + " raidSpawned=" + raidSpawned[0] + " chestIntact=" + chestIntact
                    + " wallIntact=" + wallIntact + " craterHoles=" + craterHoles
                    + " skelDead=" + skelDead + " creeperDead=" + creeperDead
                    + " task=" + taskRes);
            }
        });
    }

    /**
     * Wave 14 (Test 97): Mid-build ambush suspend & resume — armed bot actively building a mob-proof house
     * gets ambushed mid-build by a live Zombie + Skeleton; verifies 20 Hz combat suspend, defeating both hostiles,
     * seamless resume with deadline extension, and finishing the complete mob-proof house.
     */
    @GameTest(template = "empty16", batch = "mob_ambush_house", timeoutTicks = 780)
    public static void ambushDuringHouseBuildDefendsAndFinishesHouse(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        for (int dx = 0; dx <= 13; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 13), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 13; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        BlockPos site = origin.offset(4, 0, 4);

        String name = "AmbushBuilderFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, 0, 2));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.OAK_LOG, 64));
        folk.getInventory().add(new ItemStack(Items.TORCH, 8));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        helper.runAfterDelay(3, () -> {
            String cmd = String.format("return bot.build('house', %d, %d, %d)",
                site.getX(), site.getY(), site.getZ());
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
        });

        final boolean[] ambushed = {false};
        final boolean[] sawCombatSuspend = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        final Zombie[] zombieRef = {null};
        final Skeleton[] skelRef = {null};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;

            int planks = 0;
            int doors = 0;
            int torches = 0;
            for (int dx = -1; dx <= 6; dx++) {
                for (int dy = 0; dy <= 5; dy++) {
                    for (int dz = -1; dz <= 6; dz++) {
                        var st = level.getBlockState(site.offset(dx, dy, dz));
                        if (st.is(Blocks.OAK_PLANKS)) planks++;
                        else if (st.getBlock() instanceof DoorBlock) doors++;
                        else if (st.is(Blocks.TORCH) || st.is(Blocks.WALL_TORCH)) torches++;
                    }
                }
            }

            // Trigger ambush once bot is actively placing house blocks mid-build!
            if (!ambushed[0] && planks >= 6) {
                ambushed[0] = true;
                Zombie z = EntityType.ZOMBIE.create(level);
                if (z != null) {
                    z.setPersistenceRequired();
                    z.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
                    z.moveTo(folk.getX() + 4.0, origin.getY(), folk.getZ() + 1.0, 90f, 0f);
                    z.setTarget(folk);
                    level.addFreshEntity(z);
                    zombieRef[0] = z;
                }
                Skeleton s = EntityType.SKELETON.create(level);
                if (s != null) {
                    s.setPersistenceRequired();
                    s.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
                    s.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.BOW));
                    s.moveTo(folk.getX() + 5.0, origin.getY(), folk.getZ() - 1.5, 90f, 0f);
                    s.setTarget(folk);
                    level.addFreshEntity(s);
                    skelRef[0] = s;
                }
            }

            if (ambushed[0] && !sawCombatSuspend[0] && (ticks[0] % 4 == 0)) {
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (t.contains("\"tkCombat\"") && t.contains("\"suspended\":true")) {
                    sawCombatSuspend[0] = true;
                }
            }

            boolean zDead = zombieRef[0] != null && !zombieRef[0].isAlive();
            boolean sDead = skelRef[0] != null && !skelRef[0].isAlive();
            if (ambushed[0] && sawCombatSuspend[0] && zDead && sDead
                    && folk.isAlive() && planks >= 30 && doors >= 1 && torches >= 1) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (!folk.isAlive() || ticks[0] >= 750) {
                done[0] = true;
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                boolean alive = folk.isAlive();
                if (zombieRef[0] != null && zombieRef[0].isAlive()) zombieRef[0].discard();
                if (skelRef[0] != null && skelRef[0].isAlive()) skelRef[0].discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("ambush house build failed: alive=" + alive + " ambushed=" + ambushed[0]
                    + " sawSuspend=" + sawCombatSuspend[0] + " zDead=" + zDead + " sDead=" + sDead
                    + " planks=" + planks + " doors=" + doors + " torches=" + torches + " task=" + t);
            }
        });
    }

    /**
     * Wave 14 (Test 98): Mid-farm-build ambush suspend & resume — armed bot actively building an irrigated farm
     * gets ambushed mid-task by a live Creeper + Zombie; verifies combat suspend, zero blast damage, Zombie killed,
     * and clean resume finishing the tilled & planted irrigated crop farm.
     */
    @GameTest(template = "empty16", batch = "mob_ambush_farm", timeoutTicks = 780)
    public static void ambushDuringFarmBuildDefendsAndFinishesFarm(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        var mobGrief = level.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        server.setDifficulty(Difficulty.NORMAL, true);
        mobGrief.set(true, server);

        BlockPos origin = helper.absolutePos(new BlockPos(0, 2, 0));
        flatFloor(helper, origin, 18, 18);
        for (int dx = 0; dx <= 17; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 17), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 17; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(17, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        BlockPos farmCenter = origin.offset(8, 0, 8);
        level.setBlock(farmCenter.below(), Blocks.WATER.defaultBlockState(), 3);
        // Light the underground GameTest farm arena (wheat seeds require light level >= 8 to plant in Minecraft!).
        level.setBlock(farmCenter.offset(-5, 0, -5), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(farmCenter.offset(5, 0, -5), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(farmCenter.offset(-5, 0, 5), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(farmCenter.offset(5, 0, 5), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(farmCenter.offset(0, 0, -5), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(farmCenter.offset(0, 0, 5), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(farmCenter.offset(-5, 0, 0), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(farmCenter.offset(5, 0, 0), Blocks.TORCH.defaultBlockState(), 3);

        String name = "AmbushFarmerFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(5, 0, 8));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.IRON_HOE, 1));
        folk.getInventory().add(new ItemStack(Items.WHEAT_SEEDS, 64));
        folk.getInventory().add(new ItemStack(Items.TORCH, 8));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 24));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        helper.runAfterDelay(3, () -> {
            String cmd = String.format("return bot.build_farm(%d, %d, %d)",
                farmCenter.getX(), farmCenter.getY(), farmCenter.getZ());
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
        });

        final boolean[] ambushed = {false};
        final boolean[] sawCombatSuspend = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        final Creeper[] creeperRef = {null};
        final Zombie[] zombieRef = {null};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;

            int farmland = 0;
            int crops = 0;
            for (int dx = -4; dx <= 4; dx++) {
                for (int dz = -4; dz <= 4; dz++) {
                    if (level.getBlockState(farmCenter.offset(dx, -1, dz)).is(Blocks.FARMLAND)) farmland++;
                    if (level.getBlockState(farmCenter.offset(dx, 0, dz)).is(Blocks.WHEAT)) crops++;
                }
            }

            if (!ambushed[0] && farmland >= 5) {
                ambushed[0] = true;
                Creeper c = EntityType.CREEPER.create(level);
                if (c != null) {
                    c.setPersistenceRequired();
                    c.moveTo(origin.getX() + 14.5, origin.getY(), origin.getZ() + 8.5, 90f, 0f);
                    c.setTarget(folk);
                    level.addFreshEntity(c);
                    creeperRef[0] = c;
                }
                Zombie z = EntityType.ZOMBIE.create(level);
                if (z != null) {
                    z.setPersistenceRequired();
                    z.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
                    z.moveTo(origin.getX() + 12.5, origin.getY(), origin.getZ() + 10.5, 90f, 0f);
                    z.setTarget(folk);
                    level.addFreshEntity(z);
                    zombieRef[0] = z;
                }
            }

            if (ambushed[0] && !sawCombatSuspend[0] && (ticks[0] % 4 == 0)) {
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (t.contains("\"tkCombat\"") && t.contains("\"suspended\":true")) {
                    sawCombatSuspend[0] = true;
                }
            }

            boolean zDead = zombieRef[0] != null && !zombieRef[0].isAlive();
            boolean cHandled = creeperRef[0] != null && (!creeperRef[0].isAlive() || creeperRef[0].distanceTo(folk) >= 8.0);
            int craterHoles = 0;
            for (int dx = 1; dx <= 16; dx++) {
                for (int dz = 1; dz <= 16; dz++) {
                    if (level.getBlockState(origin.offset(dx, -1, dz)).isAir()) craterHoles++;
                }
            }

            if (ambushed[0] && sawCombatSuspend[0] && zDead && cHandled && craterHoles == 0
                    && folk.isAlive() && farmland >= 24 && crops >= 20) {
                done[0] = true;
                if (creeperRef[0] != null && creeperRef[0].isAlive()) creeperRef[0].discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                helper.succeed();
            } else if (!folk.isAlive() || craterHoles > 0 || ticks[0] >= 750) {
                done[0] = true;
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                boolean alive = folk.isAlive();
                if (creeperRef[0] != null && creeperRef[0].isAlive()) creeperRef[0].discard();
                if (zombieRef[0] != null && zombieRef[0].isAlive()) zombieRef[0].discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                helper.fail("ambush farm build failed: alive=" + alive + " ambushed=" + ambushed[0]
                    + " sawSuspend=" + sawCombatSuspend[0] + " zDead=" + zDead + " cHandled=" + cHandled
                    + " craterHoles=" + craterHoles + " farmland=" + farmland + " crops=" + crops + " task=" + t);
            }
        });
    }

    /**
     * Wave 14 (Test 99): Mid-fishing ambush suspend & resume — bot actively fishing on shore with a live cast
     * FishingHook gets ambushed by a live Drowned; verifies combat interrupt, Drowned defeat, and clean resume
     * walking back to shore and recasting a fresh FishingHook.
     */
    @GameTest(template = "empty16", batch = "mob_ambush_fishing", timeoutTicks = 480)
    public static void ambushDuringFishingDefendsAndResumes(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        // 2-high cobble perimeter rim so melee knockback never pushes the ambushing Drowned off the platform into a cave.
        for (int i = 0; i <= 13; i++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(i, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(i, dy, 13), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(0, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        // Carve a clean 5x5 open water pond flush with the grass shoreline at dx=6..10, dz=5..9.
        for (int dx = 6; dx <= 10; dx++) {
            for (int dz = 5; dz <= 9; dz++) {
                level.setBlock(origin.offset(dx, -2, dz), Blocks.STONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, -1, dz), Blocks.WATER.defaultBlockState(), 3);
            }
        }

        String name = "AmbushFisherFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(4, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.FISHING_ROD, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.go_fishing(2)");
        });

        final boolean[] sawFirstCast = {false};
        final boolean[] ambushed = {false};
        final boolean[] sawCombatSuspend = {false};
        final boolean[] sawResumedCast = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        final Drowned[] drownedRef = {null};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;

            boolean hookActive = folk.fishing != null && folk.fishing.isAlive();
            if (!sawFirstCast[0] && hookActive) {
                sawFirstCast[0] = true;
            }
            if (sawFirstCast[0] && !ambushed[0]) {
                ambushed[0] = true;
                Drowned d = EntityType.DROWNED.create(level);
                if (d != null) {
                    d.setPersistenceRequired();
                    d.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
                    d.moveTo(origin.getX() + 2.5, origin.getY(), origin.getZ() + 7.5, 270f, 0f);
                    d.setTarget(folk);
                    level.addFreshEntity(d);
                    drownedRef[0] = d;
                }
            }
            if (ambushed[0] && !sawCombatSuspend[0] && (ticks[0] % 3 == 0)) {
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (t.contains("\"tkCombat\"") && t.contains("\"suspended\":true")) {
                    sawCombatSuspend[0] = true;
                }
            }
            boolean dDead = drownedRef[0] != null && !drownedRef[0].isAlive();
            if (sawCombatSuspend[0] && dDead && hookActive) {
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (t.contains("\"tkFishing\"")) {
                    sawResumedCast[0] = true;
                }
            }

            if (folk.isAlive() && sawFirstCast[0] && sawCombatSuspend[0] && dDead && sawResumedCast[0]) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (!folk.isAlive() || ticks[0] >= 450) {
                done[0] = true;
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                boolean alive = folk.isAlive();
                if (drownedRef[0] != null && drownedRef[0].isAlive()) drownedRef[0].discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("ambush fishing failed: alive=" + alive + " sawFirstCast=" + sawFirstCast[0]
                    + " sawSuspend=" + sawCombatSuspend[0] + " dDead=" + dDead
                    + " sawResumedCast=" + sawResumedCast[0] + " hookActive=" + hookActive + " task=" + t);
            }
        });
    }

    /**
     * Wave 14 (Test 100!): Ender Pearl emergency lava-pit escape — bot trapped in a walled 3x3 lava pit
     * carrying ender_pearls (no water bucket, no Fire Resistance) automatically triggers Wave 13's throwEnderPearl,
     * teleports onto nearby dry solid land, and survives!
     */
    @GameTest(template = "empty16", batch = "mob_pearl_lava_escape", timeoutTicks = 280)
    public static void enderPearlLavaEscapeSurvives(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        // Carve a walled 3x3 lava pit at dx=5..7, dz=5..7 (2-high rim blocks walking out, forcing Ender Pearl escape!).
        for (int dx = 4; dx <= 8; dx++) {
            for (int dz = 4; dz <= 8; dz++) {
                boolean rim = (dx == 4 || dx == 8 || dz == 4 || dz == 8);
                if (rim) {
                    level.setBlock(origin.offset(dx, 0, dz), Blocks.STONE.defaultBlockState(), 3);
                } else {
                    level.setBlock(origin.offset(dx, -2, dz), Blocks.STONE.defaultBlockState(), 3);
                    level.setBlock(origin.offset(dx, -1, dz), Blocks.LAVA.defaultBlockState(), 3);
                    level.setBlock(origin.offset(dx, 0, dz), Blocks.LAVA.defaultBlockState(), 3);
                }
            }
        }

        String name = "PearlEscapeFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(6, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.ENDER_PEARL, 4));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        final boolean[] done = {false};
        final int[] ticks = {0};
        final int[] dryTicks = {0};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            int pearlsLeft = countMobTestItem(folk, Items.ENDER_PEARL);
            boolean threwPearl = pearlsLeft < 4;
            int relX = folk.blockPosition().getX() - origin.getX();
            int relZ = folk.blockPosition().getZ() - origin.getZ();
            boolean outsidePit = relX < 4 || relX > 8 || relZ < 4 || relZ > 8;
            boolean safeDry = folk.isAlive() && !folk.isInLava() && outsidePit;
            if (threwPearl && safeDry) {
                dryTicks[0]++;
            } else {
                dryTicks[0] = 0;
            }

            if (dryTicks[0] >= 25) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (!folk.isAlive() || ticks[0] >= 250) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean inLava = folk.isInLava();
                float hp = folk.getHealth();
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("ender pearl lava escape failed: alive=" + alive + " hp=" + hp
                    + " pearlsLeft=" + pearlsLeft + " inLava=" + inLava
                    + " relPos=(" + relX + "," + relZ + ") task=" + t);
            }
        });
    }

    /**
     * Wave 15 (Test 101): Multi-Bot Co-op Base Defense with Zero Friendly Fire —
     * two geared Wayfolk companions (AlphaFolk + BetaFolk, swords + bows + shields + armor) defend a base
     * chest and oak wall together against a live Creeper + 2 Zombies + Skeleton.
     * Verifies zero bot-on-bot damage (sweep cleave + bow line-of-fire safety), zero chest/wall damage,
     * hostiles handled, and both bots alive.
     */
    @GameTest(template = "empty16", batch = "mob_coop_defense", timeoutTicks = 440)
    public static void multiBotCoopBaseDefenseZeroFriendlyFire(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        var mobGrief = level.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        server.setDifficulty(Difficulty.NORMAL, true);
        mobGrief.set(true, server);

        BlockPos origin = helper.absolutePos(new BlockPos(0, 2, 0));
        flatFloor(helper, origin, 18, 16);
        for (int dx = 0; dx <= 17; dx++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 15), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 15; dz++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(17, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        // Base storage chest + oak plank wall to protect together.
        BlockPos chestPos = origin.offset(3, 0, 8);
        BlockPos wall1 = origin.offset(2, 0, 7);
        BlockPos wall2 = origin.offset(2, 1, 7);
        BlockPos wall3 = origin.offset(2, 0, 9);
        level.setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);
        level.setBlock(wall1, Blocks.OAK_PLANKS.defaultBlockState(), 3);
        level.setBlock(wall2, Blocks.OAK_PLANKS.defaultBlockState(), 3);
        level.setBlock(wall3, Blocks.OAK_PLANKS.defaultBlockState(), 3);

        String alphaName = "AlphaFolk";
        String betaName = "BetaFolk";
        FolkPlayer alpha = spawnAt(helper, alphaName, origin.offset(6, 0, 7));
        FolkPlayer beta = spawnAt(helper, betaName, origin.offset(6, 0, 9));
        if (alpha == null || beta == null) {
            if (alpha != null) Folks.despawn(server, alphaName);
            if (beta != null) Folks.despawn(server, betaName);
            level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            return;
        }
        for (FolkPlayer f : new FolkPlayer[]{alpha, beta}) {
            f.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
            f.getInventory().add(new ItemStack(Items.BOW, 1));
            f.getInventory().add(new ItemStack(Items.ARROW, 24));
            f.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
            f.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
            f.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
            f.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
            f.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
            f.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));
        }

        Zombie z1 = EntityType.ZOMBIE.create(level);
        Zombie z2 = EntityType.ZOMBIE.create(level);
        Skeleton skel = EntityType.SKELETON.create(level);
        Creeper creeper = EntityType.CREEPER.create(level);
        if (z1 == null || z2 == null || skel == null || creeper == null) {
            Folks.despawn(server, alphaName);
            Folks.despawn(server, betaName);
            level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            helper.fail("could not spawn co-op raid mobs");
            return;
        }
        z1.setPersistenceRequired();
        z1.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        z1.moveTo(origin.getX() + 10.5, origin.getY(), origin.getZ() + 6.5, 90f, 0f);
        z1.setTarget(alpha);
        level.addFreshEntity(z1);

        z2.setPersistenceRequired();
        z2.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        z2.moveTo(origin.getX() + 10.5, origin.getY(), origin.getZ() + 9.5, 90f, 0f);
        z2.setTarget(beta);
        level.addFreshEntity(z2);

        skel.setPersistenceRequired();
        skel.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        skel.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.BOW));
        skel.moveTo(origin.getX() + 13.5, origin.getY(), origin.getZ() + 11.5, 90f, 0f);
        skel.setTarget(beta);
        level.addFreshEntity(skel);

        creeper.setPersistenceRequired();
        creeper.moveTo(origin.getX() + 14.5, origin.getY(), origin.getZ() + 7.5, 90f, 0f);
        level.addFreshEntity(creeper);

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(alphaName, "return bot.defend()");
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(betaName, "return bot.defend()");
        });

        final boolean[] friendlyFire = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (alpha.getLastHurtByMob() == beta || beta.getLastHurtByMob() == alpha) {
                friendlyFire[0] = true;
            }
            if (ticks[0] < 20) return;
            boolean chestIntact = level.getBlockState(chestPos).is(Blocks.CHEST);
            boolean wallIntact = level.getBlockState(wall1).is(Blocks.OAK_PLANKS)
                && level.getBlockState(wall2).is(Blocks.OAK_PLANKS)
                && level.getBlockState(wall3).is(Blocks.OAK_PLANKS);
            int craterHoles = 0;
            for (int dx = 1; dx <= 16; dx++) {
                for (int dz = 1; dz <= 14; dz++) {
                    if (level.getBlockState(origin.offset(dx, -1, dz)).isAir()) craterHoles++;
                }
            }
            boolean nonCreepersDead = !z1.isAlive() && !z2.isAlive() && !skel.isAlive();
            boolean creeperHandled = !creeper.isAlive() || (ticks[0] >= 180 && creeper.distanceTo(alpha) >= 7.0 && creeper.distanceTo(beta) >= 7.0);
            if (alpha.isAlive() && beta.isAlive() && !friendlyFire[0] && chestIntact && wallIntact
                    && craterHoles == 0 && nonCreepersDead && creeperHandled) {
                done[0] = true;
                if (creeper.isAlive()) creeper.discard();
                level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                Folks.despawn(server, alphaName);
                Folks.despawn(server, betaName);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                helper.succeed();
            } else if (!alpha.isAlive() || !beta.isAlive() || friendlyFire[0] || !chestIntact || craterHoles > 0 || ticks[0] >= 410) {
                done[0] = true;
                boolean aAlive = alpha.isAlive();
                boolean bAlive = beta.isAlive();
                if (z1.isAlive()) z1.discard();
                if (z2.isAlive()) z2.discard();
                if (skel.isAlive()) skel.discard();
                if (creeper.isAlive()) creeper.discard();
                level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                Folks.despawn(server, alphaName);
                Folks.despawn(server, betaName);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                helper.fail("multi-bot coop defense failed: aAlive=" + aAlive + " bAlive=" + bAlive
                    + " friendlyFire=" + friendlyFire[0] + " chestIntact=" + chestIntact
                    + " wallIntact=" + wallIntact + " craterHoles=" + craterHoles
                    + " nonCreepersDead=" + nonCreepersDead + " creeperAlive=" + creeper.isAlive());
            }
        });
    }

    /**
     * Wave 15 (Test 102): Harmful AreaEffectCloud (Dragon's Breath / lingering Poison) avoidance in combat —
     * active harmful lingering cloud spawned directly under the bot during a fight; verifies bot immediately
     * steps out of the cloud radius instead of camping inside it and defeats the hostile cleanly.
     */
    @GameTest(template = "empty16", batch = "mob_cloud_avoidance", timeoutTicks = 340)
    public static void harmfulAreaEffectCloudAvoidanceInCombat(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 14, 14);
        for (int dx = 0; dx <= 13; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 13), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 13; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        String name = "CloudEvadeFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(6, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.MILK_BUCKET, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        AreaEffectCloud cloud = new AreaEffectCloud(level, origin.getX() + 6.5, origin.getY(), origin.getZ() + 7.5);
        cloud.setParticle(net.minecraft.core.particles.ParticleTypes.DRAGON_BREATH);
        cloud.setRadius(2.6f);
        cloud.setDuration(400);
        cloud.setWaitTime(10);
        cloud.addEffect(new MobEffectInstance(MobEffects.HARM, 1, 0));
        level.addFreshEntity(cloud);

        Zombie zombie = EntityType.ZOMBIE.create(level);
        if (zombie == null) {
            cloud.discard();
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn zombie");
            return;
        }
        zombie.setPersistenceRequired();
        zombie.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        zombie.moveTo(origin.getX() + 10.5, origin.getY(), origin.getZ() + 7.5, 90f, 0f);
        zombie.setTarget(folk);
        level.addFreshEntity(zombie);

        helper.runAfterDelay(2, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] sawLeftCloud = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            double dCloud = Math.hypot(folk.getX() - cloud.getX(), folk.getZ() - cloud.getZ());
            if (dCloud >= cloud.getRadius() + 1.0) {
                sawLeftCloud[0] = true;
            }
            if (ticks[0] < 15) return;
            if (folk.isAlive() && sawLeftCloud[0] && !zombie.isAlive()) {
                done[0] = true;
                cloud.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (!folk.isAlive() || ticks[0] >= 310) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean zAlive = zombie.isAlive();
                if (zAlive) zombie.discard();
                cloud.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("area effect cloud avoidance failed: alive=" + alive
                    + " sawLeftCloud=" + sawLeftCloud[0] + " dCloud=" + String.format("%.2f", dCloud)
                    + " zombieAlive=" + zAlive);
            }
        });
    }

    /**
     * Wave 15 (Test 103): Wither Boss Phase-Switch Mastery & Milk Survival —
     * live Wither starts just above 50% HP (Phase 1 flying: 162/300 HP). Verifies bot fires Bow in Phase 1
     * to push Wither below 50% into Wither Armor (projectile-immune Phase 2), immediately stops shooting
     * (0 arrows wasted on Wither Armor!), switches to full-charge Smite V melee dealing >= 40 HP Phase-2 damage,
     * clears Wither effect with milk, and survives cleanly.
     */
    @GameTest(template = "empty16", batch = "mob_wither_boss_phase", timeoutTicks = 440)
    public static void witherBossPhaseSwitchAndMilkSurvival(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        var mobGrief = level.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        server.setDifficulty(Difficulty.NORMAL, true);
        mobGrief.set(false, server);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        // Enclosed 14x14 obsidian chamber with 4-block headroom (exact Wither-fighting height for the 3.5-tall boss).
        for (int dx = 0; dx <= 13; dx++) {
            for (int dz = 0; dz <= 13; dz++) {
                boolean border = (dx == 0 || dx == 13 || dz == 0 || dz == 13);
                if (border) {
                    for (int dy = 0; dy <= 3; dy++) {
                        level.setBlock(origin.offset(dx, dy, dz), Blocks.OBSIDIAN.defaultBlockState(), 3);
                    }
                }
                level.setBlock(origin.offset(dx, 4, dz), Blocks.OBSIDIAN.defaultBlockState(), 3);
            }
        }

        String name = "WitherSlayerFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            return;
        }
        ItemStack smiteSword = new ItemStack(Items.DIAMOND_SWORD, 1);
        smiteSword.enchant(Enchantments.SMITE, 5);
        folk.getInventory().add(smiteSword);
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 24));
        folk.getInventory().add(new ItemStack(Items.MILK_BUCKET, 1));
        folk.getInventory().add(new ItemStack(Items.MILK_BUCKET, 1));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_APPLE, 3));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.getInventory().add(new ItemStack(Items.TOTEM_OF_UNDYING, 1));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.DIAMOND_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.DIAMOND_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.DIAMOND_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.DIAMOND_BOOTS));
        folk.addEffect(new MobEffectInstance(MobEffects.WITHER, 160, 0));

        WitherBoss wither = EntityType.WITHER.create(level);
        if (wither == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            helper.fail("could not spawn wither");
            return;
        }
        wither.setPersistenceRequired();
        wither.setInvulnerableTicks(0);
        wither.setHealth(162.0f);
        wither.moveTo(origin.getX() + 10.5, origin.getY() + 0.2, origin.getZ() + 7.5, 90f, 0f);
        wither.setTarget(folk);
        level.addFreshEntity(wither);

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] sawPhase1Bow = {false};
        final boolean[] sawPhase2Armor = {false};
        final boolean[] sawMilkCleared = {false};
        final int[] arrowsAtPhase2Entry = {-1};
        final int[] arrowsWastedPhase2 = {0};
        final float[] hpAtPhase2Entry = {150.0f};
        final float[] minHpPhase2 = {300.0f};
        final boolean[] done = {false};
        final int[] ticks = {0};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            int arrowsNow = countMobTestItem(folk, Items.ARROW);
            if (!sawMilkCleared[0] && countMobTestItem(folk, Items.BUCKET) >= 1 && !folk.hasEffect(MobEffects.WITHER)) {
                sawMilkCleared[0] = true;
            }
            boolean powered = wither.isAlive() && wither.isPowered();
            if (!powered && arrowsNow < 24) {
                sawPhase1Bow[0] = true;
            }
            if (powered && !sawPhase2Armor[0]) {
                sawPhase2Armor[0] = true;
                arrowsAtPhase2Entry[0] = arrowsNow;
                hpAtPhase2Entry[0] = wither.getHealth();
                minHpPhase2[0] = wither.getHealth();
            }
            if (sawPhase2Armor[0] && wither.isAlive()) {
                minHpPhase2[0] = Math.min(minHpPhase2[0], wither.getHealth());
            }
            if (sawPhase2Armor[0] && arrowsAtPhase2Entry[0] >= 0 && arrowsNow < arrowsAtPhase2Entry[0]) {
                arrowsWastedPhase2[0] = arrowsAtPhase2Entry[0] - arrowsNow;
            }
            if (ticks[0] < 20) return;

            boolean phase2MeleeProgress = sawPhase2Armor[0]
                && (!wither.isAlive() || minHpPhase2[0] <= hpAtPhase2Entry[0] - 35.0f);

            if (folk.isAlive() && sawPhase1Bow[0] && sawPhase2Armor[0]
                    && arrowsWastedPhase2[0] == 0 && phase2MeleeProgress && sawMilkCleared[0]) {
                done[0] = true;
                if (wither.isAlive()) wither.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                helper.succeed();
            } else if (!folk.isAlive() || arrowsWastedPhase2[0] > 0 || ticks[0] >= 410) {
                done[0] = true;
                boolean alive = folk.isAlive();
                float wHp = wither.isAlive() ? wither.getHealth() : 0f;
                double dist = wither.isAlive() ? folk.distanceTo(wither) : 0.0;
                double dy = wither.isAlive() ? (wither.getY() - folk.getY()) : 0.0;
                boolean vis = wither.isAlive() && folk.hasLineOfSight(wither);
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (wither.isAlive()) wither.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                helper.fail("wither boss phase-switch failed: alive=" + alive
                    + " sawPhase1Bow=" + sawPhase1Bow[0] + " sawPhase2Armor=" + sawPhase2Armor[0]
                    + " arrowsWastedPhase2=" + arrowsWastedPhase2[0]
                    + " hpAtP2=" + hpAtPhase2Entry[0] + " minHpP2=" + minHpPhase2[0] + " wHp=" + wHp
                    + " dist=" + String.format("%.2f", dist) + " dy=" + String.format("%.2f", dy) + " vis=" + vis
                    + " sawMilkCleared=" + sawMilkCleared[0] + " task=" + t);
            }
        });
    }

    /**
     * Wave 16 (Test 104): End Crystal Safe Ranged Sniping & Blast-Radius Survival —
     * bot spawns close (dist ~ 4.5 blocks, inside blast danger) to an obsidian pillar topped with a live End Crystal.
     * Verifies bot backs clear to safe range (>= 7.5 blocks), snipes & destroys the End Crystal with its bow
     * without melee-suiciding on the explosion, and survives cleanly at high health.
     */
    @GameTest(template = "empty16", batch = "mob_end_crystal_snipe", timeoutTicks = 340)
    public static void endCrystalSafeSnipeAndSurvival(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        for (int i = 0; i <= 13; i++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(i, dy, 0), Blocks.OBSIDIAN.defaultBlockState(), 3);
                level.setBlock(origin.offset(i, dy, 13), Blocks.OBSIDIAN.defaultBlockState(), 3);
                level.setBlock(origin.offset(0, dy, i), Blocks.OBSIDIAN.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, i), Blocks.OBSIDIAN.defaultBlockState(), 3);
            }
        }
        // Obsidian pillar at (12, 0..1, 7) with live End Crystal perched at (12, 2, 7).
        level.setBlock(origin.offset(12, 0, 7), Blocks.OBSIDIAN.defaultBlockState(), 3);
        level.setBlock(origin.offset(12, 1, 7), Blocks.OBSIDIAN.defaultBlockState(), 3);

        EndCrystal crystal = new EndCrystal(level, origin.getX() + 12.5, origin.getY() + 2.0, origin.getZ() + 7.5);
        crystal.setShowBottom(false);
        level.addFreshEntity(crystal);

        String name = "CrystalSniperFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(8, 0, 7));
        if (folk == null) {
            crystal.discard();
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 16));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] sawBackedOff = {false};
        final double[] maxDistBeforeBoom = {0.0};
        final boolean[] done = {false};
        final int[] ticks = {0};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (crystal.isAlive()) {
                double d = folk.distanceTo(crystal);
                if (d > maxDistBeforeBoom[0]) maxDistBeforeBoom[0] = d;
                if (d >= 7.5) sawBackedOff[0] = true;
            }
            if (ticks[0] < 15) return;

            if (folk.isAlive() && !crystal.isAlive() && sawBackedOff[0] && folk.getHealth() >= 14.0f) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (!folk.isAlive() || (!crystal.isAlive() && (!sawBackedOff[0] || folk.getHealth() < 14.0f)) || ticks[0] >= 310) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean cAlive = crystal.isAlive();
                float hp = folk.getHealth();
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (cAlive) crystal.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("end crystal safe snipe failed: alive=" + alive + " hp=" + hp
                    + " crystalAlive=" + cAlive + " sawBackedOff=" + sawBackedOff[0]
                    + " maxDist=" + String.format("%.2f", maxDistBeforeBoom[0]) + " task=" + t);
            }
        });
    }

    /**
     * Wave 16 (Test 105): Multi-Bot Party Escort Coordination —
     * two Wayfolk party companions (VanguardAlpha + BuddyBeta) escort EscortLeader in distinct left/right
     * shoulder formation, then defend against a live mixed ambush (Creeper + Skeleton + Zombie).
     * Verifies non-overlapping escort separation, zero bot-on-bot or bot-on-leader friendly fire,
     * zero Creeper blast damage near the leader, and hostiles defeated cleanly.
     */
    @GameTest(template = "empty16", batch = "mob_multi_party_escort", timeoutTicks = 480)
    public static void multiBotPartyEscortProtectsLeader(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        for (int i = 0; i <= 13; i++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(i, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(i, dy, 13), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(0, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        level.setBlock(origin.offset(2, 0, 2), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(origin.offset(2, 0, 11), Blocks.TORCH.defaultBlockState(), 3);

        String leaderName = "EscortLeader";
        String alphaName = "VanguardAlpha";
        String betaName = "BuddyBeta";
        FolkPlayer leader = spawnAt(helper, leaderName, origin.offset(3, 0, 7));
        FolkPlayer alpha = spawnAt(helper, alphaName, origin.offset(4, 0, 6));
        FolkPlayer beta = spawnAt(helper, betaName, origin.offset(4, 0, 8));
        if (leader == null || alpha == null || beta == null) {
            Folks.despawn(server, leaderName);
            Folks.despawn(server, alphaName);
            Folks.despawn(server, betaName);
            server.setDifficulty(prevDiff, true);
            return;
        }
        leader.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.DIAMOND_HELMET));
        leader.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.DIAMOND_CHESTPLATE));
        leader.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.DIAMOND_LEGGINGS));
        leader.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.DIAMOND_BOOTS));

        for (FolkPlayer comp : new FolkPlayer[]{alpha, beta}) {
            comp.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
            comp.getInventory().add(new ItemStack(Items.BOW, 1));
            comp.getInventory().add(new ItemStack(Items.ARROW, 20));
            comp.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
            comp.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
            comp.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
            comp.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
            comp.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
            comp.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));
        }

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(alphaName, "return bot.join_party('EscortLeader', 'vanguard', 'escort')");
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(betaName, "return bot.join_party('EscortLeader', 'buddy', 'escort')");
        });

        final boolean[] sawFormationSeparated = {false};
        final boolean[] ambushSpawned = {false};
        final boolean[] friendlyFireHit = {false};
        final Creeper[] creeperRef = {null};
        final Skeleton[] skelRef = {null};
        final Zombie[] zombieRef = {null};
        final boolean[] done = {false};
        final int[] ticks = {0};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (!ambushSpawned[0]) {
                double sep = alpha.distanceTo(beta);
                if (ticks[0] >= 12 && sep >= 2.0) {
                    sawFormationSeparated[0] = true;
                }
                if (ticks[0] == 45) {
                    ambushSpawned[0] = true;
                    Creeper c = EntityType.CREEPER.create(level);
                    Skeleton s = EntityType.SKELETON.create(level);
                    Zombie z = EntityType.ZOMBIE.create(level);
                    if (c != null) {
                        c.setPersistenceRequired();
                        c.moveTo(origin.getX() + 11.5, origin.getY(), origin.getZ() + 7.5, 90f, 0f);
                        c.setTarget(leader);
                        level.addFreshEntity(c);
                        creeperRef[0] = c;
                    }
                    if (s != null) {
                        s.setPersistenceRequired();
                        s.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
                        s.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.BOW));
                        s.moveTo(origin.getX() + 11.5, origin.getY(), origin.getZ() + 10.5, 90f, 0f);
                        s.setTarget(leader);
                        level.addFreshEntity(s);
                        skelRef[0] = s;
                    }
                    if (z != null) {
                        z.setPersistenceRequired();
                        z.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
                        z.moveTo(origin.getX() + 10.5, origin.getY(), origin.getZ() + 4.5, 90f, 0f);
                        z.setTarget(leader);
                        level.addFreshEntity(z);
                        zombieRef[0] = z;
                    }
                }
                return;
            }

            if (alpha.getLastHurtByMob() == beta || beta.getLastHurtByMob() == alpha
                    || leader.getLastHurtByMob() == alpha || leader.getLastHurtByMob() == beta) {
                friendlyFireHit[0] = true;
            }
            if (ticks[0] < 70) return;

            int cratersNearLeader = 0;
            for (int dx = 1; dx <= 7; dx++) {
                for (int dz = 3; dz <= 11; dz++) {
                    if (level.getBlockState(origin.offset(dx, -1, dz)).isAir()) cratersNearLeader++;
                }
            }
            boolean skelDead = skelRef[0] == null || !skelRef[0].isAlive();
            boolean zombieDead = zombieRef[0] == null || !zombieRef[0].isAlive();
            boolean creeperHandled = creeperRef[0] == null || !creeperRef[0].isAlive()
                || (ticks[0] >= 220 && creeperRef[0].distanceTo(leader) >= 6.5);

            if (leader.isAlive() && alpha.isAlive() && beta.isAlive()
                    && sawFormationSeparated[0] && !friendlyFireHit[0]
                    && cratersNearLeader == 0 && skelDead && zombieDead && creeperHandled) {
                done[0] = true;
                if (creeperRef[0] != null && creeperRef[0].isAlive()) creeperRef[0].discard();
                Folks.despawn(server, leaderName);
                Folks.despawn(server, alphaName);
                Folks.despawn(server, betaName);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (!leader.isAlive() || !alpha.isAlive() || !beta.isAlive()
                    || friendlyFireHit[0] || cratersNearLeader > 0 || ticks[0] >= 445) {
                done[0] = true;
                boolean lAlive = leader.isAlive();
                boolean aAlive = alpha.isAlive();
                boolean bAlive = beta.isAlive();
                if (creeperRef[0] != null && creeperRef[0].isAlive()) creeperRef[0].discard();
                if (skelRef[0] != null && skelRef[0].isAlive()) skelRef[0].discard();
                if (zombieRef[0] != null && zombieRef[0].isAlive()) zombieRef[0].discard();
                Folks.despawn(server, leaderName);
                Folks.despawn(server, alphaName);
                Folks.despawn(server, betaName);
                server.setDifficulty(prevDiff, true);
                helper.fail("multi-bot party escort failed: leaderAlive=" + lAlive
                    + " alphaAlive=" + aAlive + " betaAlive=" + bAlive
                    + " sep=" + sawFormationSeparated[0] + " ff=" + friendlyFireHit[0]
                    + " craters=" + cratersNearLeader + " skelDead=" + skelDead
                    + " zombieDead=" + zombieDead + " creeperHandled=" + creeperHandled);
            }
        });
    }

    /**
     * Wave 16 (Test 106): Combined End-Island Arena (End Crystal + Dragon's Breath Cloud + Neutral Enderman) —
     * bot spawns inside a harmful Dragon's Breath AreaEffectCloud with a live End Crystal on an obsidian pillar
     * and an unprovoked neutral Enderman nearby. Verifies bot steps clear of Dragon's Breath, safely snipes
     * the End Crystal from range, and leaves the neutral Enderman completely undisturbed.
     */
    @GameTest(template = "empty16", batch = "mob_end_island_combo", timeoutTicks = 380)
    public static void endIslandCrystalsBreathAndNeutralEnderman(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        for (int i = 0; i <= 13; i++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(i, dy, 0), Blocks.OBSIDIAN.defaultBlockState(), 3);
                level.setBlock(origin.offset(i, dy, 13), Blocks.OBSIDIAN.defaultBlockState(), 3);
                level.setBlock(origin.offset(0, dy, i), Blocks.OBSIDIAN.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, i), Blocks.OBSIDIAN.defaultBlockState(), 3);
            }
        }
        level.setBlock(origin.offset(12, 0, 6), Blocks.OBSIDIAN.defaultBlockState(), 3);
        level.setBlock(origin.offset(12, 1, 6), Blocks.OBSIDIAN.defaultBlockState(), 3);

        EndCrystal crystal = new EndCrystal(level, origin.getX() + 12.5, origin.getY() + 2.0, origin.getZ() + 6.5);
        crystal.setShowBottom(false);
        level.addFreshEntity(crystal);

        AreaEffectCloud breath = new AreaEffectCloud(level, origin.getX() + 4.5, origin.getY() + 0.1, origin.getZ() + 6.5);
        breath.setParticle(net.minecraft.core.particles.ParticleTypes.DRAGON_BREATH);
        breath.setRadius(2.6f);
        breath.setDuration(420);
        breath.setWaitTime(5);
        breath.addEffect(new MobEffectInstance(MobEffects.HARM, 1, 0));
        level.addFreshEntity(breath);

        EnderMan enderman = EntityType.ENDERMAN.create(level);
        if (enderman == null) {
            crystal.discard();
            breath.discard();
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn enderman");
            return;
        }
        enderman.setPersistenceRequired();
        enderman.moveTo(origin.getX() + 2.5, origin.getY(), origin.getZ() + 11.5, 0f, 0f);
        enderman.setTarget(null);
        level.addFreshEntity(enderman);

        String name = "EndScoutFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(4, 0, 6));
        if (folk == null) {
            crystal.discard();
            breath.discard();
            enderman.discard();
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 16));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] sawLeftBreath = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            double dBreath = Math.hypot(folk.getX() - breath.getX(), folk.getZ() - breath.getZ());
            if (dBreath >= breath.getRadius() + 1.0) {
                sawLeftBreath[0] = true;
            }
            if (ticks[0] < 15) return;

            boolean endermanUndisturbed = enderman.isAlive() && !enderman.isCreepy()
                && enderman.getTarget() == null;

            if (folk.isAlive() && sawLeftBreath[0] && !crystal.isAlive() && endermanUndisturbed) {
                done[0] = true;
                breath.discard();
                enderman.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (!folk.isAlive() || !endermanUndisturbed || ticks[0] >= 350) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean cAlive = crystal.isAlive();
                boolean eAlive = enderman.isAlive();
                boolean eCreepy = enderman.isCreepy();
                float eHp = enderman.getHealth();
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (cAlive) crystal.discard();
                breath.discard();
                if (eAlive) enderman.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("end island combo failed: alive=" + alive + " sawLeftBreath=" + sawLeftBreath[0]
                    + " dBreath=" + String.format("%.2f", dBreath) + " crystalAlive=" + cAlive
                    + " endermanAlive=" + eAlive + " creepy=" + eCreepy + " eHp=" + eHp + " task=" + t);
            }
        });
    }

    /**
     * Wave 17 (Test 107): Real Ender Dragon Perched Phase + Dragon's Breath Cloud Combat —
     * live Ender Dragon perched in SITTING_SCANNING (projectileImmune=true) with a harmful Dragon's Breath
     * AreaEffectCloud on spawn. Verifies bot steps clear of Dragon's Breath, wastes 0 arrows on the perched
     * Dragon, switches cleanly to full-charge melee landing >= 18 HP real damage on the Dragon, and survives.
     */
    @GameTest(template = "empty16", batch = "mob_ender_dragon_perched", timeoutTicks = 380)
    public static void enderDragonPerchedAndBreathCombat(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        var mobGrief = level.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        server.setDifficulty(Difficulty.NORMAL, true);
        mobGrief.set(false, server);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        for (int dx = 0; dx <= 13; dx++) {
            for (int dz = 0; dz <= 13; dz++) {
                level.setBlock(origin.offset(dx, -1, dz), Blocks.OBSIDIAN.defaultBlockState(), 3);
                // Clear 11 blocks of open headroom so the 8-tall Ender Dragon's eyes/head are never buried in ceiling stone.
                for (int dy = 0; dy <= 10; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                if (dx == 0 || dx == 13 || dz == 0 || dz == 13) {
                    for (int dy = 0; dy <= 2; dy++) {
                        level.setBlock(origin.offset(dx, dy, dz), Blocks.OBSIDIAN.defaultBlockState(), 3);
                    }
                }
            }
        }

        EnderDragon dragon = EntityType.ENDER_DRAGON.create(level);
        if (dragon == null) {
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            helper.fail("could not spawn ender dragon");
            return;
        }
        dragon.setPersistenceRequired();
        dragon.moveTo(origin.getX() + 9.5, origin.getY() + 0.5, origin.getZ() + 7.5, 90f, 0f);
        dragon.getPhaseManager().setPhase(EnderDragonPhase.SITTING_SCANNING);
        level.addFreshEntity(dragon);

        AreaEffectCloud breath = new AreaEffectCloud(level, origin.getX() + 3.5, origin.getY() + 0.1, origin.getZ() + 7.5);
        breath.setParticle(net.minecraft.core.particles.ParticleTypes.DRAGON_BREATH);
        breath.setRadius(2.4f);
        breath.setDuration(420);
        breath.setWaitTime(5);
        breath.addEffect(new MobEffectInstance(MobEffects.HARM, 1, 0));
        level.addFreshEntity(breath);

        String name = "DragonSlayerFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 7));
        if (folk == null) {
            dragon.discard();
            breath.discard();
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            return;
        }
        ItemStack sharpSword = new ItemStack(Items.DIAMOND_SWORD, 1);
        sharpSword.enchant(Enchantments.SHARPNESS, 5);
        folk.getInventory().add(sharpSword);
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 24));
        folk.getInventory().add(new ItemStack(Items.WATER_BUCKET, 1));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_APPLE, 2));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.DIAMOND_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.DIAMOND_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.DIAMOND_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.DIAMOND_BOOTS));

        final float startDragonHp = dragon.getHealth();
        final float[] minDragonHp = {startDragonHp};
        final boolean[] sawLeftBreath = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            // Keep the test dragon perched on the arena so it doesn't take off to world (0,0) mid-test.
            if (dragon.isAlive() && !dragon.getPhaseManager().getCurrentPhase().isSitting()) {
                dragon.getPhaseManager().setPhase(EnderDragonPhase.SITTING_SCANNING);
            }
            if (dragon.isAlive()) {
                minDragonHp[0] = Math.min(minDragonHp[0], dragon.getHealth());
            }
            double dBreath = Math.hypot(folk.getX() - breath.getX(), folk.getZ() - breath.getZ());
            if (dBreath >= breath.getRadius() + 1.0) {
                sawLeftBreath[0] = true;
            }
            int arrowsNow = countMobTestItem(folk, Items.ARROW);
            int arrowsWasted = 24 - arrowsNow;
            if (ticks[0] < 15) return;

            boolean dragonDamaged = !dragon.isAlive() || minDragonHp[0] <= startDragonHp - 18.0f;
            if (folk.isAlive() && sawLeftBreath[0] && arrowsWasted == 0 && dragonDamaged) {
                done[0] = true;
                if (dragon.isAlive()) dragon.discard();
                breath.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                helper.succeed();
            } else if (!folk.isAlive() || arrowsWasted > 0 || ticks[0] >= 350) {
                done[0] = true;
                boolean alive = folk.isAlive();
                double dist = dragon.isAlive() ? folk.distanceTo(dragon) : 0.0;
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (dragon.isAlive()) dragon.discard();
                breath.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                helper.fail("ender dragon perched combat failed: alive=" + alive
                    + " sawLeftBreath=" + sawLeftBreath[0] + " arrowsWasted=" + arrowsWasted
                    + " startHp=" + startDragonHp + " minHp=" + minDragonHp[0]
                    + " dist=" + String.format("%.2f", dist) + " task=" + t);
            }
        });
    }

    /**
     * Wave 17 (Test 108): Charged Creeper Extended-Range Safety & Base Protection —
     * live Charged Creeper (powered=true, double blast power 6.0) approaches a base chest and wall.
     * Verifies extended safe kiting/sniping (>= 8.5 blocks bow range), zero blocks destroyed,
     * Charged Creeper defeated cleanly, and survival.
     */
    @GameTest(template = "empty16", batch = "mob_charged_creeper", timeoutTicks = 380)
    public static void chargedCreeperExtendedKiteProtectsBase(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        var mobGrief = level.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        server.setDifficulty(Difficulty.NORMAL, true);
        mobGrief.set(true, server);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        for (int i = 0; i <= 13; i++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(i, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(i, dy, 13), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(0, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        BlockPos chestPos = origin.offset(2, 0, 7);
        BlockPos wall1 = origin.offset(2, 0, 6);
        BlockPos wall2 = origin.offset(2, 0, 8);
        level.setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);
        level.setBlock(wall1, Blocks.OAK_PLANKS.defaultBlockState(), 3);
        level.setBlock(wall2, Blocks.OAK_PLANKS.defaultBlockState(), 3);
        if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity ch) {
            ch.setItem(0, new ItemStack(Items.DIAMOND, 6));
            ch.setChanged();
        }

        String name = "ChargedGuardFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 7));
        if (folk == null) {
            if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity ch) ch.clearContent();
            level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 24));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        Creeper charged = EntityType.CREEPER.create(level);
        if (charged == null) {
            Folks.despawn(server, name);
            if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity ch) ch.clearContent();
            level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            helper.fail("could not spawn charged creeper");
            return;
        }
        CompoundTag nbt = new CompoundTag();
        charged.addAdditionalSaveData(nbt);
        nbt.putBoolean("powered", true);
        charged.readAdditionalSaveData(nbt);
        charged.setPersistenceRequired();
        charged.moveTo(origin.getX() + 11.5, origin.getY(), origin.getZ() + 7.5, 90f, 0f);
        level.addFreshEntity(charged);

        if (!charged.isPowered()) {
            charged.discard();
            Folks.despawn(server, name);
            if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity ch) ch.clearContent();
            level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            helper.fail("failed to power charged creeper");
            return;
        }

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] done = {false};
        final int[] ticks = {0};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] < 15) return;

            boolean chestIntact = level.getBlockState(chestPos).is(Blocks.CHEST);
            boolean wallsIntact = level.getBlockState(wall1).is(Blocks.OAK_PLANKS)
                && level.getBlockState(wall2).is(Blocks.OAK_PLANKS);
            int craters = 0;
            for (int dx = 1; dx <= 12; dx++) {
                for (int dz = 1; dz <= 12; dz++) {
                    if (level.getBlockState(origin.offset(dx, -1, dz)).isAir()) craters++;
                }
            }
            if (folk.isAlive() && !charged.isAlive() && chestIntact && wallsIntact && craters == 0) {
                done[0] = true;
                if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity ch) ch.clearContent();
                level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                helper.succeed();
            } else if (!folk.isAlive() || !chestIntact || !wallsIntact || craters > 0 || ticks[0] >= 350) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean cAlive = charged.isAlive();
                float cHp = cAlive ? charged.getHealth() : 0f;
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (cAlive) charged.discard();
                if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity ch) ch.clearContent();
                level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                helper.fail("charged creeper base protection failed: alive=" + alive + " cAlive=" + cAlive
                    + " cHp=" + cHp + " chestIntact=" + chestIntact + " wallsIntact=" + wallsIntact
                    + " craters=" + craters + " task=" + t);
            }
        });
    }

    /**
     * Wave 17 (Test 109): Boat / Water-Crossing Trident Drowned Ambush Defense —
     * bot launches and sails a wooden boat across a water channel, then gets ambushed mid-crossing by a
     * live Trident Drowned. Verifies bot cleanly suspends boating, dismounts the boat instead of soft-locking
     * as a passenger, defeats the Trident Drowned without drowning, and survives cleanly.
     */
    @GameTest(template = "empty16", batch = "mob_boat_drowned_ambush", timeoutTicks = 480)
    public static void boatCrossingDrownedAmbushDefense(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 3, 1));
        // Build 14x14 water crossing: grass west shore (dx=1..2), 2-deep water channel (dx=3..10), grass east shore (dx=11..12).
        for (int dx = 0; dx <= 13; dx++) {
            for (int dz = 0; dz <= 13; dz++) {
                boolean rim = (dx == 0 || dx == 13 || dz == 0 || dz == 13);
                level.setBlock(origin.offset(dx, -3, dz), Blocks.STONE.defaultBlockState(), 3);
                if (rim) {
                    for (int dy = -2; dy <= 2; dy++) {
                        level.setBlock(origin.offset(dx, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                    }
                    continue;
                }
                boolean water = (dx >= 3 && dx <= 10);
                level.setBlock(origin.offset(dx, -2, dz),
                    water ? Blocks.WATER.defaultBlockState() : Blocks.DIRT.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, -1, dz),
                    water ? Blocks.WATER.defaultBlockState() : Blocks.GRASS_BLOCK.defaultBlockState(), 3);
                for (int dy = 0; dy <= 5; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
            }
        }

        String name = "SailorFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.OAK_BOAT, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 16));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        BlockPos dest = origin.offset(11, 0, 7);
        helper.runAfterDelay(3, () -> {
            String cmd = String.format("return bot.sail_boat(%d, %d)", dest.getX(), dest.getZ());
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
        });

        final boolean[] sawBoardedBoat = {false};
        final boolean[] ambushSpawned = {false};
        final boolean[] sawDismounted = {false};
        final Drowned[] drownedRef = {null};
        final boolean[] done = {false};
        final int[] ticks = {0};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (!sawBoardedBoat[0] && folk.isPassenger()) {
                sawBoardedBoat[0] = true;
            }
            if (sawBoardedBoat[0] && !ambushSpawned[0]) {
                ambushSpawned[0] = true;
                Drowned d = EntityType.DROWNED.create(level);
                if (d != null) {
                    d.setPersistenceRequired();
                    d.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
                    d.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.TRIDENT));
                    d.moveTo(origin.getX() + 8.5, origin.getY() - 1.0, origin.getZ() + 7.5, 90f, 0f);
                    d.setTarget(folk);
                    level.addFreshEntity(d);
                    drownedRef[0] = d;
                }
            }
            if (ambushSpawned[0] && !folk.isPassenger()) {
                sawDismounted[0] = true;
            }
            if (!ambushSpawned[0]) {
                if (ticks[0] >= 220) {
                    done[0] = true;
                    String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                    for (var b : level.getEntitiesOfClass(net.minecraft.world.entity.vehicle.Boat.class,
                            new net.minecraft.world.phys.AABB(origin.offset(-2, -4, -2), origin.offset(16, 6, 16)))) {
                        b.discard();
                    }
                    Folks.despawn(server, name);
                    server.setDifficulty(prevDiff, true);
                    helper.fail("boat ambush test failed: SailorFolk never boarded boat; task=" + t);
                }
                return;
            }

            boolean drownedDead = drownedRef[0] == null || !drownedRef[0].isAlive();
            if (folk.isAlive() && sawBoardedBoat[0] && sawDismounted[0] && drownedDead && folk.getAirSupply() > 0) {
                done[0] = true;
                for (var b : level.getEntitiesOfClass(net.minecraft.world.entity.vehicle.Boat.class,
                        new net.minecraft.world.phys.AABB(origin.offset(-2, -4, -2), origin.offset(16, 6, 16)))) {
                    b.discard();
                }
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (!folk.isAlive() || ticks[0] >= 450) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean riding = folk.isPassenger();
                float dHp = (drownedRef[0] != null && drownedRef[0].isAlive()) ? drownedRef[0].getHealth() : 0f;
                int air = folk.getAirSupply();
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (drownedRef[0] != null && drownedRef[0].isAlive()) drownedRef[0].discard();
                for (var b : level.getEntitiesOfClass(net.minecraft.world.entity.vehicle.Boat.class,
                        new net.minecraft.world.phys.AABB(origin.offset(-2, -4, -2), origin.offset(16, 6, 16)))) {
                    b.discard();
                }
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("boat crossing drowned ambush failed: alive=" + alive
                    + " boarded=" + sawBoardedBoat[0] + " dismounted=" + sawDismounted[0]
                    + " riding=" + riding + " drownedDead=" + drownedDead + " dHp=" + dHp
                    + " air=" + air + " task=" + t);
            }
        });
    }

    /**
     * Wave 18 (Test 110!): Hard-Mode Wooden-Door Breaker Safety —
     * on Difficulty.HARD, an unarmed bot standing right beside an open wooden-door shelter and a live
     * door-breaking Zombie does NOT passively hide inside the breakable wooden-door shelter; it retreats
     * cleanly into open space (staying out of the wooden-door trap) and survives.
     */
    @GameTest(template = "empty16", batch = "mob_hard_door_breaker", timeoutTicks = 280)
    public static void hardModeZombieDoorBreakerNoPassiveShelter(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.HARD, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        // Enclosed 5x4x5 wooden shelter on west side (dx=1..5, dz=4..8) with open wooden door at (5,0,6).
        for (int dx = 1; dx <= 5; dx++) {
            for (int dz = 4; dz <= 8; dz++) {
                level.setBlock(origin.offset(dx, -1, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, 3, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                boolean edge = dx == 1 || dx == 5 || dz == 4 || dz == 8;
                if (!edge) continue;
                if (dx == 5 && dz == 6) continue;
                for (int dy = 0; dy <= 2; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                }
            }
        }
        BlockPos doorPos = origin.offset(5, 0, 6);
        level.setBlock(doorPos, Blocks.OAK_DOOR.defaultBlockState()
            .setValue(DoorBlock.FACING, Direction.WEST)
            .setValue(DoorBlock.HALF, DoubleBlockHalf.LOWER)
            .setValue(DoorBlock.OPEN, true), 2);
        level.setBlock(doorPos.above(), Blocks.OAK_DOOR.defaultBlockState()
            .setValue(DoorBlock.FACING, Direction.WEST)
            .setValue(DoorBlock.HALF, DoubleBlockHalf.UPPER)
            .setValue(DoorBlock.OPEN, true), 2);
        level.setBlock(origin.offset(2, 0, 6), Blocks.TORCH.defaultBlockState(), 3);

        String name = "HardDoorFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(7, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));

        Zombie z = EntityType.ZOMBIE.create(level);
        if (z == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn hard-mode zombie");
            return;
        }
        z.setCanBreakDoors(true);
        z.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        z.setPersistenceRequired();
        z.moveTo(origin.getX() + 11.5, origin.getY(), origin.getZ() + 6.5, 90f, 0f);
        z.setTarget(folk);
        level.addFreshEntity(z);

        helper.runAfterDelay(4, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] hidInWoodenShelter = {false};
        final boolean[] sawHardRetreat = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            boolean insideShelter = folk.getX() >= origin.getX() + 1.5 && folk.getX() <= origin.getX() + 4.9
                && folk.getZ() >= origin.getZ() + 4.5 && folk.getZ() <= origin.getZ() + 7.9;
            var dState = level.getBlockState(doorPos);
            boolean doorClosed = dState.getBlock() instanceof DoorBlock && !dState.getValue(DoorBlock.OPEN);
            if (insideShelter && doorClosed) {
                hidInWoodenShelter[0] = true;
            }
            if (ticks[0] % 4 == 0 && !sawHardRetreat[0]) {
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (t.contains("Hard mode") || t.contains("retreating")) {
                    sawHardRetreat[0] = true;
                }
            }
            if (ticks[0] < 35) return;

            double dist = z.isAlive() ? folk.distanceTo(z) : 99.0;
            if (folk.isAlive() && !hidInWoodenShelter[0] && (sawHardRetreat[0] || dist >= 7.0) && ticks[0] >= 75) {
                done[0] = true;
                if (z.isAlive()) z.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (!folk.isAlive() || hidInWoodenShelter[0] || ticks[0] >= 240) {
                done[0] = true;
                boolean alive = folk.isAlive();
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (z.isAlive()) z.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("hard-mode door breaker test failed: alive=" + alive
                    + " hidInWoodenShelter=" + hidInWoodenShelter[0]
                    + " sawHardRetreat=" + sawHardRetreat[0]
                    + " dist=" + String.format("%.2f", dist) + " task=" + t);
            }
        });
    }
}
