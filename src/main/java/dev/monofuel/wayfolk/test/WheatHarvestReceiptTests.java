package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.CropBlock;
import net.minecraft.world.level.block.FarmBlock;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_farm_capacity")
@PrefixGameTestTemplate(false)
public final class WheatHarvestReceiptTests {
    @GameTest(template = "empty16", timeoutTicks = 2600, batch = "farm_wheat_receipt")
    public static void resumesTheSameFarmAfterLosingARealHarvestReply(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        WayfolkTests.floor(h);
        var crop = new BlockPos(7, 1, 7);
        var chest = new BlockPos(3, 1, 7);
        h.setBlock(crop.north().below(), Blocks.WATER);
        h.setBlock(crop.south(), Blocks.TORCH);
        h.setBlock(crop.below(), Blocks.FARMLAND.defaultBlockState().setValue(FarmBlock.MOISTURE, 7));
        h.setBlock(crop, Blocks.WHEAT.defaultBlockState().setValue(CropBlock.AGE, 7));
        h.setBlock(chest, Blocks.CHEST);
        var at = h.absolutePos(crop);

        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), WayfolkTests.normalPolicy("wait") + """
            local actual=interactBlock
            interactBlock=function(action,x,y,z,details)
              local result,why=actual(action,x,y,z,details)
              if action=='harvest' and result and not memory.get('fixture_wheat_lost') then
                memory.set('fixture_wheat_lost',result.harvested)
                return nil,'fixture lost the reply after the physical wheat cut'
              end
              if action=='placeOrdinaryBlock' and not result then memory.set('fixture_wheat_plant_error',why) end
              return result,why
            end
            jobs.register('wheat_receipt_fixture',function(payload)
              local ok,why=maintainFarm(payload)
              memory.set('fixture_wheat_result',ok and 'done' or (why or 'failed'))
              return ok
            end)
            local checkpoint=jobs.checkpoint
            jobs.checkpoint=function(progress)
              if progress.phase=='maintaining farm' and memory.get('fixture_wheat_lost') and
                  not memory.get('fixture_wheat_released') then
                memory.set('fixture_wheat_planted',true)
                while not memory.get('fixture_wheat_released') do checkpoint(progress);coroutine.yield() end
              end
              checkpoint(progress)
            end
            update=function()
              local plan=memory.get('fixture_wheat_plot')
              if plan and not memory.get('fixture_wheat_result') and not tasks.current() then
                jobs.start('wheat_receipt_fixture',plan)
              end
              tasks.step()
            end
            """);
        var bot = Folks.get(name);
        var inventory = bot.getInventory();
        var named = new ItemStack(Items.WHEAT, 5);
        named.setHoverName(Component.literal("Keep this wheat"));
        inventory.setItem(0, named.copy());
        inventory.setItem(1, new ItemStack(Items.WHEAT_SEEDS, 8));
        inventory.setItem(2, new ItemStack(Items.RAW_IRON, 4));
        h.runAfterDelay(6, () -> {
            h.assertTrue(h.getLevel().getRawBrightness(at, 0) >= 8, "fixture wheat is not sufficiently lit");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
            local due=tick+10000
            memory.set('requests',{{id=71,kind='mine_ore',status='parked',actor='other-owner',
              recipient='other-owner',retryClock=wallClock()+500,retryAt=due,retryClockTick=due,
              item='raw_iron',count=4,yield={raw_iron=4},stored={}}})
            memory.set('fixture_wheat_clock',memory.get('requests')[1].retryClock)
            memory.set('fixture_wheat_plot',{x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d})
            return true
            """.formatted(at.getX(), at.getX(), at.getZ(), at.getZ(), at.getY() - 1))), "fixture setup failed");
        });

        int[] generation = {-1};
        boolean[] released = {false};
        String[] retainedJob = {""};
        h.onEachTick(() -> {
            if (generation[0] >= 0 && !released[0]) {
                if (!WayfolkTests.reloaded(h, bot, generation[0])) return;
                h.assertTrue(retainedJob[0].equals(WayfolkTests.lua(name, "memory.get('__job').id")),
                    "the original farm job was not retained");
                released[0] = true;
                WayfolkTests.lua(name, "memory.set('fixture_wheat_released',true)");
                return;
            }
            String outcome = WayfolkTests.lua(name, "memory.get('fixture_wheat_result')");
            if (outcome.equals("error: no snapshot yet")) return;
            h.assertTrue(outcome.equals("nil") || outcome.equals("done"), "wheat care stopped: " + outcome
                + "; actual harvested receipt=" + WayfolkTests.lua(name, "memory.get('fixture_wheat_lost')")
                + "; placement reply=" + WayfolkTests.lua(name, "memory.get('fixture_wheat_plant_error')")
                + "; block after cut=" + h.getBlockState(crop).getBlock().getName().getString());
            if (generation[0] < 0 && "true".equals(WayfolkTests.lua(name, "memory.get('fixture_wheat_planted')==true"))) {
                h.assertTrue(h.getBlockState(crop).is(Blocks.WHEAT) && !h.getBlockState(crop).getValue(CropBlock.AGE).equals(7),
                    "the original harvested cell must be physically replanted before reload");
                h.assertTrue(WayfolkTests.stored(h, chest, Items.WHEAT) == 0, "storage ran before the planted checkpoint");
                retainedJob[0] = WayfolkTests.lua(name, "memory.get('__job').id");
                server.saveEverything(true, false, true);
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "native reload was not admitted");
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue(released[0] && "done".equals(WayfolkTests.lua(name, "memory.get('fixture_wheat_result')")),
                "the original farm has not completed after reload");
            h.assertTrue(WayfolkTests.stored(h, chest, Items.WHEAT) == 1 && WayfolkTests.count(name, Items.WHEAT) == 5
                && ItemStack.matches(inventory.getItem(0), named), "the exact new wheat or the named stack changed");
            h.assertTrue(WayfolkTests.count(name, Items.RAW_IRON) == 4 && "true".equals(WayfolkTests.lua(name, """
                local other=memory.get('requests')[1]
                return other.id==71 and other.yield.raw_iron==4 and other.retryClock==memory.get('fixture_wheat_clock')
                  and other.recipient=='other-owner' and memory.get('fixture_wheat_lost')==1 and not memory.get('__transfer')
                """)), "the original cut, other request, or held items changed");
            h.assertTrue(h.getBlockState(crop).is(Blocks.WHEAT) && h.getBlockState(crop).getValue(CropBlock.AGE) == 0,
                "the original crop was not replanted exactly once");
            WayfolkTests.despawn(h, name);
        });
    }
}
