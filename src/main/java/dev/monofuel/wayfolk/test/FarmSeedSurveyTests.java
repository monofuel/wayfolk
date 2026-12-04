package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Difficulty;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.CropBlock;
import net.minecraft.world.level.block.FarmBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_farm_seed_survey")
@PrefixGameTestTemplate(false)
public class FarmSeedSurveyTests {
    @GameTest(template="empty64x16", timeoutTicks=1600, batch="stocked_seed_survey")
    public static void plantedStockedFarmSkipsDistantSeedVisit(GameTestHelper h) throws Exception {
        run(h, false);
    }

    @GameTest(template="empty64x16", timeoutTicks=2500, batch="needed_seed_survey")
    public static void emptyFarmCellStillGetsDistantSeeds(GameTestHelper h) throws Exception {
        run(h, true);
    }

    private static void run(GameTestHelper h, boolean needsSeed) throws Exception {
        h.getLevel().getServer().setDifficulty(Difficulty.PEACEFUL, true);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0,h.getLevel().getServer());
        // Keep the surrounding superflat water out of the real walking route.
        for (int x = 0; x < 56; x++) {
            for (int z = 4; z < 13; z++) {
                h.setBlock(x, 0, z, Blocks.STONE);
                h.setBlock(x, 8, z, Blocks.STONE);
                boolean edge = x == 0 || x == 55 || z == 4 || z == 12;
                for (int y = 1; y < 8; y++) h.setBlock(x, y, z, edge ? Blocks.STONE : Blocks.AIR);
            }
        }
        var start = new BlockPos(6, 1, 8);
        var wheat = new BlockPos(9, 1, 8);
        var second = wheat.east();
        var food = new BlockPos(5, 1, 10);
        var seeds = new BlockPos(38, 1, 8);
        var wood = new BlockPos(5, 1, 6);
        var stone = new BlockPos(7, 1, 6);
        var metals = new BlockPos(7, 1, 10);
        var furnace = h.absolutePos(new BlockPos(9, 1, 10));
        h.setBlock(9, 1, 10, Blocks.FURNACE);
        h.setBlock(10, 1, 7, Blocks.TORCH);
        var soil = Blocks.FARMLAND.defaultBlockState().setValue(FarmBlock.MOISTURE,7);
        for (var crop : new BlockPos[]{wheat, second}) h.setBlock(crop.below(),soil);
        for (var chest : new BlockPos[]{food, seeds, wood, stone, metals}) h.setBlock(chest, Blocks.CHEST);
        put(h, food, 0, new ItemStack(Items.WHEAT, 64));
        put(h, food, 1, new ItemStack(Items.WHEAT, 64));
        put(h, seeds, 0, new ItemStack(Items.WHEAT_SEEDS, 16));
        put(h, wood, 0, new ItemStack(Items.OAK_LOG, 64));
        put(h, wood, 1, new ItemStack(Items.OAK_PLANKS, 32));
        put(h, stone, 0, new ItemStack(Items.TORCH, 32));
        put(h, metals, 0, new ItemStack(Items.COAL, 8));

        String policy = Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")) + "\n" + """
            bestTool=function() return {item='iron_axe'} end
            tools.upkeepNeeds=function() return {},'healthy tools' end
            survival.needsSupplies=function() return false end
            settlement.maintenanceDue=function() return nil end
            decide=function(key,_,options)
              on_decision(key,options.farm and 'farm' or 'wait')
              return true
            end
            jobs.register('seed_survey_fixture',function()
              local logs,choice,why=observeBaseWork()
              memory.set('seed_survey_choice',choice or why)
              if choice=='farm' then assert(runChore(choice,logs)) end
              return true
            end)
            function update()
              if tasks.current() then tasks.step() end
            end
            function on_task_done(_,ok,result)
              memory.set('seed_survey_result',ok and 'done' or tostring(result))
            end
            """;
        String name = WayfolkTests.spawn(h, start, policy);
        var bot = Folks.get(name);
        var departure = bot.position();
        var first = h.absolutePos(wheat);
        var last = h.absolutePos(second);
        String setup = WayfolkTests.chestRegistration(h,"food",food)
            + WayfolkTests.chestRegistration(h,"food",seeds)
            + WayfolkTests.chestRegistration(h,"wood",wood)
            + WayfolkTests.chestRegistration(h,"stone",stone)
            + WayfolkTests.chestRegistration(h,"metals",metals) + """
            memory.set('farm',{x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d})
            memory.set('storage_labeled',true)
            memory.set('storage_label_style','wall')
            memory.set('drop_off',{state='complete'})
            memory.set('settlement',{schema=1,roads={},buildings={workshop={state='complete'},storage_shed={state='complete'}}})
            memory.set('furnace',{x=%d,y=%d,z=%d})
            jobs.start('seed_survey_fixture')
            """.formatted(first.getX(), last.getX(), first.getZ(), last.getZ(), first.getY()-1,
                furnace.getX(), furnace.getY(), furnace.getZ());
        boolean[] started = {false};
        double[] maxTravel = {0};
        h.onEachTick(() -> {
            maxTravel[0] = Math.max(maxTravel[0], bot.position().distanceTo(departure));
            if (!started[0]) {
                if (h.getLevel().getRawBrightness(first,0)<8 || h.getLevel().getRawBrightness(last,0)<8
                    || WayfolkTests.lua(name,"tick").startsWith("error:")) return;
                var mature = Blocks.WHEAT.defaultBlockState().setValue(CropBlock.AGE, 7);
                h.assertTrue(mature.canSurvive(h.getLevel(),first) && mature.canSurvive(h.getLevel(),last),
                    "fixture farmland cannot support wheat");
                h.setBlock(wheat,mature);
                if (!needsSeed) h.setBlock(second,mature);
                h.assertTrue(!WayfolkTests.lua(name,setup).startsWith("error:"),"seed survey setup failed");
                started[0] = true;
                return;
            }
            String result = WayfolkTests.lua(name,"memory.get('seed_survey_result')");
            if (result.equals("nil")) return;
            h.assertTrue(result.equals("done"),"seed survey result: " + result);
            String choice = WayfolkTests.lua(name,"memory.get('seed_survey_choice')");
            int remaining = WayfolkTests.stored(h,seeds,Items.WHEAT_SEEDS);
            System.out.printf("seed survey replant=%s choice=%s maxTravel=%.1f remaining=%d%n",
                needsSeed,choice,maxTravel[0],remaining);
            h.assertTrue(WayfolkTests.stored(h,food,Items.WHEAT)==128,"survey changed the shared wheat reserve");
            h.assertTrue(h.getBlockState(wheat).getValue(CropBlock.AGE)==7,"survey removed the first mature crop");
            if (needsSeed) {
                int carried = bot.getInventory().items.stream().filter(s -> s.is(Items.WHEAT_SEEDS))
                    .mapToInt(ItemStack::getCount).sum();
                h.assertTrue(choice.equals("farm") && h.getBlockState(second).is(Blocks.WHEAT),
                    "the empty farm cell did not get distant seeds: " + choice);
                h.assertTrue(maxTravel[0]>25 && remaining+carried==15,"distant seed transfer did not conserve the planted seed");
            } else {
                h.assertTrue(maxTravel[0]<1,"a fully planted stocked farm sent the bot on a distant seed trip");
                h.assertTrue(remaining==16 && h.getBlockState(second).getValue(CropBlock.AGE)==7,
                    "the stocked survey changed the seeds or crops");
            }
            WayfolkTests.despawn(h,name);
            h.succeed();
        });
    }

    private static void put(GameTestHelper h, BlockPos pos, int slot, ItemStack stack) {
        ((ChestBlockEntity)h.getBlockEntity(pos)).setItem(slot, stack);
    }
}
