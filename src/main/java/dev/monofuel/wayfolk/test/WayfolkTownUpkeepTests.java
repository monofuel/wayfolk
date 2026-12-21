package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.enchantment.Enchantments;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.FenceGateBlock;
import net.minecraft.world.level.block.FarmBlock;
import net.minecraft.world.level.block.WallSignBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraft.world.phys.AABB;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Forge GameTests verifying connecting road construction (#15), on-demand
 * irrigated farm plot creation (#15), and base upkeep chest sign labeling (#8).
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkTownUpkeepTests {
    private WayfolkTownUpkeepTests() {}

    static void sharedSupplies(GameTestHelper helper, BlockPos chestPos) {
        var level = helper.getLevel();
        level.setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);
        var signPos = chestPos.west();
        level.setBlock(signPos, Blocks.OAK_WALL_SIGN.defaultBlockState().setValue(WallSignBlock.FACING, Direction.WEST), 3);
        if (level.getBlockEntity(signPos) instanceof SignBlockEntity sign) {
            sign.setText(sign.getFrontText().setMessage(0, net.minecraft.network.chat.Component.literal("Supplies")), true);
            sign.setChanged();
        }
    }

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
        folk.teleportTo(helper.getLevel(), pos.getX() + 0.5, pos.getY(), pos.getZ() + 0.5, 0f, 0f);
        return folk;
    }

    private static void flatFloor(GameTestHelper helper, BlockPos origin, int width, int depth) {
        var level = helper.getLevel();
        for (int dx = -3; dx <= width + 2; dx++) {
            for (int dz = -3; dz <= depth + 2; dz++) {
                boolean rim = (dx == -3 || dx == width + 2 || dz == -3 || dz == depth + 2);
                if (rim) {
                    for (int dy = -1; dy <= 8; dy++) {
                        BlockPos p = origin.offset(dx, dy, dz);
                        var st = level.getBlockState(p);
                        if (!st.getFluidState().isEmpty()
                                || st.getBlock() instanceof net.minecraft.world.level.block.FallingBlock) {
                            level.setBlock(p, Blocks.STONE.defaultBlockState(), 3);
                        }
                    }
                    continue;
                }
                level.setBlock(origin.offset(dx, -1, dz), Blocks.GRASS_BLOCK.defaultBlockState(), 3);
                for (int dy = 0; dy <= 7; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                // Transparent glass skylight cap at dy=8 prevents high-altitude gravel/water from falling into builds.
                level.setBlock(origin.offset(dx, 8, dz), Blocks.GLASS.defaultBlockState(), 3);
            }
        }
    }

    @GameTest(template = "empty16", batch = "gate_repair", timeoutTicks = 420)
    public static void repairRotatedGateInSurvival(GameTestHelper helper) {
        var origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 8, 7);
        var middle = origin.offset(4, 0, 3);
        var correct = Blocks.SPRUCE_FENCE_GATE.defaultBlockState().setValue(FenceGateBlock.FACING, Direction.WEST);
        var wrong = correct.setValue(FenceGateBlock.FACING, Direction.SOUTH);
        var level = helper.getLevel();
        level.setBlock(middle.north(), correct, 3);
        level.setBlock(middle, wrong, 3);
        level.setBlock(middle.south(), correct, 3);
        String name = "GateRepairFolk";
        var folk = spawnAt(helper, name, middle.west(3));
        folk.getInventory().setItem(0, new ItemStack(Items.IRON_AXE));
        var sawGateDrop = new boolean[1];
        helper.onEachTick(() -> {
            if (sawGateDrop[0] || !level.getBlockState(middle).isAir()) return;
            var drops = level.getEntitiesOfClass(ItemEntity.class, new AABB(middle).inflate(1),
                entity -> entity.getItem().is(Items.SPRUCE_FENCE_GATE));
            helper.assertTrue(drops.size() == 1 && drops.get(0).getItem().getCount() == 1,
                "The broken center gate must produce one real survival drop");
            // Keep vanilla pickup delay and inventory handling. Remove random launch offset and motion.
            var drop = drops.get(0);
            drop.setPos(middle.getX() + 0.25, middle.getY() + 0.15, middle.getZ() + 0.5);
            drop.setDeltaMovement(Vec3.ZERO);
            sawGateDrop[0] = true;
        });
        helper.runAfterDelay(5, () -> {
            var accepted = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                "memory.set('idle',{enabled=false}); return bot.tidy_base(12, 'gates')");
            if (accepted == null || !accepted.contains("true")) helper.fail("gate audit did not start: " + accepted);
        });
        helper.runAfterDelay(390, () -> {
            helper.fail("center gate " + level.getBlockState(middle) + " near " + folk.position()
                + " task=" + dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()"));
        });
        helper.succeedWhen(() -> {
            var center = level.getBlockState(middle);
            if (!center.is(Blocks.SPRUCE_FENCE_GATE) || center.getValue(FenceGateBlock.FACING) != Direction.WEST
                    || center.getValue(FenceGateBlock.OPEN)
                    || !sawGateDrop[0] || folk.getInventory().countItem(Items.SPRUCE_FENCE_GATE) != 0
                    || !level.getBlockState(middle.north()).equals(correct)
                    || !level.getBlockState(middle.south()).equals(correct)) {
                throw new net.minecraft.gametest.framework.GameTestAssertException("the center gate has not been repaired");
            }
            Folks.despawn(level.getServer(), name);
        });
    }

    @GameTest(template = "empty16", batch = "grass_farm_recovery", timeoutTicks = 900)
    public static void reTillGrassAboveAnIrrigatedBedPassage(GameTestHelper helper) {
        var origin = helper.absolutePos(new BlockPos(2, 3, 2));
        flatFloor(helper, origin, 9, 9);
        var level = helper.getLevel();
        var center = origin.offset(4, 0, 4);
        var gap = center.offset(-4, 0, -1);
        var wetSoil = Blocks.FARMLAND.defaultBlockState().setValue(FarmBlock.MOISTURE, 7);
        for (int x = -4; x <= 4; x++) {
            for (int z = -4; z <= 4; z++) {
                var cell = center.offset(x, 0, z);
                level.setBlock(cell.below(2), Blocks.DIRT.defaultBlockState(), 3);
                if (cell.equals(center)) {
                    level.setBlock(cell.below(), Blocks.WATER.defaultBlockState(), 3);
                } else if (cell.equals(gap)) {
                    level.setBlock(cell.below(), Blocks.GRASS_BLOCK.defaultBlockState(), 3);
                } else {
                    level.setBlock(cell.below(), wetSoil, 3);
                    level.setBlock(cell, Blocks.WHEAT.defaultBlockState(), 3);
                }
            }
        }
        for (int z = -1; z <= 1; z++) {
            level.setBlock(gap.offset(-1, -2, z), Blocks.DIRT.defaultBlockState(), 3);
            level.setBlock(gap.offset(0, -2, z), Blocks.AIR.defaultBlockState(), 3);
            level.setBlock(gap.offset(0, -3, z), Blocks.AIR.defaultBlockState(), 3);
        }
        level.setBlock(gap.below(5), Blocks.STONE.defaultBlockState(), 3);
        level.setBlock(gap.below(4), Blocks.TORCH.defaultBlockState(), 3);
        String name = "GrassRecoveryFolk";
        var folk = spawnAt(helper, name, gap.west(2));
        var hoe = new ItemStack(Items.IRON_HOE);
        folk.getInventory().setItem(12, hoe);
        folk.getInventory().setItem(1, new ItemStack(Items.WHEAT_SEEDS, 1));
        helper.runAfterDelay(5, () -> {
            String command = """
                memory.set('idle',{enabled=false})
                memory.set('basePlan',{farmBed={x=%d,y=%d,z=%d}})
                local previous = on_task_done
                on_task_done = function(kind,ok,message)
                  if kind == 'tkTendCrops' then farmResult = ok and 'verified' or message end
                  if previous then previous(kind,ok,message) end
                end
                return bot.tend_crops()
                """.formatted(center.getX(), center.getY(), center.getZ());
            helper.assertTrue("true".equals(dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, command)),
                "Crop tending did not start");
        });
        helper.succeedWhen(() -> {
            String result = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return farmResult or ''");
            if (!"verified".equals(result)) throw new net.minecraft.gametest.framework.GameTestAssertException(
                "Farm audit has not verified recovery: " + result);
            for (int x = -4; x <= 4; x++) {
                for (int z = -4; z <= 4; z++) {
                    if (x == 0 && z == 0) continue;
                    var cell = center.offset(x, 0, z);
                    helper.assertTrue(level.getBlockState(cell).is(Blocks.WHEAT)
                        && level.getBlockState(cell.below()).is(Blocks.FARMLAND), "Missing wheat at " + cell);
                }
            }
            helper.assertTrue(hoe.getDamageValue() == 1 && folk.getInventory().countItem(Items.WHEAT_SEEDS) == 0,
                "The repair did not use the carried hoe and one seed");
            helper.assertTrue(level.getBlockState(gap.below(2)).isAir()
                && level.getBlockState(gap.below(4)).is(Blocks.TORCH)
                && level.getBlockState(center.below()).is(Blocks.WATER), "The passage or irrigation changed");
            Folks.despawn(level.getServer(), name);
        });
    }

    @GameTest(template = "empty16", batch = "town", timeoutTicks = 300)
    public static void buildConnectingRoadInSurvival(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 10);
        // Provide the continuous subgrade required for a road over the empty template.
        for (int x = 1; x <= 10; x++) for (int z = 3; z <= 5; z++) {
            helper.getLevel().setBlock(origin.offset(x, -2, z), Blocks.DIRT.defaultBlockState(), 3);
        }
        // Place a protected oak plank block right next to the path to confirm preservation.
        BlockPos houseBlock = origin.offset(4, 0, 2);
        helper.getLevel().setBlock(houseBlock, Blocks.OAK_PLANKS.defaultBlockState(), 3);

        String name = "RoadFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(1, 0, 4));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.IRON_SHOVEL, 1));

        BlockPos start = origin.offset(2, 0, 4);
        BlockPos end = origin.offset(9, 0, 4);
        helper.runAfterDelay(5, () -> {
            String cmd = String.format("return bot.build_road(%d, %d, %d, %d)",
                start.getX(), start.getZ(), end.getX(), end.getZ());
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
            if (!"true".equals(res)) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("bot.build_road failed: " + res);
            }
        });

        helper.runAfterDelay(240, () -> {
            int pathBlocks = 0;
            for (int dx = 2; dx <= 9; dx++) {
                for (int dz = 4; dz <= 5; dz++) {
                    if (helper.getLevel().getBlockState(origin.offset(dx, -1, dz)).is(Blocks.DIRT_PATH)) {
                        pathBlocks++;
                    }
                }
            }
            boolean houseIntact = helper.getLevel().getBlockState(houseBlock).is(Blocks.OAK_PLANKS);
            Folks.despawn(helper.getLevel().getServer(), name);
            if (pathBlocks < 10 || !houseIntact) {
                helper.fail("road incomplete: pathBlocks=" + pathBlocks + " houseIntact=" + houseIntact);
                return;
            }
            helper.succeed();
        });
    }

    @GameTest(template = "empty16", batch = "town", timeoutTicks = 400)
    public static void buildIrrigatedFarmPlotInSurvival(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);
        BlockPos center = origin.offset(5, 0, 5);
        helper.getLevel().setBlock(center.below(), Blocks.WATER.defaultBlockState(), 3);
        helper.getLevel().setBlock(center.offset(-3, 0, -3), Blocks.TORCH.defaultBlockState(), 3);
        helper.getLevel().setBlock(center.offset(3, 0, -3), Blocks.TORCH.defaultBlockState(), 3);
        helper.getLevel().setBlock(center.offset(-3, 0, 3), Blocks.TORCH.defaultBlockState(), 3);
        helper.getLevel().setBlock(center.offset(3, 0, 3), Blocks.TORCH.defaultBlockState(), 3);

        String name = "FarmPlotFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, 0, 5));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.STONE_HOE, 1));
        folk.getInventory().add(new ItemStack(Items.WHEAT_SEEDS, 24));

        helper.runAfterDelay(5, () -> {
            String cmd = String.format("return bot.build_farm(%d, %d, %d)",
                center.getX(), center.getY(), center.getZ());
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
            if (!"true".equals(res)) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("bot.build_farm failed: " + res);
            }
        });

        helper.runAfterDelay(350, () -> {
            int farmland = 0;
            int wheat = 0;
            for (int dx = -2; dx <= 2; dx++) {
                for (int dz = -2; dz <= 2; dz++) {
                    if (dx == 0 && dz == 0) continue;
                    if (helper.getLevel().getBlockState(center.offset(dx, -1, dz)).is(Blocks.FARMLAND)) farmland++;
                    if (helper.getLevel().getBlockState(center.offset(dx, 0, dz)).is(Blocks.WHEAT)) wheat++;
                }
            }
            Folks.despawn(helper.getLevel().getServer(), name);
            if (farmland < 16 || wheat < 16) {
                helper.fail("farm plot incomplete: farmland=" + farmland + " wheat=" + wheat);
                return;
            }
            helper.succeed();
        });
    }

    @GameTest(template = "empty16", batch = "town", timeoutTicks = 1200)
    public static void properIrrigatedLit9x9FarmFromDryGrass(GameTestHelper helper) {
        var level = helper.getLevel();
        long prevTime = level.getDayTime();
        level.setDayTime(6000L);
        level.updateSkyBrightness();
        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        BlockPos center = origin.offset(6, 0, 6);
        // Realistic messy dry ground: NO pre-placed water, NO pre-placed torches, plus weeds, a shallow puddle, and dry farmland.
        level.setBlock(center.offset(1, 0, 0), Blocks.GRASS.defaultBlockState(), 3);
        level.setBlock(center.offset(-2, 0, 1), Blocks.DANDELION.defaultBlockState(), 3);
        level.setBlock(center.offset(2, -1, 2), Blocks.WATER.defaultBlockState(), 3);
        level.setBlock(center.offset(-1, -1, -1), Blocks.FARMLAND.defaultBlockState(), 3);
        level.setBlock(center.offset(-1, -1, 0), Blocks.FARMLAND.defaultBlockState(), 3);

        String name = "ProperFarmFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(1, 0, 6));
        if (folk == null) {
            level.setDayTime(prevTime);
            level.updateSkyBrightness();
            return;
        }
        folk.getInventory().add(new ItemStack(Items.IRON_HOE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_SHOVEL, 1));
        folk.getInventory().add(new ItemStack(Items.WATER_BUCKET, 1));
        folk.getInventory().add(new ItemStack(Items.WHEAT_SEEDS, 64));
        folk.getInventory().add(new ItemStack(Items.WHEAT_SEEDS, 24));
        folk.getInventory().add(new ItemStack(Items.DIRT, 16));
        folk.getInventory().add(new ItemStack(Items.TORCH, 12));

        helper.runAfterDelay(5, () -> {
            String cmd = String.format("return bot.build_farm(%d, %d, %d)",
                center.getX(), center.getY(), center.getZ());
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
            if (!"true".equals(res)) {
                Folks.despawn(level.getServer(), name);
                level.setDayTime(prevTime);
                level.updateSkyBrightness();
                helper.fail("bot.build_farm failed: " + res);
            }
        });

        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] < 40 || ticks[0] % 15 != 0) return;
            boolean hasCenterWater = level.getBlockState(center.below()).is(Blocks.WATER);
            int farmland = 0;
            int wheat = 0;
            for (int dx = -4; dx <= 4; dx++) {
                for (int dz = -4; dz <= 4; dz++) {
                    if (dx == 0 && dz == 0) continue;
                    if (level.getBlockState(center.offset(dx, -1, dz)).is(Blocks.FARMLAND)) farmland++;
                    if (level.getBlockState(center.offset(dx, 0, dz)).is(Blocks.WHEAT)) wheat++;
                }
            }
            int torches = 0;
            for (int dx = -5; dx <= 5; dx++) {
                for (int dz = -5; dz <= 5; dz++) {
                    if (Math.abs(dx) != 5 && Math.abs(dz) != 5) continue;
                    if (level.getBlockState(center.offset(dx, 0, dz)).is(Blocks.TORCH)) torches++;
                }
            }
            if (hasCenterWater && farmland >= 65 && wheat >= 65 && torches >= 6) {
                done[0] = true;
                Folks.despawn(level.getServer(), name);
                level.setDayTime(prevTime);
                level.updateSkyBrightness();
                helper.succeed();
                return;
            }
            if (ticks[0] >= 1170) {
                done[0] = true;
                Folks.despawn(level.getServer(), name);
                level.setDayTime(prevTime);
                level.updateSkyBrightness();
                helper.fail("proper 9x9 farm incomplete: centerWater=" + hasCenterWater
                    + " farmland=" + farmland + " wheat=" + wheat + " torches=" + torches);
            }
        });
    }

    @GameTest(template = "empty16", batch = "town", timeoutTicks = 250)
    public static void baseUpkeepLeavesUnmarkedChestUntilDirected(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 10, 10);
        BlockPos woodChest = origin.offset(4, 0, 4);
        helper.getLevel().setBlock(woodChest, Blocks.CHEST.defaultBlockState(), 3);
        if (helper.getLevel().getBlockEntity(woodChest) instanceof ChestBlockEntity c) {
            c.setItem(0, new ItemStack(Items.OAK_LOG, 32));
            c.setItem(1, new ItemStack(Items.OAK_PLANKS, 64));
            c.setChanged();
        }
        String name = "UpkeepFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, 0, 4));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.OAK_SIGN, 2));

        helper.runAfterDelay(5, () -> {
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.base_upkeep()");
            if (!"true".equals(res)) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("bot.base_upkeep failed: " + res);
            }
        });

        helper.runAfterDelay(75, () -> {
            if (helper.getLevel().getBlockEntity(woodChest.north()) instanceof SignBlockEntity
                    || folk.getInventory().countItem(Items.OAK_SIGN) != 2) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("upkeep claimed independent storage");
                return;
            }
            String label = "return bot.place_sign(" + woodChest.getX() + "," + woodChest.getY() + ","
                + woodChest.getZ() + ",'Wood','','','','chest')";
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, label);
        });
        helper.runAfterDelay(220, () -> {
            boolean foundWoodSign = false;
            for (int dx = -1; dx <= 1; dx++) {
                for (int dz = -1; dz <= 1; dz++) {
                    if (Math.abs(dx) + Math.abs(dz) != 1) continue;
                    if (helper.getLevel().getBlockEntity(woodChest.offset(dx, 0, dz)) instanceof SignBlockEntity sign) {
                        String line0 = sign.getFrontText().getMessage(0, false).getString();
                        if ("Wood".equals(line0)) foundWoodSign = true;
                    }
                }
            }
            Folks.despawn(helper.getLevel().getServer(), name);
            if (!foundWoodSign) {
                helper.fail("expected explicit placement of a 'Wood' sign on the unlabeled wood chest");
                return;
            }
            helper.succeed();
        });
    }

    @GameTest(template = "empty32x16", batch = "town_vault", timeoutTicks = 3600)
    public static void buildStoneStorageHall(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(6, 2, 6));
        flatFloor(helper, origin, 14, 14);
        BlockPos tablePos = origin.offset(-2, 0, 4);
        helper.getLevel().setBlock(tablePos, Blocks.CRAFTING_TABLE.defaultBlockState(), 3);

        String name = "VaultFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(-2, 0, 2));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.STONE, 64));
        folk.getInventory().add(new ItemStack(Items.STONE, 64));
        folk.getInventory().add(new ItemStack(Items.STONE, 64));
        folk.getInventory().add(new ItemStack(Items.STONE, 64));
        folk.getInventory().add(new ItemStack(Items.COBBLESTONE, 64));
        folk.getInventory().add(new ItemStack(Items.SPRUCE_LOG, 48));
        folk.getInventory().add(new ItemStack(Items.TORCH, 16));
        folk.getInventory().add(new ItemStack(Items.FURNACE, 1));

        helper.runAfterDelay(5, () -> {
            String cmd = String.format("return bot.build('stone_storage_hall', %d, %d, %d)",
                origin.getX(), origin.getY(), origin.getZ());
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
            if (!"true".equals(res)) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("bot.build('stone_storage_hall') failed: " + res);
            }
        });

        java.util.concurrent.atomic.AtomicBoolean done = new java.util.concurrent.atomic.AtomicBoolean(false);
        Runnable checkDone = () -> {
            if (done.get()) return;
            int stoneBricks = 0;
            int chests = 0;
            int torches = 0;
            int tables = 0;
            for (int dx = 0; dx < 9; dx++) {
                for (int dy = 0; dy < 7; dy++) {
                    for (int dz = 0; dz < 9; dz++) {
                        var st = helper.getLevel().getBlockState(origin.offset(dx, dy, dz));
                        if (st.is(Blocks.STONE_BRICKS)) stoneBricks++;
                        else if (st.is(Blocks.CHEST)) chests++;
                        else if (st.is(Blocks.TORCH) || st.is(Blocks.WALL_TORCH)) torches++;
                        else if (st.is(Blocks.CRAFTING_TABLE)) tables++;
                    }
                }
            }
            if (stoneBricks >= 180 && chests >= 12 && torches >= 8 && tables >= 1) {
                done.set(true);
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.succeed();
            }
        };

        helper.onEachTick(() -> {
            if ((helper.getTick() % 20) == 0) checkDone.run();
        });

        helper.runAfterDelay(3500, () -> {
            if (done.get()) return;
            int stoneBricks = 0, chests = 0, torches = 0, tables = 0;
            for (int dx = 0; dx < 9; dx++) {
                for (int dy = 0; dy < 7; dy++) {
                    for (int dz = 0; dz < 9; dz++) {
                        var st = helper.getLevel().getBlockState(origin.offset(dx, dy, dz));
                        if (st.is(Blocks.STONE_BRICKS)) stoneBricks++;
                        else if (st.is(Blocks.CHEST)) chests++;
                        else if (st.is(Blocks.TORCH) || st.is(Blocks.WALL_TORCH)) torches++;
                        else if (st.is(Blocks.CRAFTING_TABLE)) tables++;
                    }
                }
            }
            String taskInfo = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                "local t = bot.task() or {}; return tostring(t.kind)..':'..tostring(t.status)..':'..tostring(t.message)");
            Folks.despawn(helper.getLevel().getServer(), name);
            helper.fail("stone_storage_hall incomplete: stoneBricks=" + stoneBricks
                + " chests=" + chests + " torches=" + torches + " tables=" + tables + " task=" + taskInfo);
        });
    }

    private static int countCarried(FolkPlayer folk, Item item) {
        int total = 0;
        for (int i = 0; i < folk.getInventory().items.size(); i++) {
            ItemStack st = folk.getInventory().items.get(i);
            if (st.is(item)) total += st.getCount();
        }
        return total;
    }

    private static int countInChest(ChestBlockEntity chest, Item item) {
        int total = 0;
        for (int i = 0; i < chest.getContainerSize(); i++) {
            ItemStack st = chest.getItem(i);
            if (st.is(item)) total += st.getCount();
        }
        return total;
    }

    /**
     * Proactive Combat Readiness (Wave 4): unarmed bot beside a base chest with iron ingots, planks, sticks,
     * cooked beef, torches, and a crafting table runs base_upkeep and equips a baseline combat kit (iron sword,
     * offhand shield, iron armor for empty slots, carried food & torches) while preserving a superior pre-equipped
     * enchanted diamond helmet and keeping chest reserves intact.
     */
    @GameTest(template = "empty16", batch = "town_combat_kit", timeoutTicks = 350)
    public static void combatReadinessEquipsBaselineKitFromBaseChest(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var level = helper.getLevel();
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 10, 10);

        BlockPos chestPos = origin.offset(5, 0, 4);
        BlockPos tablePos = origin.offset(5, 0, 6);
        sharedSupplies(helper, chestPos);
        level.setBlock(tablePos, Blocks.CRAFTING_TABLE.defaultBlockState(), 3);
        if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) {
            c.setItem(0, new ItemStack(Items.IRON_INGOT, 30));
            c.setItem(1, new ItemStack(Items.OAK_PLANKS, 16));
            c.setItem(2, new ItemStack(Items.STICK, 8));
            c.setItem(3, new ItemStack(Items.COOKED_BEEF, 20));
            c.setItem(4, new ItemStack(Items.TORCH, 20));
            c.setChanged();
        }

        String name = "KitFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, 0, 4));
        if (folk == null) return;
        folk.setItemSlot(EquipmentSlot.OFFHAND, ItemStack.EMPTY);
        folk.setItemSlot(EquipmentSlot.CHEST, ItemStack.EMPTY);
        folk.setItemSlot(EquipmentSlot.LEGS, ItemStack.EMPTY);
        folk.setItemSlot(EquipmentSlot.FEET, ItemStack.EMPTY);
        // Superior pre-equipped enchanted diamond helmet must NEVER be downgraded!
        ItemStack superHelm = new ItemStack(Items.DIAMOND_HELMET);
        superHelm.enchant(Enchantments.ALL_DAMAGE_PROTECTION, 2);
        folk.setItemSlot(EquipmentSlot.HEAD, superHelm);

        helper.runAfterDelay(5, () -> {
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.base_upkeep()");
            if (!"true".equals(res)) {
                if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) c.clearContent();
                Folks.despawn(server, name);
                helper.fail("bot.base_upkeep failed: " + res);
            }
        });

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            boolean hasSword = countCarried(folk, Items.IRON_SWORD) >= 1;
            boolean hasShield = folk.getOffhandItem().is(Items.SHIELD);
            boolean hasChest = folk.getItemBySlot(EquipmentSlot.CHEST).is(Items.IRON_CHESTPLATE);
            boolean hasLegs = folk.getItemBySlot(EquipmentSlot.LEGS).is(Items.IRON_LEGGINGS);
            boolean hasBoots = folk.getItemBySlot(EquipmentSlot.FEET).is(Items.IRON_BOOTS);
            ItemStack head = folk.getItemBySlot(EquipmentSlot.HEAD);
            boolean keptDiamondHelm = head.is(Items.DIAMOND_HELMET) && head.isEnchanted();
            int carriedFood = countCarried(folk, Items.COOKED_BEEF);
            int carriedTorches = countCarried(folk, Items.TORCH);
            int chestIron = (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) ? countInChest(c, Items.IRON_INGOT) : 0;
            int chestFood = (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) ? countInChest(c, Items.COOKED_BEEF) : 0;
            int chestTorches = (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) ? countInChest(c, Items.TORCH) : 0;

            if (hasSword && hasShield && hasChest && hasLegs && hasBoots && keptDiamondHelm
                    && carriedFood >= 8 && carriedTorches >= 8
                    && chestIron >= 4 && chestFood >= 4 && chestTorches >= 4) {
                if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) c.clearContent();
                Folks.despawn(server, name);
                helper.succeed();
            } else if (ticks[0] > 320) {
                String taskInfo = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                    "local t = bot.task() or {}; return tostring(t.kind)..':'..tostring(t.status)..':'..tostring(t.message)");
                if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) c.clearContent();
                Folks.despawn(server, name);
                helper.fail("combat readiness kit incomplete: sword=" + hasSword + " shield=" + hasShield
                    + " chest=" + hasChest + " legs=" + hasLegs + " boots=" + hasBoots
                    + " keptDiamondHelm=" + keptDiamondHelm + " food=" + carriedFood + " torches=" + carriedTorches
                    + " chestReserves=(iron=" + chestIron + ",food=" + chestFood + ",torches=" + chestTorches + ")"
                    + " task=" + taskInfo);
            }
        });
    }
}
