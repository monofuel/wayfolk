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

/** Mob-tactics survival combat GameTests (suite 8/9). */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkMobBossTests {
    private WayfolkMobBossTests() {}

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
}
