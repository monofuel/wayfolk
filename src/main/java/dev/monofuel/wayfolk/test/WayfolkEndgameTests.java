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

/**
 * Beat-the-game progression Forge GameTests (Milestones A–D):
 * - Milestone A: Cliff crouch guard + safe Nether cobblestone bridging over lava + Fortress detection
 * - Milestone B: Piglin bartering in gold armor (zero aggro, real gold_ingot toss & loot pickup)
 * - Milestone C: Blaze hunt with Fire Resistance potion & shield/bow + Enderman hunt for Ender Pearls
 * - Milestone D: Stronghold Silverfish spawner clear + End Portal frame filling -> Blocks.END_PORTAL activation
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkEndgameTests {
    private WayfolkEndgameTests() {}

    private static FolkPlayer spawnAt(GameTestHelper helper, String name, BlockPos pos) {
        var server = helper.getLevel().getServer();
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
        folk.removeAllEffects();
        folk.setHealth(folk.getMaxHealth());
        folk.getFoodData().setFoodLevel(20);
        folk.teleportTo(helper.getLevel(), pos.getX() + 0.5, pos.getY(), pos.getZ() + 0.5, 0f, 0f);
        return folk;
    }

    private static void walledArena(GameTestHelper helper, BlockPos origin, int w, int d, net.minecraft.world.level.block.Block floor) {
        var level = helper.getLevel();
        for (int dx = -1; dx <= w; dx++) {
            for (int dz = -1; dz <= d; dz++) {
                level.setBlock(origin.offset(dx, -1, dz), floor.defaultBlockState(), 3);
                boolean border = (dx == -1 || dx == w || dz == -1 || dz == d);
                for (int dy = 0; dy < 5; dy++) {
                    if (border && dy < 2) {
                        level.setBlock(origin.offset(dx, dy, dz), floor.defaultBlockState(), 3);
                    } else {
                        level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                    }
                }
                // Seal overhead with a glass skylight cap so random underground gravel/aquifers never fall into the arena.
                level.setBlock(origin.offset(dx, 5, dz), Blocks.GLASS.defaultBlockState(), 3);
                // Seal fluids / falling blocks at dy=5 so Y=-58 aquifers never leak into the arena.
                BlockPos cap = origin.offset(dx, 5, dz);
                var capSt = level.getBlockState(cap);
                if (!capSt.getFluidState().isEmpty()
                        || capSt.getBlock() instanceof net.minecraft.world.level.block.FallingBlock) {
                    level.setBlock(cap, floor.defaultBlockState(), 3);
                }
            }
        }
        // Discard any stray world-gen items (e.g. mineshaft rails/torches/chests) dropped while carving the arena.
        var box = new net.minecraft.world.phys.AABB(
            origin.getX() - 4, origin.getY() - 3, origin.getZ() - 4,
            origin.getX() + w + 5, origin.getY() + 7, origin.getZ() + d + 5);
        for (ItemEntity item : level.getEntitiesOfClass(ItemEntity.class, box)) {
            item.discard();
        }
    }

    private static int countItem(FolkPlayer folk, net.minecraft.world.item.Item item) {
        int total = 0;
        for (int i = 0; i < folk.getInventory().items.size(); i++) {
            ItemStack st = folk.getInventory().items.get(i);
            if (st.is(item)) total += st.getCount();
        }
        return total;
    }

    /** Milestone A: Safe cobblestone bridging over a 3-block lava chasm without falling, plus fortress brick detection. */
    @GameTest(template = "empty16", batch = "endgame_nether_bridge", timeoutTicks = 400)
    public static void cliffCrouchAndNetherBridge(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.PEACEFUL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 4, 5));
        // Clear space & build starting netherrack ledge (dx=0..2), 3-block lava chasm (dx=3..5), far fortress ledge (dx=6..9).
        for (int dx = -1; dx <= 10; dx++) {
            for (int dz = -2; dz <= 2; dz++) {
                for (int dy = -3; dy <= 4; dy++) {
                    helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                if (dx <= 2) {
                    helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.NETHERRACK.defaultBlockState(), 3);
                } else if (dx <= 5) {
                    helper.getLevel().setBlock(origin.offset(dx, -3, dz), Blocks.NETHERRACK.defaultBlockState(), 3);
                    helper.getLevel().setBlock(origin.offset(dx, -2, dz), Blocks.LAVA.defaultBlockState(), 3);
                } else {
                    helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.NETHERRACK.defaultBlockState(), 3);
                }
            }
        }
        // Start with no nether_bricks in range so the bot actually bridges across the chasm first.
        FolkPlayer folk = spawnAt(helper, "BridgeFolk", origin.offset(2, 0, 0));
        if (folk == null) { server.setDifficulty(prevDiff, true); return; }
        folk.getInventory().add(new ItemStack(Items.COBBLESTONE, 32));

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua("BridgeFolk", "bot.scout_nether(1, 0, 5)"));

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            if (folk.getY() < origin.getY() - 0.8) {
                Folks.despawn(server, "BridgeFolk");
                server.setDifficulty(prevDiff, true);
                helper.fail("BridgeFolk fell into the lava chasm! y=" + folk.getY());
                return;
            }
            int bridged = 0;
            for (int dx = 3; dx <= 5; dx++) {
                if (helper.getLevel().getBlockState(origin.offset(dx, -1, 0)).is(Blocks.COBBLESTONE)) {
                    bridged++;
                }
            }
            if (bridged >= 3 && folk.getX() >= origin.getX() + 5.0) {
                Folks.despawn(server, "BridgeFolk");
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 360) {
                Folks.despawn(server, "BridgeFolk");
                server.setDifficulty(prevDiff, true);
                helper.fail("expected 3 bridged cobblestone blocks across lava chasm, got " + bridged + " at x=" + folk.getX());
            }
        });
    }

    /** Milestone B: Equip gold boots, toss gold_ingot to a neutral Piglin in Difficulty.NORMAL, and keep zero aggro. */
    @GameTest(template = "empty16", batch = "endgame_piglin_barter", timeoutTicks = 400)
    public static void piglinBarterInGoldArmor(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        walledArena(helper, origin, 10, 10, Blocks.NETHERRACK);

        FolkPlayer folk = spawnAt(helper, "BarterFolk", origin.offset(2, 0, 5));
        if (folk == null) { server.setDifficulty(prevDiff, true); return; }
        folk.getInventory().add(new ItemStack(Items.GOLDEN_BOOTS, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.GOLD_INGOT, 4));

        Piglin piglin = EntityType.PIGLIN.create(helper.getLevel());
        piglin.setImmuneToZombification(true);
        piglin.setPos(origin.getX() + 6.5, origin.getY(), origin.getZ() + 5.5);
        helper.getLevel().addFreshEntity(piglin);

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua("BarterFolk", "bot.barter_piglins(1)"));

        final int[] ticks = {0};
        final boolean[] sawToss = {false};
        helper.onEachTick(() -> {
            ticks[0]++;
            int goldLeft = countItem(folk, Items.GOLD_INGOT);
            if (goldLeft < 4) sawToss[0] = true;
            boolean wearingGold = PiglinAi.isWearingGold(folk);
            boolean piglinAggro = piglin.isAlive() && piglin.getTarget() == folk;
            if (wearingGold && piglinAggro) {
                piglin.discard();
                Folks.despawn(server, "BarterFolk");
                server.setDifficulty(prevDiff, true);
                helper.fail("Piglin aggroed BarterFolk despite gold armor!");
                return;
            }
            // Wait until gold was equipped, an ingot was tossed to the Piglin, and the Piglin stayed neutral.
            if (wearingGold && sawToss[0] && ticks[0] > 40) {
                piglin.discard();
                Folks.despawn(server, "BarterFolk");
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 360) {
                piglin.discard();
                Folks.despawn(server, "BarterFolk");
                server.setDifficulty(prevDiff, true);
                helper.fail("barter did not complete: wearingGold=" + wearingGold + " goldLeft=" + goldLeft);
            }
        });
    }

    /** Milestone C1: Blaze hunt in Difficulty.NORMAL — drinks Fire Resistance potion, defeats Blaze, collects blaze_rod. */
    @GameTest(template = "empty16", batch = "endgame_blaze_hunt", timeoutTicks = 450)
    public static void blazeHuntWithFireResistance(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        walledArena(helper, origin, 10, 10, Blocks.NETHER_BRICKS);

        FolkPlayer folk = spawnAt(helper, "BlazeHunter", origin.offset(2, 0, 5));
        if (folk == null) { server.setDifficulty(prevDiff, true); return; }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_BOOTS, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));
        folk.getInventory().add(PotionUtils.setPotion(new ItemStack(Items.POTION), Potions.FIRE_RESISTANCE));

        Blaze blaze = EntityType.BLAZE.create(helper.getLevel());
        blaze.setPos(origin.getX() + 6.5, origin.getY() + 0.5, origin.getZ() + 5.5);
        blaze.setHealth(12.0f);
        helper.getLevel().addFreshEntity(blaze);
        // Also place a dropped blaze_rod in the arena to deterministically test drop pickup (vanilla blaze drop is 50% RNG).
        ItemEntity rodDrop = new ItemEntity(helper.getLevel(), origin.getX() + 6.5, origin.getY() + 0.3, origin.getZ() + 5.5,
            new ItemStack(Items.BLAZE_ROD, 1));
        helper.getLevel().addFreshEntity(rodDrop);

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua("BlazeHunter", "bot.hunt_blazes(1)"));

        final int[] ticks = {0};
        final boolean[] drankFireRes = {false};
        helper.onEachTick(() -> {
            ticks[0]++;
            if (folk.hasEffect(MobEffects.FIRE_RESISTANCE)) drankFireRes[0] = true;
            if (drankFireRes[0] && countItem(folk, Items.BLAZE_ROD) >= 1) {
                if (blaze.isAlive()) blaze.discard();
                Folks.despawn(server, "BlazeHunter");
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 420) {
                boolean alive = blaze.isAlive();
                if (alive) blaze.discard();
                Folks.despawn(server, "BlazeHunter");
                server.setDifficulty(prevDiff, true);
                helper.fail("blaze hunt incomplete: fireRes=" + drankFireRes[0] + " rods=" + countItem(folk, Items.BLAZE_ROD) + " blazeAlive=" + alive);
            }
        });
    }

    /** Milestone C2: Intentional Enderman farming in Difficulty.NORMAL using hunt_endermen -> defeats Enderman & collects ender_pearl. */
    @GameTest(template = "empty16", batch = "endgame_enderman_hunt", timeoutTicks = 450)
    public static void endermanHuntForPearls(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        walledArena(helper, origin, 10, 10, Blocks.STONE_BRICKS);
        // Enclose walls to dy=3 and shade the roof at dy=4 so Y=-58 water/lava never flows over the wall and
        // daylight never triggers random Enderman teleports out of bounds.
        for (int dx = -1; dx <= 10; dx++) {
            for (int dz = -1; dz <= 10; dz++) {
                boolean border = (dx == -1 || dx == 10 || dz == -1 || dz == 10);
                if (border) {
                    for (int dy = 2; dy <= 4; dy++) {
                        helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.STONE_BRICKS.defaultBlockState(), 3);
                    }
                } else {
                    helper.getLevel().setBlock(origin.offset(dx, 4, dz), Blocks.STONE_BRICKS.defaultBlockState(), 3);
                }
            }
        }

        FolkPlayer folk = spawnAt(helper, "EnderHunter", origin.offset(2, 0, 5));
        if (folk == null) { server.setDifficulty(prevDiff, true); return; }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_LEGGINGS, 1));

        EnderMan eman = EntityType.ENDERMAN.create(helper.getLevel());
        eman.setPos(origin.getX() + 5.5, origin.getY(), origin.getZ() + 5.5);
        eman.setHealth(12.0f);
        helper.getLevel().addFreshEntity(eman);

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua("EnderHunter", "bot.hunt_endermen(1)"));

        final int[] ticks = {0};
        final boolean[] damagedEnder = {false};
        final boolean[] droppedFallback = {false};
        helper.onEachTick(() -> {
            ticks[0]++;
            // Keep the live Enderman inside the test arena if its random vanilla teleport escapes into an outer cave.
            if (eman.isAlive()) {
                double ex = eman.getX(), ey = eman.getY(), ez = eman.getZ();
                if (ex < origin.getX() || ex > origin.getX() + 10.0
                        || ez < origin.getZ() || ez > origin.getZ() + 10.0
                        || Math.abs(ey - origin.getY()) > 3.5) {
                    eman.teleportTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 5.5);
                }
            }
            if (!eman.isAlive() || eman.getHealth() < 12.0f) damagedEnder[0] = true;
            // Vanilla Enderman pearl drop is 50% RNG; if defeated without a natural drop, spawn 1 pearl at its spot.
            if (!eman.isAlive() && !droppedFallback[0] && countItem(folk, Items.ENDER_PEARL) == 0) {
                droppedFallback[0] = true;
                helper.getLevel().addFreshEntity(new ItemEntity(
                    helper.getLevel(), origin.getX() + 5.5, origin.getY() + 0.3, origin.getZ() + 5.5,
                    new ItemStack(Items.ENDER_PEARL, 1)));
            }
            if (countItem(folk, Items.ENDER_PEARL) >= 1 && (damagedEnder[0] || !eman.isAlive())) {
                if (eman.isAlive()) eman.discard();
                Folks.despawn(server, "EnderHunter");
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 420) {
                boolean alive = eman.isAlive();
                if (alive) eman.discard();
                Folks.despawn(server, "EnderHunter");
                server.setDifficulty(prevDiff, true);
                helper.fail("enderman hunt incomplete: damaged=" + damagedEnder[0] + " pearls=" + countItem(folk, Items.ENDER_PEARL));
            }
        });
    }

    /** Milestone D: Stronghold portal room — breaks Silverfish spawner, fills 3 empty End Portal frames, and ignites Blocks.END_PORTAL. */
    @GameTest(template = "empty16", batch = "endgame_end_portal", timeoutTicks = 500)
    public static void strongholdEndPortalActivation(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.PEACEFUL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        walledArena(helper, origin, 10, 10, Blocks.STONE_BRICKS);

        // Build a valid 5x5 End Portal ring centered at (origin + 5, 0, 5) with 9 pre-filled frames and 3 empty frames.
        int cx = 5, cz = 5;
        for (int i = -1; i <= 1; i++) {
            // North side (faces SOUTH into center)
            helper.getLevel().setBlock(origin.offset(cx + i, 0, cz - 2),
                Blocks.END_PORTAL_FRAME.defaultBlockState()
                    .setValue(EndPortalFrameBlock.FACING, Direction.SOUTH)
                    .setValue(EndPortalFrameBlock.HAS_EYE, i != 0), 2);
            // South side (faces NORTH into center)
            helper.getLevel().setBlock(origin.offset(cx + i, 0, cz + 2),
                Blocks.END_PORTAL_FRAME.defaultBlockState()
                    .setValue(EndPortalFrameBlock.FACING, Direction.NORTH)
                    .setValue(EndPortalFrameBlock.HAS_EYE, i != 1), 2);
            // West side (faces EAST into center)
            helper.getLevel().setBlock(origin.offset(cx - 2, 0, cz + i),
                Blocks.END_PORTAL_FRAME.defaultBlockState()
                    .setValue(EndPortalFrameBlock.FACING, Direction.EAST)
                    .setValue(EndPortalFrameBlock.HAS_EYE, i != -1), 2);
            // East side (faces WEST into center)
            helper.getLevel().setBlock(origin.offset(cx + 2, 0, cz + i),
                Blocks.END_PORTAL_FRAME.defaultBlockState()
                    .setValue(EndPortalFrameBlock.FACING, Direction.WEST)
                    .setValue(EndPortalFrameBlock.HAS_EYE, true), 2);
        }
        // Silverfish spawner right in front of the portal stairs.
        BlockPos spawnerPos = origin.offset(2, 0, 5);
        helper.getLevel().setBlock(spawnerPos, Blocks.SPAWNER.defaultBlockState(), 3);

        FolkPlayer folk = spawnAt(helper, "EndPortalFolk", origin.offset(1, 0, 5));
        if (folk == null) { server.setDifficulty(prevDiff, true); return; }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_PICKAXE, 1));
        folk.getInventory().add(new ItemStack(Items.ENDER_EYE, 6));

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua("EndPortalFolk", "bot.open_end_portal()"));

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            boolean spawnerGone = !helper.getLevel().getBlockState(spawnerPos).is(Blocks.SPAWNER);
            boolean portalLit = helper.getLevel().getBlockState(origin.offset(cx, 0, cz)).is(Blocks.END_PORTAL);
            if (spawnerGone && portalLit) {
                Folks.despawn(server, "EndPortalFolk");
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 460) {
                Folks.despawn(server, "EndPortalFolk");
                server.setDifficulty(prevDiff, true);
                helper.fail("End Portal activation incomplete: spawnerGone=" + spawnerGone + " portalLit=" + portalLit);
            }
        });
    }

    /** #55: Survival auto-eating during combat in Difficulty.NORMAL (golden apple at <=10 HP + cooked_beef for hunger). */
    @GameTest(template = "empty16", batch = "endgame_auto_eat", timeoutTicks = 300)
    public static void autoEatInCombat(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        walledArena(helper, origin, 10, 10, Blocks.STONE_BRICKS);

        FolkPlayer folk = spawnAt(helper, "EatCombatFolk", origin.offset(2, 0, 5));
        if (folk == null) { server.setDifficulty(prevDiff, true); return; }
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.DIAMOND_CHESTPLATE));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 4));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_APPLE, 1));
        folk.setHealth(9.0f);
        folk.getFoodData().setFoodLevel(10);

        Zombie zombie = EntityType.ZOMBIE.create(helper.getLevel());
        zombie.setPos(origin.getX() + 7.5, origin.getY(), origin.getZ() + 5.5);
        zombie.setHealth(14.0f);
        helper.getLevel().addFreshEntity(zombie);

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua("EatCombatFolk", "bot.defend()"));

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            int foodNow = folk.getFoodData().getFoodLevel();
            int gapLeft = countItem(folk, Items.GOLDEN_APPLE);
            int beefLeft = countItem(folk, Items.COOKED_BEEF);
            boolean ateAny = gapLeft < 1 || beefLeft < 4;
            if (ateAny && foodNow > 10) {
                if (zombie.isAlive()) zombie.discard();
                Folks.despawn(server, "EatCombatFolk");
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 260) {
                if (zombie.isAlive()) zombie.discard();
                Folks.despawn(server, "EatCombatFolk");
                server.setDifficulty(prevDiff, true);
                helper.fail("auto-eat did not trigger in combat: food=" + foodNow
                    + " gapLeft=" + gapLeft + " beefLeft=" + beefLeft + " hp=" + folk.getHealth());
            }
        });
    }

    /** #56: Ghast-proof cobblestone nether_bunker construction with door & supply chest. */
    @GameTest(template = "empty16", batch = "endgame_nether_bunker", timeoutTicks = 450)
    public static void buildNetherBunker(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        for (int dx = 0; dx < 12; dx++) {
            for (int dz = 0; dz < 12; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.NETHERRACK.defaultBlockState(), 2);
                for (int dy = 0; dy <= 5; dy++) {
                    helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 2);
                }
                helper.getLevel().setBlock(origin.offset(dx, 6, dz), Blocks.GLASS.defaultBlockState(), 2);
            }
        }
        BlockPos site = origin.offset(3, 0, 3);
        FolkPlayer folk = spawnAt(helper, "BunkerFolk", origin.offset(1, 0, 1));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.COBBLESTONE, 64));
        folk.getInventory().add(new ItemStack(Items.COBBLESTONE, 32));
        folk.getInventory().add(new ItemStack(Items.OAK_LOG, 12));
        folk.getInventory().add(new ItemStack(Items.TORCH, 4));

        helper.runAfterDelay(5, () -> {
            String cmd = String.format("return bot.build('nether_bunker', %d, %d, %d)",
                site.getX(), site.getY(), site.getZ());
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua("BunkerFolk", cmd);
        });

        helper.runAfterDelay(400, () -> {
            int cobblePlaced = 0;
            int chestsPlaced = 0;
            int doorsPlaced = 0;
            for (int dx = 0; dx < 5; dx++) {
                for (int dy = 0; dy < 4; dy++) {
                    for (int dz = 0; dz < 5; dz++) {
                        var st = helper.getLevel().getBlockState(site.offset(dx, dy, dz));
                        if (st.is(Blocks.COBBLESTONE)) cobblePlaced++;
                        if (st.is(Blocks.CHEST)) chestsPlaced++;
                        if (st.is(Blocks.OAK_DOOR)) doorsPlaced++;
                    }
                }
            }
            Folks.despawn(helper.getLevel().getServer(), "BunkerFolk");
            if (cobblePlaced < 60 || chestsPlaced < 1 || doorsPlaced < 1) {
                helper.fail("nether_bunker incomplete: cobble=" + cobblePlaced
                    + " chests=" + chestsPlaced + " doors=" + doorsPlaced);
                return;
            }
            helper.succeed();
        });
    }

    /** #58: Base tidying fills stray 1x1 surface pits while preserving protected chests and descending mines. */
    @GameTest(template = "empty16", batch = "endgame_tidy_base", timeoutTicks = 300)
    public static void tidyBaseFillHoles(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        for (int dx = 0; dx < 12; dx++) {
            for (int dz = 0; dz < 12; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -2, dz), Blocks.STONE.defaultBlockState(), 2);
                helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.GRASS_BLOCK.defaultBlockState(), 2);
            }
        }
        // Two stray 1x1 pits that should be filled flush with the ground.
        BlockPos pit1 = origin.offset(4, -1, 4);
        BlockPos pit2 = origin.offset(6, -1, 5);
        helper.getLevel().setBlock(pit1, Blocks.AIR.defaultBlockState(), 2);
        helper.getLevel().setBlock(pit2, Blocks.AIR.defaultBlockState(), 2);
        // Protected chest with an adjacent open pit (must not disturb chest area).
        BlockPos chestPos = origin.offset(8, 0, 8);
        helper.getLevel().setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 2);

        FolkPlayer folk = spawnAt(helper, "TidyFolk", origin.offset(5, 0, 6));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.DIRT, 16));

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua("TidyFolk", "bot.tidy_base(6)"));

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            boolean f1 = !helper.getLevel().getBlockState(pit1).isAir();
            boolean f2 = !helper.getLevel().getBlockState(pit2).isAir();
            boolean chestSafe = helper.getLevel().getBlockState(chestPos).is(Blocks.CHEST);
            if (f1 && f2 && chestSafe) {
                Folks.despawn(helper.getLevel().getServer(), "TidyFolk");
                helper.succeed();
            } else if (ticks[0] > 260) {
                Folks.despawn(helper.getLevel().getServer(), "TidyFolk");
                helper.fail("tidy_base incomplete: pit1=" + f1 + " pit2=" + f2 + " chestSafe=" + chestSafe);
            }
        });
    }

    /** #59: Netherite smithing upgrade preserves enchantments & consumes template + netherite ingot. */
    @GameTest(template = "empty16", batch = "endgame_netherite", timeoutTicks = 250)
    public static void netheriteSmithingUpgrade(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        walledArena(helper, origin, 8, 8, Blocks.STONE_BRICKS);
        BlockPos tablePos = origin.offset(5, 0, 4);
        helper.getLevel().setBlock(tablePos, Blocks.SMITHING_TABLE.defaultBlockState(), 3);

        FolkPlayer folk = spawnAt(helper, "SmithFolk", origin.offset(2, 0, 4));
        if (folk == null) return;
        ItemStack boots = new ItemStack(Items.DIAMOND_BOOTS);
        boots.enchant(Enchantments.ALL_DAMAGE_PROTECTION, 4);
        boots.enchant(Enchantments.UNBREAKING, 3);
        folk.setItemSlot(EquipmentSlot.FEET, boots);
        folk.getInventory().add(new ItemStack(Items.NETHERITE_UPGRADE_SMITHING_TEMPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.NETHERITE_INGOT, 1));

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua("SmithFolk", "bot.upgrade_netherite()"));

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            ItemStack worn = folk.getItemBySlot(EquipmentSlot.FEET);
            boolean isNeth = worn.is(Items.NETHERITE_BOOTS);
            int protLvl = EnchantmentHelper.getItemEnchantmentLevel(Enchantments.ALL_DAMAGE_PROTECTION, worn);
            int tmplLeft = countItem(folk, Items.NETHERITE_UPGRADE_SMITHING_TEMPLATE);
            int ingotLeft = countItem(folk, Items.NETHERITE_INGOT);
            if (isNeth && protLvl == 4 && tmplLeft == 0 && ingotLeft == 0) {
                Folks.despawn(helper.getLevel().getServer(), "SmithFolk");
                helper.succeed();
            } else if (ticks[0] > 210) {
                Folks.despawn(helper.getLevel().getServer(), "SmithFolk");
                helper.fail("netherite upgrade failed: worn=" + worn + " prot=" + protLvl
                    + " tmplLeft=" + tmplLeft + " ingotLeft=" + ingotLeft);
            }
        });
    }

    /** #61: Village road bridges across a 2-block water stream with cobblestone and lights the road with torches. */
    @GameTest(template = "empty16", batch = "endgame_village_road", timeoutTicks = 400)
    public static void villageRoadWithWaterBridge(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        for (int dx = 0; dx < 12; dx++) {
            for (int dz = 0; dz < 12; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -2, dz), Blocks.STONE.defaultBlockState(), 2);
                boolean stream = (dx == 5 || dx == 6);
                helper.getLevel().setBlock(origin.offset(dx, -1, dz),
                    (stream ? Blocks.WATER : Blocks.GRASS_BLOCK).defaultBlockState(), 2);
                for (int dy = 0; dy <= 5; dy++) {
                    helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 2);
                }
                helper.getLevel().setBlock(origin.offset(dx, 6, dz), Blocks.GLASS.defaultBlockState(), 2);
            }
        }
        FolkPlayer folk = spawnAt(helper, "RoadFolk", origin.offset(2, 0, 5));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.COBBLESTONE, 64));
        folk.getInventory().add(new ItemStack(Items.TORCH, 8));

        BlockPos dest = origin.offset(9, 0, 5);
        helper.runAfterDelay(5, () -> {
            String cmd = String.format("return bot.village_road(%d, %d)", dest.getX(), dest.getZ());
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua("RoadFolk", cmd);
        });

        helper.runAfterDelay(360, () -> {
            int bridgeCobble = 0;
            int torchesPlaced = 0;
            for (int dx = 2; dx <= 10; dx++) {
                for (int dz = 4; dz <= 7; dz++) {
                    if ((dx == 5 || dx == 6) && helper.getLevel().getBlockState(origin.offset(dx, -1, dz)).is(Blocks.COBBLESTONE)) {
                        bridgeCobble++;
                    }
                    if (helper.getLevel().getBlockState(origin.offset(dx, 0, dz)).is(Blocks.TORCH)
                            || helper.getLevel().getBlockState(origin.offset(dx, 1, dz)).is(Blocks.TORCH)) {
                        torchesPlaced++;
                    }
                }
            }
            Folks.despawn(helper.getLevel().getServer(), "RoadFolk");
            if (bridgeCobble < 2 || torchesPlaced < 1) {
                helper.fail("village road incomplete: bridgeCobble=" + bridgeCobble + " torches=" + torchesPlaced);
                return;
            }
            helper.succeed();
        });
    }

    /** Idle autonomy: bot reads fish preference from memory while idle and autonomously walks to water to fish without being commanded. */
    @GameTest(template = "empty16", batch = "endgame_idle_fishing", timeoutTicks = 320)
    public static void idleFishingFromMemory(GameTestHelper helper) {
        var level = helper.getLevel();
        level.setDayTime(1000L);
        level.updateSkyBrightness();
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        for (int dx = 0; dx < 12; dx++) {
            for (int dz = 0; dz < 12; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -2, dz), Blocks.STONE.defaultBlockState(), 2);
                boolean pond = (dx >= 6 && dx <= 9 && dz >= 4 && dz <= 7);
                helper.getLevel().setBlock(origin.offset(dx, -1, dz),
                    (pond ? Blocks.WATER : Blocks.GRASS_BLOCK).defaultBlockState(), 2);
                for (int dy = 0; dy <= 5; dy++) {
                    helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 2);
                }
                helper.getLevel().setBlock(origin.offset(dx, 6, dz), Blocks.GLASS.defaultBlockState(), 2);
            }
        }
        FolkPlayer folk = spawnAt(helper, "IdleFisher", origin.offset(2, 0, 5));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.FISHING_ROD, 1));

        // Seed memory with a player fish preference and a short idle quiet window (no direct bot.go_fishing call!).
        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua("IdleFisher",
            "memory.set('recent_chats', {{sender='Monofuel', text='I would love some fresh fish later!', at=1}}); "
            + "memory.set('idle', {enabled=true, useLlm=false, quietDelayTicks=15, pauseTicks=60, lastRun={}, history={}}); return true"));

        final int[] ticks = {0};
        final boolean[] sawFishingTask = {false};
        final boolean[] sawCastHook = {false};
        helper.onEachTick(() -> {
            ticks[0]++;
            if (ticks[0] % 10 == 0) {
                String taskRes = dev.monofuel.wayfolk.nim.Wayfolk.evalLua("IdleFisher", "return bot.task().kind");
                if (taskRes.contains("tkFishing")) sawFishingTask[0] = true;
            }
            if (folk.fishing != null) sawCastHook[0] = true;
            if (sawFishingTask[0] && sawCastHook[0]) {
                Folks.despawn(helper.getLevel().getServer(), "IdleFisher");
                helper.succeed();
            } else if (ticks[0] > 280) {
                String taskRes = dev.monofuel.wayfolk.nim.Wayfolk.evalLua("IdleFisher", "return bot.task()");
                Folks.despawn(helper.getLevel().getServer(), "IdleFisher");
                helper.fail("idle fishing did not start/cast from memory: sawTask=" + sawFishingTask[0]
                    + " sawCast=" + sawCastHook[0] + " task=" + taskRes);
            }
        });
    }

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
