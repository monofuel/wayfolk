package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.SnowLayerBlock;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_shell_geometry")
@PrefixGameTestTemplate(false)
public final class BuildingShellTests {
    enum Supply { CARRIED_STONE, LOADED_STONE, LOADED_TIMBER, LOADED_CRIMSON }

    @GameTest(template = "empty64x16", timeoutTicks = 6000)
    public static void buildsTheExactStoneShellAndDoor(GameTestHelper h) {
        buildShell(h, Supply.CARRIED_STONE);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 6000, batch = "unlabeled_shell_supply")
    public static void buildsWithLoadedUnlabeledStone(GameTestHelper h) {
        buildShell(h, Supply.LOADED_STONE);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 1800, batch = "snow_material_placement")
    public static void placesOrdinaryMaterialThroughSnowWithoutChangingTheNeighbor(GameTestHelper h) {
        WayfolkTests.floor(h);
        var cell = new BlockPos(6, 1, 8);
        var neighbor = cell.south();
        h.setBlock(cell, Blocks.SNOW.defaultBlockState().setValue(SnowLayerBlock.LAYERS, 4));
        h.setBlock(neighbor, Blocks.SNOW);
        var at = h.absolutePos(cell);
        var policy = WayfolkTests.normalPolicy("wait") + """
            jobs.register('snow_placement_fixture',function()
              local x,y,z=%d,%d,%d
              local site=Site.new()
              assert(site:scan(x-2,y-1,z-1,x+2,y+2,z+1))
              assert(site:get(x,y,z)=='snow')
              local ok,why=placeOrdinaryAt(site,x,y,z,'cobblestone',0,0,{})
              memory.set('fixture_placed_snow',ok)
              memory.set('fixture_snow_error',why)
              return ok,why
            end)
            function update() tasks.step() end
            """.formatted(at.getX(), at.getY(), at.getZ());
        var name = WayfolkTests.spawn(h, new BlockPos(4, 1, 8), policy);
        var bot = Folks.get(name);
        bot.getInventory().setItem(0, new ItemStack(Items.COBBLESTONE, 2));
        var named = new ItemStack(Items.COBBLESTONE);
        named.setHoverName(Component.literal("Keep the named block"));
        bot.getInventory().setItem(1, named.copy());
        h.runAfterDelay(3, () -> WayfolkTests.lua(name, "jobs.start('snow_placement_fixture')"));
        h.succeedWhen(() -> {
            String outcome = WayfolkTests.lua(name, "return memory.get('fixture_placed_snow')");
            if ("false".equals(outcome)) h.fail("snow placement failed: " + WayfolkTests.lua(name, "return memory.get('fixture_snow_error')"));
            h.assertTrue("true".equals(outcome), "waiting for the ordinary placement");
            h.assertBlockPresent(Blocks.COBBLESTONE, cell);
            h.assertBlockPresent(Blocks.SNOW, neighbor);
            h.assertTrue(bot.getInventory().getItem(0).getCount() == 1
                && ItemStack.matches(bot.getInventory().getItem(1), named), "placement changed the wrong stock");
            WayfolkTests.despawn(h, name);
        });
    }

    static void buildShell(GameTestHelper h, Supply supplies) {
        boolean fetch = supplies != Supply.CARRIED_STONE;
        boolean crimson = supplies == Supply.LOADED_CRIMSON;
        boolean timber = supplies == Supply.LOADED_TIMBER || crimson;
        var shell = switch (supplies) {
            case LOADED_CRIMSON -> Blocks.CRIMSON_PLANKS;
            case LOADED_TIMBER -> Blocks.OAK_PLANKS;
            default -> Blocks.COBBLESTONE;
        };
        var material = shell.asItem();
        var stock = switch (supplies) {
            case LOADED_CRIMSON -> Items.CRIMSON_STEM;
            case LOADED_TIMBER -> Items.OAK_LOG;
            default -> Items.COBBLESTONE;
        };
        int reservation = timber ? 4 : 9;
        String materialId = BuiltInRegistries.ITEM.getKey(material).getPath();
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated game server");
        WayfolkTests.floor(h);
        for (int x = 1; x <= 14; x++) for (int z = 2; z <= 12; z++) {
            h.setBlock(x, 0, z, Blocks.DIRT);
        }
        var source = new BlockPos(30, 1, 6);
        var namedStock = new ItemStack(stock, 7);
        namedStock.setHoverName(Component.literal("Retain the named source stock"));
        if (fetch) {
            for (int x = 16; x <= 32; x++) for (int z = 4; z <= 9; z++) {
                h.setBlock(x, 0, z, Blocks.STONE);
                h.setBlock(x, 9, z, Blocks.BEDROCK);
                for (int y = 1; y <= 8; y++) h.setBlock(x, y, z, Blocks.AIR);
            }
            h.setBlock(source, Blocks.CHEST);
            var chest = (Container) h.getBlockEntity(source);
            chest.setItem(0, namedStock.copy());
            chest.setItem(1, new ItemStack(stock, timber ? 20 : 64));
            if (!timber) chest.setItem(2, new ItemStack(stock, 16));
        }
        if (timber) h.setBlock(4, 1, 3, Blocks.CRAFTING_TABLE);
        var low = h.absolutePos(new BlockPos(7, 0, 5));
        var high = h.absolutePos(new BlockPos(11, 0, 9));
        var policy = WayfolkTests.normalPolicy("wait") + """
            survival.poll=function() end
            jobs.register('shell_fixture',function()
              local plan=housePlan(%d,%d,%d,%d,%d,'oak','west')
              plan.material='%s'
              local entry,why=settlement.reserve('shell_fixture','fixture workshop',plan)
              if not entry then memory.set('shell_failure',why);return false end
              local ok,reason=settlement.buildShell(entry)
              if not ok then memory.set('shell_failure',reason);return false end
              memory.set('shell_done',true)
              return true
            end)
            function update()
              if not tasks.current() and memory.get('fixture_ready') and not memory.get('shell_done') and not memory.get('shell_failure') then
                jobs.start('shell_fixture')
              end
              tasks.step()
            end
            """.formatted(low.getX(), low.getZ(), high.getX(), high.getZ(), low.getY(), materialId);
        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), policy);
        var folk = Folks.get(name);
        if (!fetch) {
            folk.getInventory().setItem(0, new ItemStack(Items.COBBLESTONE, 64));
            folk.getInventory().setItem(1, new ItemStack(Items.COBBLESTONE, 32));
        } else {
            folk.getInventory().setItem(8, new ItemStack(material, 4));
        }
        if (!timber || crimson) folk.getInventory().setItem(2, new ItemStack(Items.OAK_DOOR));
        folk.getInventory().setItem(3, new ItemStack(Items.DIRT, 8));
        var named = new ItemStack(material, 2);
        named.setHoverName(Component.literal("Retain this named material"));
        folk.getInventory().setItem(9, named.copy());
        h.runAfterDelay(3, () -> WayfolkTests.lua(name, (fetch
            ? "memory.set('requests',{{id=950,kind='craft',actor='another-owner',recipient='another-owner',"
                + "status='blocked',retryAt=900000000,outputs={{item='" + materialId + "',count=" + reservation + ",delivered=0}}}}); "
            : "") + "memory.set('fixture_ready',true)"));
        int initialGeneration = ReloadCoordinator.generation();
        boolean[] reload = {false};
        if (fetch) h.onEachTick(() -> {
            if (reload[0] || !h.getBlockState(new BlockPos(7, 1, 5)).is(shell)) return;
            server.saveEverything(true, false, true);
            h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "native reload did not start");
            reload[0] = true;
        });
        h.succeedWhen(() -> {
            String failure = WayfolkTests.lua(name, "return memory.get('shell_failure')");
            if (!failure.equals("nil") && !failure.startsWith("error:")) h.fail(failure);
            h.assertTrue("true".equals(WayfolkTests.lua(name, "return memory.get('shell_done')")), "shell still building");
            if (!reload[0]) {
                server.saveEverything(true, false, true);
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "native reload did not start");
                reload[0] = true;
            }
            h.assertTrue(WayfolkTests.reloaded(h, folk, initialGeneration), "native reload still pending");
            for (int x = 7; x <= 11; x++) for (int z = 5; z <= 9; z++) {
                h.assertBlockPresent(Blocks.DIRT, new BlockPos(x, 0, z));
                boolean edge = x == 7 || x == 11 || z == 5 || z == 9;
                for (int y = 1; y <= 3; y++) {
                    var at = new BlockPos(x, y, z);
                    if (x == 7 && z == 7 && y < 3) h.assertBlockPresent(Blocks.OAK_DOOR, at);
                    else h.assertBlockPresent(edge ? shell : Blocks.AIR, at);
                }
                h.assertBlockPresent(shell, new BlockPos(x, 4, z));
            }
            int carried = switch (supplies) {
                case LOADED_CRIMSON -> 7;
                case LOADED_TIMBER -> 9;
                case LOADED_STONE -> 6;
                case CARRIED_STONE -> 27;
            };
            h.assertTrue(ItemStack.matches(folk.getInventory().getItem(9), named)
                && WayfolkTests.count(name, material) == carried,
                "the 71 placed blocks or named materials did not conserve the original inventory");
            if (fetch) {
                var chest = (Container) h.getBlockEntity(source);
                h.assertTrue(ItemStack.matches(chest.getItem(0), namedStock)
                    && WayfolkTests.stored(h, source, stock) == (crimson ? 9 : timber ? 7 : 16),
                    "the unlabeled source did not conserve its named and surplus materials");
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local r=memory.get('requests')[1]
                    return r.id==950 and r.recipient=='another-owner' and r.status=='blocked'
                      and r.outputs[1].count==%d and r.outputs[1].delivered==0
                    """.formatted(reservation))), "shell work modified the other owner's retained order");
            }
            if (timber && !crimson) h.assertTrue(WayfolkTests.count(name, Items.OAK_DOOR) == 2,
                "the door recipe did not leave exactly two unused doors");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local b=settlement.get().buildings.shell_fixture
                return b.state=='shell' and b.plan.material=='%s'
                """.formatted(materialId))), "the observed shell did not retain its plan");
            WayfolkTests.despawn(h, name);
        });
    }
}
