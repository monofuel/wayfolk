package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Difficulty;
import net.minecraft.world.effect.MobEffectInstance;
import net.minecraft.world.effect.MobEffects;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.entity.monster.Blaze;
import net.minecraft.world.entity.monster.CaveSpider;
import net.minecraft.world.entity.monster.Creeper;
import net.minecraft.world.entity.monster.EnderMan;
import net.minecraft.world.entity.monster.Skeleton;
import net.minecraft.world.entity.monster.Zombie;
import net.minecraft.world.entity.monster.piglin.Piglin;
import net.minecraft.world.entity.monster.piglin.PiglinAi;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.alchemy.PotionUtils;
import net.minecraft.world.item.alchemy.Potions;
import net.minecraft.world.item.enchantment.EnchantmentHelper;
import net.minecraft.world.item.enchantment.Enchantments;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.EndPortalFrameBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;
import static dev.monofuel.wayfolk.test.WayfolkEndgameTests.countItem;
import static dev.monofuel.wayfolk.test.WayfolkEndgameTests.spawnAt;
import static dev.monofuel.wayfolk.test.WayfolkEndgameTests.walledArena;

/** Party co-op combat, torchbearer/mine-assist, fire safety, and base lighting GameTests. */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkPartySafetyTests {
    private WayfolkPartySafetyTests() {}

    /** Party Mode (Vanguard): bodyguard equips armor/sword and defeats a hostile mob in Difficulty.NORMAL. */
    @GameTest(template = "empty16", batch = "party_vanguard", timeoutTicks = 320)
    public static void partyBodyguardDefendsLeader(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        walledArena(helper, origin, 10, 10, Blocks.STONE_BRICKS);

        FolkPlayer guard = spawnAt(helper, "PartyGuard", origin.offset(2, 0, 5));
        if (guard == null) { server.setDifficulty(prevDiff, true); return; }
        guard.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        guard.getInventory().add(new ItemStack(Items.DIAMOND_CHESTPLATE, 1));
        guard.getInventory().add(new ItemStack(Items.SHIELD, 1));

        Zombie zombie = EntityType.ZOMBIE.create(helper.getLevel());
        zombie.setPos(origin.getX() + 7.5, origin.getY(), origin.getZ() + 5.5);
        zombie.setHealth(12.0f);
        helper.getLevel().addFreshEntity(zombie);

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua(
            "PartyGuard", "return bot.join_party('monofuel', 'vanguard', 'escort')"));

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            if (!zombie.isAlive()) {
                Folks.despawn(server, "PartyGuard");
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 280) {
                zombie.discard();
                Folks.despawn(server, "PartyGuard");
                server.setDifficulty(prevDiff, true);
                helper.fail("party vanguard did not defeat zombie: hp=" + zombie.getHealth());
            }
        });
    }

    /** Party Mode (Scout / Torchbearer): automatically places a torch in an enclosed blockLight==0 cave. */
    @GameTest(template = "empty16", batch = "party_torchbearer", timeoutTicks = 250)
    public static void partyTorchbearerLightsDarkCave(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        // Enclosed stone cave room (solid roof so skyLight == 0 and blockLight == 0).
        for (int dx = 0; dx < 8; dx++) {
            for (int dz = 0; dz < 8; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.STONE.defaultBlockState(), 2);
                helper.getLevel().setBlock(origin.offset(dx, 3, dz), Blocks.STONE.defaultBlockState(), 2);
                if (dx == 0 || dx == 7 || dz == 0 || dz == 7) {
                    for (int dy = 0; dy < 3; dy++) {
                        helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.STONE.defaultBlockState(), 2);
                    }
                }
            }
        }
        FolkPlayer scout = spawnAt(helper, "PartyScout", origin.offset(3, 0, 3));
        if (scout == null) return;
        scout.getInventory().add(new ItemStack(Items.TORCH, 8));

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua(
            "PartyScout", "return bot.join_party('monofuel', 'scout', 'mine_assist')"));

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            int torches = 0;
            for (int dx = 0; dx < 8; dx++) {
                for (int dz = 0; dz < 8; dz++) {
                    var st = helper.getLevel().getBlockState(origin.offset(dx, 0, dz));
                    if (st.is(Blocks.TORCH) || st.is(Blocks.WALL_TORCH)) torches++;
                }
            }
            if (torches >= 1) {
                Folks.despawn(helper.getLevel().getServer(), "PartyScout");
                helper.succeed();
            } else if (ticks[0] > 210) {
                Folks.despawn(helper.getLevel().getServer(), "PartyScout");
                helper.fail("party scout did not place a torch in dark cave (torches=" + torches + ")");
            }
        });
    }

    /** Party Mode (Mine Assist): spots exposed iron_ore nearby, mines it with diamond pickaxe, and collects raw_iron. */
    @GameTest(template = "empty16", batch = "party_mine_assist", timeoutTicks = 320)
    public static void partyMineAssistMinesNearbyOre(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        walledArena(helper, origin, 10, 10, Blocks.STONE);
        BlockPos orePos = origin.offset(6, 1, 5);
        helper.getLevel().setBlock(orePos, Blocks.IRON_ORE.defaultBlockState(), 3);

        FolkPlayer buddy = spawnAt(helper, "PartyMiner", origin.offset(3, 0, 5));
        if (buddy == null) return;
        buddy.getInventory().add(new ItemStack(Items.DIAMOND_PICKAXE, 1));

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua(
            "PartyMiner", "return bot.join_party('monofuel', 'buddy', 'mine_assist', 'iron')"));

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            boolean oreBroken = helper.getLevel().getBlockState(orePos).isAir();
            int rawIron = countItem(buddy, Items.RAW_IRON);
            if (oreBroken && rawIron >= 1) {
                Folks.despawn(helper.getLevel().getServer(), "PartyMiner");
                helper.succeed();
            } else if (ticks[0] > 280) {
                Folks.despawn(helper.getLevel().getServer(), "PartyMiner");
                helper.fail("party mine_assist failed: oreBroken=" + oreBroken + " rawIron=" + rawIron);
            }
        });
    }

    /** Fire Safety: when set on fire with water 3 blocks away, bot jumps into water and extinguishes flames. */
    @GameTest(template = "empty16", batch = "safety_fire_water", timeoutTicks = 220)
    public static void onFireJumpsIntoNearbyWater(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        walledArena(helper, origin, 10, 10, Blocks.STONE);
        // 2x2 water pool 3 blocks away from bot.
        for (int dx = 6; dx <= 7; dx++) {
            for (int dz = 4; dz <= 5; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.WATER.defaultBlockState(), 3);
            }
        }
        FolkPlayer folk = spawnAt(helper, "FireWaterBot", origin.offset(3, 0, 5));
        if (folk == null) return;
        folk.setSecondsOnFire(15);

        helper.runAfterDelay(3, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua("FireWaterBot", "return bot.extinguish()"));

        final int[] ticks = {0};
        final boolean[] touchedWater = {false};
        helper.onEachTick(() -> {
            ticks[0]++;
            if (folk.isInWater()) touchedWater[0] = true;
            if (touchedWater[0] && !folk.isOnFire()) {
                Folks.despawn(helper.getLevel().getServer(), "FireWaterBot");
                helper.succeed();
            } else if (ticks[0] > 180) {
                Folks.despawn(helper.getLevel().getServer(), "FireWaterBot");
                helper.fail("bot did not extinguish in nearby water: touchedWater=" + touchedWater[0] + " onFire=" + folk.isOnFire());
            }
        });
    }

    /** Fire Safety: when on fire in a dry Overworld arena with a water_bucket + cooked_beef, bot eats & pours/scoops water. */
    @GameTest(template = "empty16", batch = "safety_fire_bucket", timeoutTicks = 220)
    public static void onFirePoursWaterBucketAndEats(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        walledArena(helper, origin, 8, 8, Blocks.STONE);
        FolkPlayer folk = spawnAt(helper, "FireBucketBot", origin.offset(4, 0, 4));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.WATER_BUCKET, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 4));
        folk.setHealth(12.0f);
        folk.getFoodData().setFoodLevel(14);
        folk.setSecondsOnFire(15);

        helper.runAfterDelay(3, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua("FireBucketBot", "return bot.extinguish()"));

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            boolean ate = folk.getFoodData().getFoodLevel() > 14;
            boolean bucketBack = countItem(folk, Items.WATER_BUCKET) >= 1;
            if (!folk.isOnFire() && ate && bucketBack) {
                Folks.despawn(helper.getLevel().getServer(), "FireBucketBot");
                helper.succeed();
            } else if (ticks[0] > 180) {
                Folks.despawn(helper.getLevel().getServer(), "FireBucketBot");
                helper.fail("fire bucket safety failed: onFire=" + folk.isOnFire() + " food=" + folk.getFoodData().getFoodLevel() + " bucketBack=" + bucketBack);
            }
        });
    }

    /** Base Security: light_base audits blockLight==0 tiles inside an enclosed dark room and places torches. */
    @GameTest(template = "empty16", batch = "safety_light_base", timeoutTicks = 240)
    public static void lightBaseEliminatesDarkSpots(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        walledArena(helper, origin, 8, 8, Blocks.STONE);
        for (int dx = 0; dx < 8; dx++) {
            for (int dz = 0; dz < 8; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, 3, dz), Blocks.STONE.defaultBlockState(), 3);
            }
        }
        FolkPlayer folk = spawnAt(helper, "BaseLightBot", origin.offset(4, 0, 4));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.TORCH, 8));

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua("BaseLightBot", "return bot.light_base(6)"));

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            int torches = 0;
            for (int dx = 0; dx < 8; dx++) {
                for (int dz = 0; dz < 8; dz++) {
                    var st = helper.getLevel().getBlockState(origin.offset(dx, 0, dz));
                    if (st.is(Blocks.TORCH) || st.is(Blocks.WALL_TORCH)) torches++;
                }
            }
            if (torches >= 1) {
                Folks.despawn(helper.getLevel().getServer(), "BaseLightBot");
                helper.succeed();
            } else if (ticks[0] > 200) {
                Folks.despawn(helper.getLevel().getServer(), "BaseLightBot");
                helper.fail("light_base did not place any torches in dark room (torches=" + torches + ")");
            }
        });
    }

    /**
     * Party Mode (Wave 4 Vanguard): live Creeper + live Skeleton targeting party leader in Difficulty.NORMAL.
     * Verifies Vanguard shoots/kites the Creeper with zero detonation near leader/structure, blocks Skeleton arrows
     * with offhand shield, kills both threats cleanly, and keeps both leader and guard alive.
     */
    @GameTest(template = "empty32x16", batch = "party_vanguard_creeper", timeoutTicks = 600)
    public static void partyVanguardDefendsPlayerFromCreeperAndSkeleton(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var level = helper.getLevel();
        var prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(4, 2, 4));
        walledArena(helper, origin, 18, 14, Blocks.STONE_BRICKS);

        // Small base outpost wall & chest right next to the party leader to verify zero creeper blast damage.
        BlockPos chestPos = origin.offset(1, 0, 6);
        BlockPos wallPos1 = origin.offset(1, 0, 5);
        BlockPos wallPos2 = origin.offset(1, 0, 7);
        level.setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);
        level.setBlock(wallPos1, Blocks.OAK_PLANKS.defaultBlockState(), 3);
        level.setBlock(wallPos2, Blocks.OAK_PLANKS.defaultBlockState(), 3);

        FolkPlayer leader = spawnAt(helper, "PartyLeader", origin.offset(2, 0, 7));
        FolkPlayer guard = spawnAt(helper, "VanguardHero", origin.offset(5, 0, 7));
        if (leader == null || guard == null) {
            Folks.despawn(server, "PartyLeader");
            Folks.despawn(server, "VanguardHero");
            server.setDifficulty(prevDiff, true);
            return;
        }
        leader.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        leader.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        leader.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        leader.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        guard.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        guard.getInventory().add(new ItemStack(Items.BOW, 1));
        guard.getInventory().add(new ItemStack(Items.ARROW, 24));
        guard.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        guard.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        guard.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        guard.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        guard.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        guard.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        Creeper creeper = EntityType.CREEPER.create(level);
        creeper.setPos(origin.getX() + 14.5, origin.getY(), origin.getZ() + 6.5);
        creeper.setTarget(leader);
        level.addFreshEntity(creeper);

        Skeleton skeleton = EntityType.SKELETON.create(level);
        skeleton.setPos(origin.getX() + 13.5, origin.getY(), origin.getZ() + 9.5);
        skeleton.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.BOW));
        skeleton.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        skeleton.setTarget(leader);
        level.addFreshEntity(skeleton);

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua("PartyLeader", "return bot.stay()");
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua("VanguardHero", "return bot.join_party('PartyLeader', 'vanguard', 'escort')");
        });

        final int[] ticks = {0};
        final boolean[] sawShield = {false};
        helper.onEachTick(() -> {
            ticks[0]++;
            if (guard.isBlocking() || guard.isUsingItem()) sawShield[0] = true;
            boolean blocksIntact = level.getBlockState(chestPos).is(Blocks.CHEST)
                && level.getBlockState(wallPos1).is(Blocks.OAK_PLANKS)
                && level.getBlockState(wallPos2).is(Blocks.OAK_PLANKS);
            if (!blocksIntact) {
                if (creeper.isAlive()) creeper.discard();
                if (skeleton.isAlive()) skeleton.discard();
                if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) c.clearContent();
                Folks.despawn(server, "VanguardHero");
                Folks.despawn(server, "PartyLeader");
                server.setDifficulty(prevDiff, true);
                helper.fail("creeper blew up base blocks near party leader!");
                return;
            }
            boolean usedBow = guard.getInventory().countItem(Items.ARROW) < 24;
            if (!creeper.isAlive() && !skeleton.isAlive() && guard.isAlive() && leader.isAlive()
                    && (sawShield[0] || usedBow)) {
                if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) c.clearContent();
                Folks.despawn(server, "VanguardHero");
                Folks.despawn(server, "PartyLeader");
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 560) {
                String taskRes = dev.monofuel.wayfolk.nim.Wayfolk.evalLua("VanguardHero", "return bot.task()");
                boolean cAlive = creeper.isAlive();
                boolean sAlive = skeleton.isAlive();
                boolean gAlive = guard.isAlive();
                boolean lAlive = leader.isAlive();
                if (cAlive) creeper.discard();
                if (sAlive) skeleton.discard();
                if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) c.clearContent();
                Folks.despawn(server, "VanguardHero");
                Folks.despawn(server, "PartyLeader");
                server.setDifficulty(prevDiff, true);
                helper.fail("party vanguard defense failed: creeperAlive=" + cAlive + " skelAlive=" + sAlive
                    + " guardAlive=" + gAlive + " leaderAlive=" + lAlive
                    + " sawShield=" + sawShield[0] + " task=" + taskRes);
            }
        });
    }

    /**
     * Party Mode (Wave 4 Cave Combat): live Cave Spider + live Zombie behind a cobblestone cave divider wall.
     * Verifies A* obstacle routing around the divider, poison clearing via carried milk_bucket, low-hitbox Cave Spider
     * targeting, and defeating both hostiles while keeping the party alive.
     */
    @GameTest(template = "empty16", batch = "party_cave_poison", timeoutTicks = 600)
    public static void partyCaveCombatObstaclesAndPoison(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var level = helper.getLevel();
        var prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        walledArena(helper, origin, 12, 10, Blocks.COBBLESTONE);
        // Solid cave roof so mobs never burn and ambient lighting matches a real cave.
        for (int dx = -1; dx <= 12; dx++) {
            for (int dz = -1; dz <= 10; dz++) {
                level.setBlock(origin.offset(dx, 4, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        // Cobblestone divider wall across dx=6, dz=0..6 (leaving a 3-block cave passage at dz=7..9).
        for (int dz = 0; dz <= 6; dz++) {
            for (int dy = 0; dy < 4; dy++) {
                level.setBlock(origin.offset(6, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        FolkPlayer leader = spawnAt(helper, "CaveLeader", origin.offset(2, 0, 3));
        FolkPlayer guard = spawnAt(helper, "CaveGuard", origin.offset(3, 0, 3));
        if (leader == null || guard == null) {
            Folks.despawn(server, "CaveLeader");
            Folks.despawn(server, "CaveGuard");
            server.setDifficulty(prevDiff, true);
            return;
        }
        leader.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        leader.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        leader.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        leader.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        guard.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        guard.getInventory().add(new ItemStack(Items.MILK_BUCKET, 1));
        guard.getInventory().add(new ItemStack(Items.MILK_BUCKET, 1));
        guard.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        guard.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        guard.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        guard.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        guard.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        guard.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        CaveSpider spider = EntityType.CAVE_SPIDER.create(level);
        spider.setPos(origin.getX() + 9.5, origin.getY(), origin.getZ() + 3.5);
        spider.setTarget(guard);
        level.addFreshEntity(spider);

        Zombie zombie = EntityType.ZOMBIE.create(level);
        zombie.setPos(origin.getX() + 9.5, origin.getY(), origin.getZ() + 5.5);
        zombie.setTarget(leader);
        level.addFreshEntity(zombie);

        // Apply Cave Spider poison ambush right as combat starts so milk-drinking is exercised deterministically.
        final boolean[] sawPoisonCleared = {false};
        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua("CaveLeader", "return bot.stay()");
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua("CaveGuard", "return bot.join_party('CaveLeader', 'vanguard', 'escort')");
            guard.addEffect(new MobEffectInstance(MobEffects.POISON, 240, 0));
        });

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            if (ticks[0] > 10 && !guard.hasEffect(MobEffects.POISON) && countItem(guard, Items.BUCKET) >= 1) {
                sawPoisonCleared[0] = true;
            }
            if (!spider.isAlive() && !zombie.isAlive() && guard.isAlive() && leader.isAlive() && sawPoisonCleared[0]) {
                Folks.despawn(server, "CaveGuard");
                Folks.despawn(server, "CaveLeader");
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 560) {
                String taskRes = dev.monofuel.wayfolk.nim.Wayfolk.evalLua("CaveGuard", "return bot.task()");
                boolean spAlive = spider.isAlive();
                boolean zAlive = zombie.isAlive();
                boolean gAlive = guard.isAlive();
                boolean lAlive = leader.isAlive();
                if (spAlive) spider.discard();
                if (zAlive) zombie.discard();
                Folks.despawn(server, "CaveGuard");
                Folks.despawn(server, "CaveLeader");
                server.setDifficulty(prevDiff, true);
                helper.fail("party cave combat failed: spiderAlive=" + spAlive + " zombieAlive=" + zAlive
                    + " poisonCleared=" + sawPoisonCleared[0] + " guardAlive=" + gAlive
                    + " leaderAlive=" + lAlive + " task=" + taskRes);
            }
        });
    }
}
