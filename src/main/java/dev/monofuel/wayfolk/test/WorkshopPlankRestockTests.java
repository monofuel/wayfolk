package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Difficulty;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_workshop_planks")
@PrefixGameTestTemplate(false)
public class WorkshopPlankRestockTests {
    @GameTest(template = "empty64x16", timeoutTicks = 3000, batch = "planks_from_loaded_timber")
    public static void upkeepRestocksOrdinaryPlanksFromUnlabeledTimber(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated world");
        server.setDifficulty(Difficulty.PEACEFUL, true);
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        for (int x = 2; x <= 39; x++) for (int z = 3; z <= 11; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            for (int y = 1; y <= 4; y++) {
                boolean edge = x == 2 || x == 39 || z == 3 || z == 11 || y == 4;
                h.setBlock(x, y, z, edge ? Blocks.GLASS : Blocks.AIR);
            }
        }
        var home = new BlockPos(5, 1, 7);
        var destination = new BlockPos(8, 1, 8);
        var neighbor = new BlockPos(8, 1, 5);
        var source = new BlockPos(36, 1, 7);
        for (var pos : new BlockPos[]{destination, neighbor, source}) h.setBlock(pos, Blocks.CHEST);
        NewOwnerWoodTests.label(h, destination, "Wood");
        var stock = (ChestBlockEntity) h.getBlockEntity(source);
        var namedLogs = new ItemStack(Items.OAK_LOG, 4);
        namedLogs.setHoverName(Component.literal("Keep the named timber"));
        stock.setItem(0, namedLogs.copy());
        stock.setItem(1, new ItemStack(Items.OAK_LOG, 5));
        var namedBoards = new ItemStack(Items.OAK_PLANKS, 3);
        namedBoards.setHoverName(Component.literal("Keep these boards"));
        ((ChestBlockEntity) h.getBlockEntity(neighbor)).setItem(0, namedBoards.copy());
        var name = WayfolkTests.spawn(h, home, WayfolkTests.normalPolicy("planks") + """
            jobs.register('restock_plank_fixture',function()
              local ok,why=runChore('planks',64)
              assert(ok,why)
              memory.set('plank_restock_done',true)
              return true
            end)
            function update()
              if memory.get('plank_restock_ready') and not memory.get('plank_restock_done')
                and not memory.get('plank_restock_failure') and not tasks.current() then jobs.start('restock_plank_fixture') end
              tasks.step()
            end
            function on_task_done(_,ok,result)
              if not ok then memory.set('plank_restock_failure',tostring(result)) end
            end
            """);
        var folk = Folks.get(name);
        folk.getInventory().setItem(0, new ItemStack(Items.OAK_LOG));
        folk.getInventory().setItem(1, new ItemStack(Items.OAK_PLANKS, 2));
        h.assertTrue(folk.blockPosition().distSqr(h.absolutePos(source)) > 24 * 24,
            "fixture source must be outside the initial inspection range");
        h.runAfterDelay(3, () -> h.assertTrue("true".equals(WayfolkTests.lua(name, """
            memory.set('house',{wood='oak'})
            memory.set('stock_targets',{planks=8})
            local deadline=wallClock()+1800
            memory.set('fixture_plank_deadline',deadline)
            memory.set('requests',{{id=71,kind='craft',status='blocked',actor='other',recipient='other',
              blockedAt=tick,retryClock=deadline,retryAt=tick+36000,retryClockTick=tick+36000,
              outputs={{item='oak_fence',count=1,delivered=0,ingredientReserve={oak_log=1,oak_planks=2}}}}})
            memory.set('plank_restock_ready',true)
            return true
            """)), "plank task setup failed"));
        int[] generation = {-1};
        h.onEachTick(() -> {
            h.assertTrue(ItemStack.matches(stock.getItem(0), namedLogs), "named logs changed");
            var failure = WayfolkTests.lua(name, "memory.get('plank_restock_failure')");
            if (!failure.equals("nil") && !failure.startsWith("error:"))
                h.fail("plank chore failed: " + failure + "; source=" + stock.getItem(1).getCount()
                    + " delivered=" + WayfolkTests.stored(h, destination, Items.OAK_PLANKS));
            if (generation[0] < 0 && stock.getItem(1).getCount() == 3) {
                h.assertTrue(WayfolkTests.stored(h, destination, Items.OAK_PLANKS) == 0,
                    "planks reached the destination before the source-boundary reload");
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "native reload did not start");
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue(generation[0] >= 0 && WayfolkTests.reloaded(h, folk, generation[0])
                && "true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1];local reserve=r.outputs[1].ingredientReserve
                return memory.get('plank_restock_done') and not tasks.current() and not memory.get('__transfer')
                  and r.status=='blocked' and r.retryClock==memory.get('fixture_plank_deadline')
                  and reserve.oak_log==1 and reserve.oak_planks==2 and r.outputs[1].delivered==0
                  and #((memory.get('storage') or {}).wood or {})==0 and #(memory.get('shared_storage') or {})==0
                """)), "the original chore, reservation or reload did not reconcile");
            h.assertTrue(stock.getItem(1).getCount() == 3 && WayfolkTests.count(name, Items.OAK_LOG) == 1
                && WayfolkTests.count(name, Items.OAK_PLANKS) == 2
                && WayfolkTests.stored(h, destination, Items.OAK_PLANKS) == 8
                && ItemStack.matches(((ChestBlockEntity) h.getBlockEntity(neighbor)).getItem(0), namedBoards),
                "the actual ordinary timber, reserved boards or neighboring chest did not reconcile");
            WayfolkTests.despawn(h, name);
        });
    }
}

