package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.DoorBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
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
        level.setBlock(landing, Blocks.GRASS.defaultBlockState(), 3);
        level.setBlock(supply, Blocks.CHEST.defaultBlockState(), 3);
        var chest = (ChestBlockEntity) level.getBlockEntity(supply);
        chest.setItem(0, new ItemStack(Items.COBBLESTONE));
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
}
