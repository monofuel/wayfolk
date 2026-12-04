package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_shell_geometry")
@PrefixGameTestTemplate(false)
public final class BuildingShellTests {
    @GameTest(template = "empty64x16", timeoutTicks = 6000)
    public static void buildsTheExactStoneShellAndDoor(GameTestHelper h) {
        buildStoneShell(h, false);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 6000, batch = "unlabeled_shell_supply")
    public static void buildsWithLoadedUnlabeledStone(GameTestHelper h) {
        buildStoneShell(h, true);
    }

    private static void buildStoneShell(GameTestHelper h, boolean fetchStone) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated game server");
        WayfolkTests.floor(h);
        for (int x = 1; x <= 14; x++) for (int z = 2; z <= 12; z++) {
            h.setBlock(x, 0, z, Blocks.DIRT);
        }
        var source = new BlockPos(30, 1, 6);
        var namedStock = new ItemStack(Items.COBBLESTONE, 7);
        namedStock.setHoverName(Component.literal("Retain the stone in this chest"));
        if (fetchStone) {
            for (int x = 16; x <= 32; x++) for (int z = 4; z <= 9; z++) {
                h.setBlock(x, 0, z, Blocks.STONE);
                h.setBlock(x, 9, z, Blocks.BEDROCK);
                for (int y = 1; y <= 8; y++) h.setBlock(x, y, z, Blocks.AIR);
            }
            h.setBlock(source, Blocks.CHEST);
            var chest = (Container) h.getBlockEntity(source);
            chest.setItem(0, namedStock.copy());
            chest.setItem(1, new ItemStack(Items.COBBLESTONE, 64));
            chest.setItem(2, new ItemStack(Items.COBBLESTONE, 16));
        }
        var low = h.absolutePos(new BlockPos(7, 0, 5));
        var high = h.absolutePos(new BlockPos(11, 0, 9));
        var policy = WayfolkTests.normalPolicy("wait") + """
            survival.poll=function() end
            jobs.register('shell_fixture',function()
              local plan=housePlan(%d,%d,%d,%d,%d,'oak','west')
              plan.material='cobblestone'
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
            """.formatted(low.getX(), low.getZ(), high.getX(), high.getZ(), low.getY());
        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), policy);
        var folk = Folks.get(name);
        if (!fetchStone) {
            folk.getInventory().setItem(0, new ItemStack(Items.COBBLESTONE, 64));
            folk.getInventory().setItem(1, new ItemStack(Items.COBBLESTONE, 32));
        } else {
            folk.getInventory().setItem(8, new ItemStack(Items.COBBLESTONE, 4));
        }
        folk.getInventory().setItem(2, new ItemStack(Items.OAK_DOOR));
        folk.getInventory().setItem(3, new ItemStack(Items.DIRT, 8));
        var named = new ItemStack(Items.COBBLESTONE, 2);
        named.setHoverName(Component.literal("Retain this stone"));
        folk.getInventory().setItem(9, named.copy());
        h.runAfterDelay(3, () -> WayfolkTests.lua(name, (fetchStone
            ? "memory.set('requests',{{id=950,kind='craft',actor='another-owner',recipient='another-owner',"
                + "status='blocked',retryAt=900000000,outputs={{item='cobblestone',count=9,delivered=0}}}}); "
            : "") + "memory.set('fixture_ready',true)"));
        int initialGeneration = ReloadCoordinator.generation();
        boolean[] reload = {false};
        if (fetchStone) h.onEachTick(() -> {
            if (reload[0] || !h.getBlockState(new BlockPos(7, 1, 5)).is(Blocks.COBBLESTONE)) return;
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
                    else h.assertBlockPresent(edge ? Blocks.COBBLESTONE : Blocks.AIR, at);
                }
                h.assertBlockPresent(Blocks.COBBLESTONE, new BlockPos(x, 4, z));
            }
            h.assertTrue(ItemStack.matches(folk.getInventory().getItem(9), named)
                && WayfolkTests.count(name, Items.COBBLESTONE) == (fetchStone ? 6 : 27),
                "the 71 placed blocks or named stone did not conserve the original inventory");
            if (fetchStone) {
                var chest = (Container) h.getBlockEntity(source);
                h.assertTrue(ItemStack.matches(chest.getItem(0), namedStock)
                    && WayfolkTests.stored(h, source, Items.COBBLESTONE) == 16,
                    "the unlabeled source did not retain nine ordinary and seven named cobblestone");
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local r=memory.get('requests')[1]
                    return r.id==950 and r.recipient=='another-owner' and r.status=='blocked'
                      and r.outputs[1].count==9 and r.outputs[1].delivered==0
                    """)), "shell work modified the other owner's retained order");
            }
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local b=settlement.get().buildings.shell_fixture
                return b.state=='shell' and b.plan.material=='cobblestone'
                """)), "the observed shell did not retain its plan");
            WayfolkTests.despawn(h, name);
        });
    }
}
