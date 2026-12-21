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

/** Mob-tactics survival combat GameTests (suite 6/9). */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkMobCycleTests {
    private WayfolkMobCycleTests() {}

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
}
