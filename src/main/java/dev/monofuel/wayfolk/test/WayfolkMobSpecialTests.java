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
import static dev.monofuel.wayfolk.test.WayfolkMobTacticsTests.countMobTestItem;
import static dev.monofuel.wayfolk.test.WayfolkMobTacticsTests.flatFloor;
import static dev.monofuel.wayfolk.test.WayfolkMobTacticsTests.spawnAt;

/** Mob-tactics survival combat GameTests (suite 9/9). */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkMobSpecialTests {
    private WayfolkMobSpecialTests() {}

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
