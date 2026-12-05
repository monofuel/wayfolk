package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.Difficulty;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.FurnaceBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_workshop_furnace")
@PrefixGameTestTemplate(false)
public class LoadedWorkshopFurnaceTests {
    @GameTest(template = "empty64x16", timeoutTicks = 4200)
    public static void placesTheOrdinaryFurnaceFromDistantUnlabeledStock(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated world");
        server.setDifficulty(Difficulty.PEACEFUL, true);
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        for (int x = 2; x <= 39; x++) for (int z = 3; z <= 13; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            for (int y = 1; y <= 4; y++) {
                boolean edge = x == 2 || x == 39 || z == 3 || z == 13 || y == 4;
                h.setBlock(x, y, z, edge ? Blocks.GLASS : Blocks.AIR);
            }
        }
        var start = new BlockPos(5, 1, 8);
        var source = new BlockPos(36, 1, 8);
        var target = new BlockPos(7, 1, 6);
        h.setBlock(source, Blocks.CHEST);
        var stock = (Container) h.getBlockEntity(source);
        var namedStock = new ItemStack(Items.FURNACE, 2);
        namedStock.setHoverName(Component.literal("Keep the stored furnaces"));
        stock.setItem(0, namedStock.copy());
        stock.setItem(1, new ItemStack(Items.FURNACE, 4));
        var name = WayfolkTests.spawn(h, start, WayfolkTests.normalPolicy("wait") + """
            jobs.register('workshop_furnace_fixture',function()
              local key=memory.get('__job').id
              local original=memory.get('fixture_furnace_job')
              assert(not original or original==key,'original furnace preparation changed')
              memory.set('fixture_furnace_job',key)
              local furnace,why=ensureFurnace(memory.get('house'))
              assert(furnace,why)
              memory.set('fixture_furnace_done',true)
              return true
            end)
            function update()
              if memory.get('fixture_furnace_ready') and not memory.get('fixture_furnace_done')
                and not memory.get('fixture_furnace_failed') and not tasks.current() then jobs.start('workshop_furnace_fixture') end
              tasks.step()
            end
            function on_task_done(_,ok,result)
              if not ok then memory.set('fixture_furnace_failed',tostring(result)) end
            end
            """);
        var bot = Folks.get(name);
        var namedCarried = new ItemStack(Items.FURNACE);
        namedCarried.setHoverName(Component.literal("Keep the carried furnace"));
        bot.getInventory().setItem(0, namedCarried.copy());
        bot.getInventory().setItem(1, new ItemStack(Items.FURNACE));
        var low = h.absolutePos(new BlockPos(4, 0, 5));
        var high = h.absolutePos(new BlockPos(10, 0, 11));
        var at = h.absolutePos(target);
        h.runAfterDelay(3, () -> h.assertTrue("true".equals(WayfolkTests.lua(name, """
            local t=wallClock()+1800
            memory.set('fixture_furnace_deadline',t)
            memory.set('requests',{{id=71,kind='craft',status='blocked',actor='other',recipient='other',
              blockedAt=tick,retryClock=t,retryAt=tick+36000,retryClockTick=tick+36000,
              outputs={{item='furnace',count=1,delivered=0}}}})
            memory.set('house',{x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d,door='east',wood='oak'})
            memory.set('fixture_furnace_ready',true)
            return true
            """.formatted(low.getX(), high.getX(), low.getZ(), high.getZ(), low.getY()))), "fixture initialization failed"));
        int[] generation = {-1};
        h.onEachTick(() -> {
            h.assertTrue(ItemStack.matches(stock.getItem(0), namedStock)
                && bot.getInventory().items.stream().anyMatch(s -> ItemStack.matches(s, namedCarried)),
                "the workshop consumed a named furnace");
            String failure = WayfolkTests.lua(name, "memory.get('fixture_furnace_failed')");
            if (!failure.equals("nil") && !failure.startsWith("error:"))
                h.fail("workshop furnace failed: " + failure + "; ordinary source=" + stock.getItem(1).getCount());
            if (generation[0] < 0 && stock.getItem(1).getCount() == 3) {
                h.assertBlockPresent(Blocks.AIR, target);
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "reload did not start");
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue(generation[0] >= 0 && WayfolkTests.reloaded(h, bot, generation[0])
                && "true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1]
                local f=memory.get('furnace')
                return memory.get('fixture_furnace_done') and not tasks.current() and not memory.get('__transfer')
                  and f and f.x==%d and f.y==%d and f.z==%d
                  and r.status=='blocked' and r.retryClock==memory.get('fixture_furnace_deadline')
                  and r.outputs[1].count==1 and r.outputs[1].delivered==0
                  and #((memory.get('storage') or {}).stone or {})==0 and #(memory.get('shared_storage') or {})==0
                """.formatted(at.getX(), at.getY(), at.getZ()))), "furnace site, reserve or original job did not reconcile");
            h.assertTrue(stock.getItem(1).getCount()==3 && WayfolkTests.count(name, Items.FURNACE)==2
                && h.getBlockEntity(target) instanceof FurnaceBlockEntity,
                "the physical ordinary furnace or its remaining stock did not reconcile");
            WayfolkTests.despawn(h,name);
        });
    }
}
