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

/** Mob-tactics survival combat GameTests (suite 2/9). */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkMobDefenseTests {
    private WayfolkMobDefenseTests() {}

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
}
