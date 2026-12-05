package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Difficulty;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_timber_staging")
@PrefixGameTestTemplate(false)
public class TimberStagingTests {
    @GameTest(template = "empty64x16", timeoutTicks = 4800, batch = "stage_logs")
    public static void stockPassStagesOrdinaryTimberAcrossReload(GameTestHelper h) throws Exception {
        stage(h, false);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 4800, batch = "stage_planks")
    public static void stockedLogsDoNotPreventStagingDistantPlanks(GameTestHelper h) throws Exception {
        stage(h, true);
    }

    static void stageIntoPartialStack(GameTestHelper h) throws Exception {
        stage(h, false, true);
    }

    private static void stage(GameTestHelper h, boolean needsPlanks) throws Exception {
        stage(h, needsPlanks, false);
    }

    private static void stage(GameTestHelper h, boolean needsPlanks, boolean partialRoom) throws Exception {
        h.getLevel().getServer().setDifficulty(Difficulty.PEACEFUL, true);
        for (int x = 0; x < 64; x++) {
            for (int z = 0; z < 16; z++) h.setBlock(x, 0, z, Blocks.STONE);
        }
        var origin = new BlockPos(6, 1, 8);
        var shed = new BlockPos(8, 1, 8);
        var planks = new BlockPos(10, 1, 8);
        var stone = new BlockPos(10, 1, 6);
        var food = new BlockPos(8, 1, 6);
        var metals = new BlockPos(8, 1, 10);
        var furnace = new BlockPos(9, 1, 10);
        var remote = new BlockPos(46, 1, 8);
        var mixed = new BlockPos(11, 1, 10);
        for (var cell : new BlockPos[]{shed, planks, stone, food, metals, remote}) h.setBlock(cell, Blocks.CHEST);
        NewOwnerWoodTests.label(h, shed, "Wood");
        h.setBlock(furnace, Blocks.FURNACE);
        Item stagedItem = needsPlanks ? Items.OAK_PLANKS : Items.OAK_LOG;
        int moved = partialRoom ? 2 : needsPlanks ? 30 : 44;
        int localBefore = partialRoom ? 62 : needsPlanks ? 0 : 20;
        int remoteBefore = needsPlanks ? 30 : 64;
        var workChest = (ChestBlockEntity) h.getBlockEntity(shed);
        workChest.setItem(0, new ItemStack(Items.OAK_LOG, needsPlanks ? 64 : localBefore));
        if (partialRoom) {
            for (int slot = 1; slot < workChest.getContainerSize(); slot++) {
                workChest.setItem(slot, new ItemStack(Items.COBBLESTONE, 64));
            }
        }
        if (needsPlanks) {
            h.setBlock(mixed, Blocks.CHEST);
            ((ChestBlockEntity) h.getBlockEntity(mixed)).setItem(0, new ItemStack(Items.OAK_PLANKS, 2));
        } else {
            ((ChestBlockEntity) h.getBlockEntity(planks)).setItem(0, new ItemStack(Items.OAK_PLANKS, 32));
        }
        ((ChestBlockEntity) h.getBlockEntity(stone)).setItem(0, new ItemStack(Items.TORCH, 32));
        ((ChestBlockEntity) h.getBlockEntity(metals)).setItem(0, new ItemStack(Items.CHARCOAL, 8));
        var foodChest = (ChestBlockEntity) h.getBlockEntity(food);
        foodChest.setItem(0, new ItemStack(Items.WHEAT_SEEDS, 8));
        foodChest.setItem(1, new ItemStack(Items.WHEAT, 64));
        foodChest.setItem(2, new ItemStack(Items.WHEAT, 64));
        var farChest = (ChestBlockEntity) h.getBlockEntity(remote);
        var named = new ItemStack(stagedItem, 8);
        named.setHoverName(Component.literal("Reserved keepsake timber"));
        farChest.setItem(0, named.copy());
        farChest.setItem(1, new ItemStack(stagedItem, remoteBefore));

        String policy = Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")) + "\n" + """
            bestTool=function() return {item='iron_axe'} end
            tools.upkeepNeeds=function() return {},'healthy fixture tools' end
            survival.needsSupplies=function() return false end
            settlement.maintenanceDue=function() return nil end
            jobs.register('stage_fixture',function()
              local logs,choice,why,proposal=observeBaseWork()
              assert(choice=='stage_timber','stock pass chose '..tostring(choice)..': '..tostring(why))
              if logs>0 then memory.set('fixture_loaded_logs',logs) end
              local ok,error=runChore(choice,logs,proposal)
              assert(ok,error)
              local startX,startZ=me.x,me.z
              local after,nextChore=observeBaseWork()
              assert(after>=64 and after==memory.get('fixture_loaded_logs') and nextChore=='wait',
                'the next stock pass did not conserve the complete loaded timber total')
              assert(distanceTo(startX,startZ)<1,'the next stocked pass still walked for wood')
              return true
            end)
            function update()
              local saved=memory.get('__job')
              if saved and saved.kind=='stage_fixture' and not tasks.current() then
                jobs.start(saved.kind,saved.payload)
              end
              tasks.step()
            end
            function on_task_done(_,ok,result)
              if ok then memory.set('timber_test_done',true)
              else memory.set('timber_test_failure',tostring(result)) end
            end
            """;
        String name = WayfolkTests.spawn(h, origin, policy);
        var bot = Folks.get(name);
        var target = h.absolutePos(shed);
        var oven = h.absolutePos(furnace);
        String setup = """
            memory.set('storage_labeled',true)
            memory.set('storage_label_style','wall')
            memory.set('drop_off',{state='complete'})
            memory.set('settlement',{schema=1,roads={},buildings={workshop={state='complete'},
                storage_shed={state='complete',plan={x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d}}}})
            memory.set('furnace',{x=%d,y=%d,z=%d})
            local due=tick+20000
            memory.set('requests',{{id=906,kind='craft',status='blocked',blockedAt=tick,retryAt=due,
              retryClockTick=due,retryClock=wallClock()+1000,outputs={{item='stick',count=4,delivered=0,ingredientReserve={spruce_planks=2}}}}})
            jobs.start('stage_fixture',{})
            """.formatted(target.getX() - 1, target.getX() + 1, target.getZ() - 1, target.getZ() + 1,
                target.getY() - 1, oven.getX(), oven.getY(), oven.getZ());
        boolean[] started = {false}, requested = {false};
        int generation = ReloadCoordinator.generation();
        h.onEachTick(() -> {
            if (requested[0] && !WayfolkTests.reloaded(h, bot, generation)) return;
            if (WayfolkTests.lua(name, "tick").startsWith("error:")) return;
            if (!started[0]) {
                h.assertTrue(!WayfolkTests.lua(name, setup).startsWith("error:"), "timber setup failed");
                started[0] = true;
            }
            String failure = WayfolkTests.lua(name, "memory.get('timber_test_failure')");
            h.assertTrue("nil".equals(failure), "timber staging failed: " + failure);
            if (!requested[0] && WayfolkTests.count(name, stagedItem) == moved) {
                h.assertTrue(WayfolkTests.stored(h, shed, stagedItem) == localBefore, "timber already arrived before reload");
                requested[0] = true;
                ReloadCoordinator.request("native");
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue("true".equals(WayfolkTests.lua(name, "memory.get('timber_test_done')")), "timber staging has not finished");
            h.assertTrue(requested[0] && ReloadCoordinator.generation() > generation, "collected timber was not reloaded");
            h.assertTrue(bot.onGround() && WayfolkTests.count(name, stagedItem) == 0, "wood was not delivered from a grounded position");
            h.assertTrue(WayfolkTests.stored(h, shed, stagedItem) == localBefore + moved
                && farChest.getItem(1).getCount() == remoteBefore - moved, "exact staged timber quantity was not conserved");
            if (partialRoom) {
                h.assertTrue(WayfolkTests.stored(h, shed, Items.COBBLESTONE) == 26 * 64,
                    "workshop staging changed unrelated filled slots");
            }
            h.assertTrue(ItemStack.isSameItemSameTags(farChest.getItem(0), named)
                && farChest.getItem(0).getCount() == 8, "named source timber was moved");
            h.assertTrue((needsPlanks ? WayfolkTests.stored(h, mixed, Items.OAK_PLANKS) == 2
                && WayfolkTests.stored(h, shed, Items.OAK_LOG) == 64 : WayfolkTests.stored(h, planks, Items.OAK_PLANKS) == 32)
                && WayfolkTests.stored(h, metals, Items.CHARCOAL) == 8, "unrelated workshop stock changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local b=memory.get('storage_last_balance');local r=memory.get('requests')[1]
                return memory.get('storage_balance')==nil and memory.get('__transfer')==nil
                  and b.purpose=='worksite_timber' and b.collected==%d and b.stored==%d
                  and r.id==906 and r.status=='blocked' and r.outputs[1].delivered==0
                  and r.outputs[1].ingredientReserve.spruce_planks==2 and r.retryClock>wallClock()
                """.formatted(moved, moved))), "transfer or unrelated request custody changed");
            System.out.println("PASS staged " + moved + " ordinary " + (needsPlanks ? "planks" : "logs")
                + " at the workshop across reload, next supply pass stayed local.");
            WayfolkTests.despawn(h, name);
        });
    }

}
