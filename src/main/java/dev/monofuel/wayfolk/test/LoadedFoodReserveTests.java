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
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.CropBlock;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_food_reserve")
@PrefixGameTestTemplate(false)
public final class LoadedFoodReserveTests {
    @GameTest(template = "empty64x16", timeoutTicks = 2500)
    public static void distantUnlabeledWheatSatisfiesUpkeepReserve(GameTestHelper h) throws Exception {
        verifyUpkeepReserve(h, 0, false);
    }

    @GameTest(templateNamespace = "wayfolk_held_farm_wheat", template = "empty64x16", timeoutTicks = 2500)
    public static void newHarvestIsStoredWhilePreviouslyCarriedWheatStaysHeld(GameTestHelper h) throws Exception {
        verifyUpkeepReserve(h, 2, false);
    }

    @GameTest(templateNamespace = "wayfolk_farm_harvest_reload", template = "empty64x16", timeoutTicks = 2500)
    public static void nativeReloadRetainsTheFirstWheatUntilBothCropsAreStored(GameTestHelper h) throws Exception {
        verifyUpkeepReserve(h, 0, true);
    }

    private static void verifyUpkeepReserve(GameTestHelper h, int previouslyHeld, boolean interruptHarvest) throws Exception {
        var server = h.getLevel().getServer();
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        WayfolkTests.floor(h);
        BlockPos food = new BlockPos(2, 1, 3);
        BlockPos stocked = new BlockPos(36, 1, 7);
        BlockPos left = new BlockPos(7, 1, 7);
        BlockPos gap = new BlockPos(8, 1, 7);
        BlockPos right = new BlockPos(interruptHarvest ? 12 : 9, 1, 7);
        h.setBlock(food, Blocks.CHEST);
        NewOwnerWoodTests.label(h, food, "Food");
        h.setBlock(stocked, Blocks.CHEST);
        h.setBlock(gap.north().below(), Blocks.WATER);
        h.setBlock(gap.south(), Blocks.TORCH);
        for (var root : new BlockPos[]{left, gap, right}) h.setBlock(root.below(), Blocks.FARMLAND);
        h.setBlock(left, Blocks.WHEAT.defaultBlockState().setValue(CropBlock.AGE, 7));
        h.setBlock(right, Blocks.WHEAT.defaultBlockState().setValue(CropBlock.AGE, 7));
        var source = (Container) h.getBlockEntity(stocked);
        source.setItem(0, new ItemStack(Items.WHEAT, 64));
        source.setItem(1, new ItemStack(Items.WHEAT, 64));
        source.setItem(2, new ItemStack(Items.WHEAT, 2));
        var named = new ItemStack(Items.WHEAT, 6);
        named.setHoverName(Component.literal("Wheat keepsake"));
        source.setItem(3, named.copy());

        String policy = Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")) + "\n" + """
            jobs.register('loaded_food_reserve',function(payload)
              local supplies=storage.loadedIngredients()
              local total=supplies and supplies.wheat and supplies.wheat.count
              local ok,why=runChore('farm',64)
              memory.set('fixture_'..payload.phase,{ok=ok,total=total,reason=why})
              return ok,why
            end)
            function update()
              if tasks.current() then tasks.step() end
            end
            """;
        String name = WayfolkTests.spawn(h, new BlockPos(6, 1, 7), policy);
        var folk = Folks.get(name);
        folk.getInventory().setItem(0, new ItemStack(Items.WOODEN_HOE));
        folk.getInventory().setItem(1, new ItemStack(Items.WHEAT_SEEDS, 8));
        if (previouslyHeld > 0) folk.getInventory().setItem(2, new ItemStack(Items.WHEAT, previouslyHeld));
        BlockPos from = h.absolutePos(left);
        BlockPos to = h.absolutePos(right);
        h.runAfterDelay(3, () -> {
            String setup = """
                memory.set('farm',{x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d});
                memory.set('requests',{{id=99,kind='craft',status='blocked',actor='other',recipient='other',
                  retryClock=1770000000,outputs={{item='bread',count=1,ingredientReserve={wheat=2}}}}});
                jobs.start('loaded_food_reserve',{phase='stocked'});
                """.formatted(from.getX(), to.getX(), from.getZ(), to.getZ(), from.getY()-1);
            h.assertTrue(!WayfolkTests.lua(name, setup).startsWith("error:"), "farm setup failed");
        });
        int generation = ReloadCoordinator.generation();
        boolean[] reload = {false}, consumed = {false};
        int[] harvestGeneration = {-1};
        boolean[] harvestResumed = {false};
        h.onEachTick(() -> {
            if ("true".equals(WayfolkTests.lua(name, "return memory.get('fixture_stocked')~=nil and not tasks.current()"))
                    && !reload[0]) {
                h.assertTrue("true".equals(WayfolkTests.lua(name, "return memory.get('fixture_stocked').total==130")),
                    "expected to see 130 loaded ordinary wheat");
                String result = WayfolkTests.lua(name, "local r=memory.get('fixture_stocked');return r.ok and 'done' or r.reason");
                h.assertTrue("done".equals(result), "farm action failed: " + result);
                h.assertTrue(h.getBlockState(left).getValue(CropBlock.AGE)==7
                        && h.getBlockState(right).getValue(CropBlock.AGE)==7
                        && WayfolkTests.stored(h, food, Items.WHEAT)==0,
                    "two mature wheat crops changed despite the loaded ordinary reserve");
                h.assertBlockPresent(Blocks.WHEAT, gap);
                h.assertTrue(WayfolkTests.count(name, Items.WHEAT_SEEDS)==7, "the empty cell needs exactly one seed");
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "reload did not start");
                reload[0] = true;
            }
            if (reload[0] && !consumed[0] && WayfolkTests.reloaded(h, folk, generation)) {
                h.assertTrue(source.getItem(2).getCount()==2, "unlabeled ordinary wheat was changed");
                source.setItem(2, ItemStack.EMPTY);
                consumed[0] = true;
                WayfolkTests.lua(name, "jobs.start('loaded_food_reserve',{phase='depleted'})");
            }
            if (!interruptHarvest || !consumed[0]) return;
            var first = h.getBlockState(left);
            var second = h.getBlockState(right);
            boolean secondMature = second.is(Blocks.WHEAT) && second.getValue(CropBlock.AGE) == 7;
            if (harvestGeneration[0] < 0 && WayfolkTests.count(name, Items.WHEAT) == previouslyHeld + 1
                    && (!first.is(Blocks.WHEAT) || first.getValue(CropBlock.AGE) == 0)
                    && secondMature) {
                h.assertTrue(WayfolkTests.stored(h, food, Items.WHEAT) == 0, "harvest was already stored");
                harvestGeneration[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "mid-harvest reload did not start");
            }
            if (harvestGeneration[0] >= 0 && !harvestResumed[0] && WayfolkTests.reloaded(h, folk, harvestGeneration[0])) {
                h.assertTrue(secondMature && WayfolkTests.count(name, Items.WHEAT) == previouslyHeld + 1,
                    "the committed reload did not interrupt between the two physical harvests");
                String resumed = WayfolkTests.lua(name, """
                    local job=memory.get('__job')
                    if not job or job.kind~='loaded_food_reserve' or job.payload.phase~='depleted' then return false end
                    if not tasks.current() then jobs.start(job.kind,job.payload) end
                    return true
                    """);
                h.assertTrue("true".equals(resumed), "the original farm job was not available to resume: " + resumed);
                harvestResumed[0] = true;
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue(!interruptHarvest || harvestResumed[0], "no native reload between the two harvests");
            String status = WayfolkTests.lua(name, """
                local r=memory.get('fixture_depleted')
                if not r or tasks.current() then return 'still working' end
                if not r.ok then return r.reason end
                if r.total~=128 then return 'unexpected loaded wheat: '..tostring(r.total) end
                return 'done'
                """);
            h.assertTrue(consumed[0] && "done".equals(status), "the same farm has not responded to ordinary consumption: " + status);
            int delivered = WayfolkTests.stored(h, food, Items.WHEAT);
            int carried = WayfolkTests.count(name, Items.WHEAT);
            int leftAge = h.getBlockState(left).getValue(CropBlock.AGE);
            int rightAge = h.getBlockState(right).getValue(CropBlock.AGE);
            h.assertTrue(delivered == 2 && carried == previouslyHeld && leftAge == 0 && rightAge == 0,
                "expected two new wheat in Food, retained wheat and two replants, but Food=" + delivered
                    + ", distant stock=" + source.countItem(Items.WHEAT) + ", carried=" + carried
                    + ", ages=" + leftAge + "/" + rightAge);
            h.assertTrue(ItemStack.matches(source.getItem(3), named) && source.getItem(0).getCount()==64
                    && source.getItem(1).getCount()==64, "named or ordinary stock at the other chest was changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1]
                return r.id==99 and r.actor=='other' and r.recipient=='other' and r.retryClock==1770000000
                  and r.outputs[1].ingredientReserve.wheat==2 and not memory.get('__transfer')
                  and not next(memory.get('storage') or {})
                """)), "another request's reserve or deadline changed");
            WayfolkTests.despawn(h, name);
        });
    }
}
