package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.animal.Chicken;
import net.minecraft.world.entity.animal.Fox;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.DoorBlock;
import net.minecraft.world.level.block.SlabBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.state.properties.SlabType;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Physical regressions for supplied entrance landings and perimeter footings. */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkTerrainRepairTests {
    private WayfolkTerrainRepairTests() {}

    private static String run(String name, String code) {
        return dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, code);
    }

    private static FolkPlayer start(GameTestHelper test, String name, BlockPos feet) {
        var level = test.getLevel();
        var server = level.getServer();
        Folks.despawn(server, name);
        if (!Folks.spawn(server, name)) {
            test.fail("Could not spawn " + name);
            throw new IllegalStateException("Could not spawn " + name);
        }
        var folk = Folks.get(name);
        folk.getInventory().clearContent();
        folk.teleportTo(level, feet.getX() + 0.5, feet.getY(), feet.getZ() + 0.5, 0, 0);
        return folk;
    }

    private static String watchTask(String kind) {
        return """
            local previous = on_task_done
            on_task_done = function(kind,ok,message)
              if kind == '%s' then terrainResult = ok and 'verified' or message end
              if previous then previous(kind,ok,message) end
            end
            """.formatted(kind);
    }

    private static void floor(GameTestHelper test, BlockPos origin) {
        var level = test.getLevel();
        for (int x = -6; x <= 6; x++) {
            for (int z = -6; z <= 6; z++) {
                for (int y = -5; y <= 7; y++) {
                    var block = y < -1 ? Blocks.STONE : y == -1 ? Blocks.GRASS_BLOCK : Blocks.AIR;
                    level.setBlock(origin.offset(x, y, z), block.defaultBlockState(), 3);
                }
            }
        }
    }

    @GameTest(template = "empty16", batch = "supplied_entrance", timeoutTicks = 960)
    public static void exactStockHouseFetchesLandingAndCrossesBothWays(GameTestHelper test) {
        var level = test.getLevel();
        var center = test.absolutePos(new BlockPos(8, 12, 8));
        floor(test, center);
        var site = center.offset(-2, 0, 0);
        var door = center.above();
        var landing = center.north();
        var home = center.north(3);
        var supply = home.east(2);
        for (int z = -4; z <= -2; z++) {
            level.setBlock(center.offset(0, -1, z), Blocks.STONE_BRICKS.defaultBlockState(), 3);
        }
        var deeperGap = center.offset(-1, -1, -1);
        var outerGap = center.offset(1, -1, -2);
        level.setBlock(deeperGap, Blocks.AIR.defaultBlockState(), 3);
        level.setBlock(deeperGap.below(), Blocks.AIR.defaultBlockState(), 3);
        level.setBlock(outerGap, Blocks.AIR.defaultBlockState(), 3);
        var stair = center.offset(1, 0, -1);
        var slab = center.offset(-1, 0, -3);
        var rail = center.offset(1, 0, -3);
        var stairState = Blocks.STONE_BRICK_STAIRS.defaultBlockState();
        var slabState = Blocks.STONE_BRICK_SLAB.defaultBlockState().setValue(SlabBlock.TYPE, SlabType.BOTTOM);
        var railState = Blocks.RAIL.defaultBlockState();
        level.setBlock(stair, stairState, 3);
        level.setBlock(slab, slabState, 3);
        level.setBlock(rail.below(), Blocks.STONE_BRICKS.defaultBlockState(), 3);
        level.setBlock(rail, railState, 3);
        level.setBlock(landing, Blocks.GRASS.defaultBlockState(), 3);
        level.setBlock(supply, Blocks.CHEST.defaultBlockState(), 3);
        var chest = (ChestBlockEntity) level.getBlockEntity(supply);
        chest.setItem(0, new ItemStack(Items.COBBLESTONE, 4));
        chest.setItem(1, new ItemStack(Items.APPLE, 3));

        String name = "LandingKitFolk";
        var folk = start(test, name, home);
        // Exact house bill, with no logs or planks available to turn into another landing block.
        folk.getInventory().add(new ItemStack(Items.OAK_PLANKS, 64));
        folk.getInventory().add(new ItemStack(Items.OAK_PLANKS, 26));
        folk.getInventory().add(new ItemStack(Items.OAK_LOG, 12));
        folk.getInventory().add(new ItemStack(Items.OAK_FENCE, 3));
        folk.getInventory().add(new ItemStack(Items.OAK_DOOR));
        folk.getInventory().add(new ItemStack(Items.TORCH, 2));
        test.runAfterDelay(5, () -> {
            String command = """
                memory.set('idle', {enabled=false,home={x=%d,y=%d,z=%d}})
                local report = on_task_done
                on_task_done = function(kind,ok,message)
                  if kind == 'tkBuild' then terrainBuildResult = {ok=ok,message=message} end
                  if report then report(kind,ok,message) end
                end
                return bot.build('house',%d,%d,%d)
                """.formatted(home.getX(), home.getY(), home.getZ(), site.getX(), site.getY(), site.getZ());
            test.assertTrue(run(name, command).equals("true"), "Could not start the exact-stock house");
        });

        var legs = new boolean[2];
        test.onEachTick(() -> {
            if (!level.getBlockState(door).is(Blocks.OAK_DOOR)) return;
            if (level.getBlockState(door).getValue(DoorBlock.OPEN) && folk.getY() >= door.getY() - 0.05) {
                if (folk.blockPosition().equals(door.south())) legs[0] = true;
                if (legs[0] && folk.blockPosition().equals(door.north())) legs[1] = true;
            }
            String result = run(name, "return terrainBuildResult and (terrainBuildResult.ok and 'verified'"
                + " or terrainBuildResult.message) or 'pending'");
            if (result.equals("pending")) return;
            test.assertTrue(result.equals("verified"), result);
            test.assertTrue(legs[0] && legs[1] && !level.getBlockState(door).getValue(DoorBlock.OPEN),
                "Entrance did not complete an observed walk in both directions and close");
            test.assertTrue(level.getBlockState(landing).is(Blocks.COBBLESTONE), "Missing flush landing");
            test.assertTrue(level.getBlockState(landing.below()).is(Blocks.GRASS_BLOCK), "Landing lacks support");
            test.assertTrue(level.getBlockState(deeperGap).is(Blocks.COBBLESTONE)
                && level.getBlockState(deeperGap.below()).is(Blocks.COBBLESTONE)
                && level.getBlockState(deeperGap.below(2)).is(Blocks.STONE), "A side of the landing lacks solid support");
            test.assertTrue(level.getBlockState(outerGap).is(Blocks.COBBLESTONE), "Outer landing gap remains open");
            test.assertTrue(level.getBlockState(stair).equals(stairState)
                && level.getBlockState(slab).equals(slabState)
                && level.getBlockState(rail).equals(railState), "A stair, slab, or rail changed");
            test.assertTrue(level.getBlockState(home.below()).is(Blocks.STONE_BRICKS), "Street was changed");
            test.assertTrue(chest.getItem(0).isEmpty() && chest.getItem(1).getCount() == 3,
                "Landing material was not fetched cleanly");
            for (int x = 0; x < 5; x++) {
                for (int z = 0; z < 5; z++) {
                    test.assertTrue(level.getBlockState(site.offset(x, 0, z)).is(Blocks.OAK_PLANKS), "Incomplete floor");
                    test.assertTrue(level.getBlockState(site.offset(x, 4, z)).is(Blocks.OAK_PLANKS), "Incomplete roof");
                    if (x > 0 && x < 4 && z > 0 && z < 4) {
                        test.assertTrue(level.getBlockState(site.offset(x, 5, z)).is(Blocks.OAK_PLANKS), "Incomplete roof cap");
                    }
                    for (int y = 1; y <= 3; y++) {
                        if (x == 0 || x == 4 || z == 0 || z == 4) {
                            test.assertTrue(!level.getBlockState(site.offset(x, y, z)).isAir(), "Incomplete wall");
                        }
                    }
                }
            }
            Folks.despawn(level.getServer(), name);
            test.succeed();
        });
        test.runAfterDelay(900, () -> test.fail(run(name, """
            local t=bot.task(); return tostring(t.status)..' '..tostring(t.message)..' at '..me.x..','..me.y..','..me.z
            """)));
    }

    @GameTest(template = "empty16", batch = "slab_road_gap", timeoutTicks = 960)
    public static void survivalRoadRestoresTheMissingShoulder(GameTestHelper test) {
        slabRoad(test, false);
    }

    @GameTest(template = "empty16", batch = "slab_road_lip", timeoutTicks = 960)
    public static void roadAuditRejectsAnOuterSlabLip(GameTestHelper test) {
        slabRoad(test, true);
    }

    private static void slabRoad(GameTestHelper test, boolean brokenLip) {
        var level = test.getLevel();
        var center = test.absolutePos(new BlockPos(8, 12, 8));
        floor(test, center);
        var bottom = Blocks.STONE_BRICK_SLAB.defaultBlockState().setValue(SlabBlock.TYPE, SlabType.BOTTOM);
        for (int x = -5; x <= 5; x++) {
            for (int z = -1; z <= 1; z++) {
                level.setBlock(center.offset(x, 0, z), bottom, 3);
            }
        }
        var defect = center.offset(0, 0, -1);
        var lip = defect.above();
        var top = bottom.setValue(SlabBlock.TYPE, SlabType.TOP);
        level.setBlock(defect, (brokenLip ? Blocks.STONE : Blocks.AIR).defaultBlockState(), 3);
        if (brokenLip) level.setBlock(lip, top, 3);
        var sign = center.offset(0, 0, 2);
        level.setBlock(sign, Blocks.OAK_SIGN.defaultBlockState(), 3);
        var track = center.offset(1, 0, 2);
        level.setBlock(track.below(), Blocks.STONE_BRICKS.defaultBlockState(), 3);
        level.setBlock(track, Blocks.RAIL.defaultBlockState(), 3);

        var from = center.west(4);
        var to = center.east(4);
        String name = brokenLip ? "SlabLipFolk" : "SlabGapFolk";
        var folk = start(test, name, from.above());
        if (!brokenLip) folk.getInventory().add(new ItemStack(Items.STONE_BRICK_SLAB));
        test.runAfterDelay(5, () -> {
            String command = "memory.set('idle',{enabled=false}); return bot.build_road(%d,%d,%d,%d)"
                .formatted(from.getX(), from.getZ(), to.getX(), to.getZ());
            test.assertTrue(run(name, watchTask("tkBuildRoad") + command).equals("true"), "Could not start road work");
        });
        test.onEachTick(() -> {
            if (test.getTick() < 5) return;
            String result = run(name, "return terrainResult or 'pending'");
            if (result.equals("pending")) return;
            if (brokenLip) {
                test.assertTrue(result.contains("Broken slab-road transition"), result);
                test.assertTrue(level.getBlockState(lip).equals(top), "Existing top slab was replaced");
            } else {
                test.assertTrue(result.equals("verified"), result);
                test.assertTrue(level.getBlockState(defect).equals(bottom), "Shoulder gap was not paved");
                test.assertTrue(folk.getInventory().countItem(Items.STONE_BRICK_SLAB) == 0, "The repair did not spend a slab");
            }
            test.assertTrue(level.getBlockState(sign).is(Blocks.OAK_SIGN), "Road work changed a sign");
            test.assertTrue(level.getBlockState(track).is(Blocks.RAIL), "Road work changed a rail");
            Folks.despawn(level.getServer(), name);
            test.succeed();
        });
    }

    @GameTest(template = "empty16", batch = "short_perimeter_footings", timeoutTicks = 720)
    public static void shortPerimeterFootingsAreSealedInSurvival(GameTestHelper test) {
        var level = test.getLevel();
        var center = test.absolutePos(new BlockPos(8, 12, 8));
        floor(test, center);
        var pocket = center.offset(-2, -1, 0);
        var toe = center.offset(2, 0, 0);
        for (int x = -5; x <= 5; x++) {
            for (int y = 0; y <= 1; y++) {
                level.setBlock(center.offset(x, y, 0), Blocks.STONE_BRICKS.defaultBlockState(), 3);
            }
        }
        for (int z = -1; z <= 1; z++) {
            level.setBlock(pocket.offset(0, 0, z), Blocks.AIR.defaultBlockState(), 3);
        }
        level.setBlock(toe, Blocks.AIR.defaultBlockState(), 3);
        level.setBlock(toe.above(), Blocks.STONE_BRICK_SLAB.defaultBlockState(), 3);
        var preserved = center.offset(4, 0, -2);
        level.setBlock(preserved, Blocks.DIRT_PATH.defaultBlockState(), 3);

        String name = "ShortFootingFolk";
        var folk = start(test, name, center.north(3));
        folk.getInventory().add(new ItemStack(Items.STONE_BRICKS, 2));
        test.runAfterDelay(5, () -> {
            String command = "memory.set('idle',{enabled=false}); return bot.tidy_base(7,'foundations')";
            test.assertTrue(run(name, command).equals("true"), "Could not start the footing repair");
        });
        test.onEachTick(() -> {
            if (!level.getBlockState(pocket).is(Blocks.STONE_BRICKS) || !level.getBlockState(toe).is(Blocks.STONE_BRICKS)) {
                return;
            }
            test.assertTrue(level.getBlockState(pocket.below()).is(Blocks.STONE), "Pocket support changed");
            test.assertTrue(level.getBlockState(pocket.north()).isAir(), "Approach was filled alongside the pocket");
            test.assertTrue(level.getBlockState(toe.above()).is(Blocks.STONE_BRICK_SLAB), "Slab lintel changed");
            test.assertTrue(level.getBlockState(preserved).is(Blocks.DIRT_PATH), "Nearby path changed");
            test.assertTrue(folk.getInventory().countItem(Items.STONE_BRICKS) == 0, "Repair did not spend both blocks");
            Folks.despawn(level.getServer(), name);
            test.succeed();
        });
        test.runAfterDelay(680, () -> test.fail(run(name, """
            local t=bot.task(); return tostring(t.status)..' '..tostring(t.message)..' at '..me.x..','..me.y..','..me.z
            """) + ", pocket=" + level.getBlockState(pocket) + ", toe=" + level.getBlockState(toe)));
    }

    private static void oakTree(GameTestHelper test, BlockPos root) {
        var level = test.getLevel();
        for (int y = 0; y < 4; y++) {
            level.setBlock(root.above(y), Blocks.OAK_LOG.defaultBlockState(), 3);
        }
        level.setBlock(root.above(4), Blocks.OAK_LEAVES.defaultBlockState(), 3);
    }

    @GameTest(template = "empty16", batch = "guarded_replant", timeoutTicks = 760)
    public static void harvestReplantsTheOpenStumpAndLeavesTheWallClear(GameTestHelper test) {
        var level = test.getLevel();
        var center = test.absolutePos(new BlockPos(8, 12, 8));
        floor(test, center);
        var byWall = center.west(4);
        var inClearing = center.east(4);
        var wall = center.west(7);
        oakTree(test, byWall);
        oakTree(test, inClearing);
        for (int y = 0; y < 4; y++) {
            level.setBlock(wall.above(y), Blocks.COBBLED_DEEPSLATE.defaultBlockState(), 3);
        }

        String name = "ReplantFolk";
        var folk = start(test, name, center.south(2));
        folk.getInventory().add(new ItemStack(Items.IRON_AXE));
        folk.getInventory().add(new ItemStack(Items.OAK_SAPLING, 2));
        test.runAfterDelay(5, () -> test.assertTrue(run(name, watchTask("tkHarvestTrees") + """
            memory.set('idle',{enabled=false})
            return bot.harvest_trees(8,'oak')
            """).equals("true"), "Could not start the two-tree harvest"));

        var planted = new boolean[1];
        test.onEachTick(() -> {
            if (test.getTick() < 5) return;
            planted[0] |= level.getBlockState(inClearing).is(Blocks.OAK_SAPLING);
            test.assertTrue(!level.getBlockState(byWall).is(Blocks.OAK_SAPLING), "Sapling planted by the wall");
            String result = run(name, "return terrainResult or 'pending'");
            if (result.equals("pending")) return;
            test.assertTrue(result.equals("verified"), result);
            test.assertTrue(level.getBlockState(byWall).isAir(), "The wall-side stump was not harvested");
            test.assertTrue(planted[0], "The open stump was not replanted");
            test.assertTrue(folk.getInventory().countItem(Items.OAK_LOG) == 8, "Harvested wood was lost");
            test.assertTrue(level.getBlockState(wall).is(Blocks.COBBLED_DEEPSLATE), "The perimeter wall changed");
            Folks.despawn(level.getServer(), name);
            test.succeed();
        });
    }

    @GameTest(template = "empty16", batch = "roofed_chicken_coop", timeoutTicks = 1120)
    public static void survivalCoopClosesAFullShellAgainstFoxes(GameTestHelper test) {
        var level = test.getLevel();
        var center = test.absolutePos(new BlockPos(8, 12, 8));
        floor(test, center);
        var site = center.west(2);
        var door = center.above();
        var home = center.north(3).above();
        for (int z = -4; z <= -1; z++) {
            level.setBlock(center.offset(0, 0, z), Blocks.STONE_BRICKS.defaultBlockState(), 3);
        }
        String name = "CoopKeeperFolk";
        var folk = start(test, name, home);
        folk.getInventory().add(new ItemStack(Items.COBBLESTONE, 47));
        folk.getInventory().add(new ItemStack(Items.COBBLED_DEEPSLATE, 33));
        folk.getInventory().add(new ItemStack(Items.OAK_DOOR));
        folk.getInventory().add(new ItemStack(Items.TORCH));
        test.runAfterDelay(5, () -> {
            String command = """
                memory.set('idle',{enabled=false,home={x=%d,y=%d,z=%d}})
                return bot.build('chicken_coop',%d,%d,%d)
                """.formatted(home.getX(), home.getY(), home.getZ(), site.getX(), site.getY(), site.getZ());
            test.assertTrue(run(name, watchTask("tkBuild") + command).equals("true"), "Could not start the coop");
        });

        var checked = new boolean[1];
        test.onEachTick(() -> {
            if (checked[0] || test.getTick() < 5) return;
            String result = run(name, "return terrainResult or 'pending'");
            if (result.equals("pending")) return;
            test.assertTrue(result.equals("verified"), result);
            checked[0] = true;
            test.assertTrue(level.getBlockState(door).is(Blocks.OAK_DOOR)
                && !level.getBlockState(door).getValue(DoorBlock.OPEN), "The walk-through door did not close");
            for (int x = 0; x < 5; x++) {
                for (int z = 0; z < 5; z++) {
                    test.assertTrue(level.getBlockState(site.offset(x, 3, z)).is(Blocks.COBBLED_DEEPSLATE),
                        "Gap in coop roof at " + x + "," + z);
                    for (int y = 1; y <= 2; y++) {
                        if (x == 2 && z == 0) continue;
                        if (x == 0 || x == 4 || z == 0 || z == 4) {
                            var block = level.getBlockState(site.offset(x, y, z));
                            test.assertTrue(block.is(Blocks.COBBLESTONE) || block.is(Blocks.COBBLED_DEEPSLATE),
                                "Gap in coop wall at " + x + "," + y + "," + z);
                        }
                    }
                }
            }
            Folks.despawn(level.getServer(), name);
            Chicken chicken = EntityType.CHICKEN.create(level);
            Fox fox = EntityType.FOX.create(level);
            var inside = door.south(2);
            chicken.moveTo(inside.getX() + 0.5, inside.getY(), inside.getZ() + 0.5);
            fox.moveTo(door.getX() + 0.5, door.getY(), door.getZ() - 0.5);
            level.addFreshEntity(chicken);
            level.addFreshEntity(fox);
            fox.setTarget(chicken);
            test.runAfterDelay(55, () -> {
                test.assertTrue(chicken.getHealth() == chicken.getMaxHealth(), "Fox got through the closed door");
                fox.teleportTo(inside.getX() + 0.5, inside.getY() + 3.0, inside.getZ() + 0.5);
                fox.setTarget(chicken);
            });
            test.runAfterDelay(115, () -> {
                test.assertTrue(chicken.getHealth() == chicken.getMaxHealth(), "Fox got through the roof");
                fox.discard();
                chicken.discard();
                test.succeed();
            });
        });
    }
}
