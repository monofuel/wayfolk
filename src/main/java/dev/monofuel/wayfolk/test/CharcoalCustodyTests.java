package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_charcoal_custody")
@PrefixGameTestTemplate(false)
public class CharcoalCustodyTests {
    private static ItemStack named(Item item,int count,String text) {
        var stack=new ItemStack(item,count);
        stack.setHoverName(Component.literal(text));
        return stack;
    }

    @GameTest(template="empty16",timeoutTicks=2000,batch="wood_to_ordinary_torches")
    public static void woodMakesSixteenTorchesInTheOriginalChest(GameTestHelper h) {
        WayfolkTests.floor(h);
        var wood = new BlockPos(4, 1, 5);
        var destination = new BlockPos(10, 1, 5);
        var furnace = new BlockPos(7, 1, 5);
        h.setBlock(wood, Blocks.CHEST);
        h.setBlock(destination, Blocks.CHEST);
        h.setBlock(furnace, Blocks.FURNACE);
        h.setBlock(7, 1, 7, Blocks.CRAFTING_TABLE);
        var source = (Container) h.getBlockEntity(wood);
        source.setItem(0, new ItemStack(Items.OAK_LOG, 16));
        source.setItem(1, new ItemStack(Items.STICK, 20));

        var oven = h.absolutePos(furnace);
        var target = h.absolutePos(destination);
        String name = WayfolkTests.spawn(h, new BlockPos(6, 1, 6), "");
        h.runAfterDelay(2, () -> WayfolkTests.lua(name, """
            memory.set('furnace',{x=%d,y=%d,z=%d})
            memory.set('requests',{{id=7,kind='torches',status='queued',sender='monofuel',count=16,delivered=0,
              destination={x=%d,y=%d,z=%d}}})
            """.formatted(oven.getX(), oven.getY(), oven.getZ(), target.getX(), target.getY(), target.getZ())));
        h.succeedWhen(() -> {
            String status = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[1];return r and r.status");
            if ("blocked".equals(status)) h.fail(WayfolkTests.lua(name, "return memory.get('requests')[1].error"));
            h.assertTrue("done".equals(status), "torch production unfinished");
            h.assertTrue(WayfolkTests.stored(h, destination, Items.TORCH) == 16
                && WayfolkTests.stored(h, wood, Items.TORCH) == 0, "the exact destination did not receive sixteen torches");
            h.assertTrue(WayfolkTests.stored(h, wood, Items.OAK_LOG) == 11
                && WayfolkTests.stored(h, wood, Items.STICK) == 5, "wrong number of logs or sticks consumed");
            h.assertTrue(WayfolkTests.count(name, Items.TORCH) == 4 && WayfolkTests.count(name, Items.OAK_LOG) == 0
                && WayfolkTests.count(name, Items.CHARCOAL) == 0, "torch working stock or furnace inputs changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1]
                return r.count==16 and r.delivered==16 and r.destination.x==%d and r.destination.y==%d and r.destination.z==%d
                  and memory.get('__transfer')==nil and memory.get('charcoal_batch')==nil
                """.formatted(target.getX(), target.getY(), target.getZ()))), "torch or charcoal receipt did not settle");
            WayfolkTests.despawn(h, name);
        });
    }

    @GameTest(template="empty16",timeoutTicks=5000,batch="loaded_charcoal_fuel")
    public static void loadedFurnaceFuelMakesOrdinaryTorches(GameTestHelper h) {
        WayfolkTests.charcoalReusesLoadedFuelWithoutSpendingWorkingSticks(h);
    }

    @GameTest(template="empty16",timeoutTicks=9000,batch="charcoal_prepared_sticks")
    public static void safelyReusesOrdinarySharedSticks(GameTestHelper h) {
        UpkeepTests.fuelFloorSmeltsCharcoalWithoutTorchDemandAcrossReload(h);
    }

    @GameTest(template="empty16",timeoutTicks=9000,batch="charcoal_planks_to_sticks")
    public static void safelyMakesSticksFromOrdinarySharedPlanks(GameTestHelper h) {
        UpkeepTests.fuelFloorPreparesEveryStickBatchFromSharedPlanks(h);
    }

    @GameTest(template="empty16",timeoutTicks=3600,batch="charcoal_named_and_reserved")
    public static void fuelUpkeepSmeltsOrdinaryWoodAcrossReloadKeepingNamedAndReservedStock(GameTestHelper h) {
        var server=h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer,"requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false,server);
        WayfolkTests.floor(h);
        var wood=new BlockPos(3,1,5);
        var oven=new BlockPos(8,1,5);
        var metals=new BlockPos(11,1,7);
        h.setBlock(wood,Blocks.CHEST);
        h.setBlock(oven,Blocks.FURNACE);
        h.setBlock(metals,Blocks.CHEST);
        NewOwnerWoodTests.label(h,metals,"Ores & Metals");

        var woodStock=(Container)h.getBlockEntity(wood);
        var furnace=(Container)h.getBlockEntity(oven);
        var namedLogs=named(Items.OAK_LOG,2,"Kept carried logs");
        var namedSticks=named(Items.STICK,4,"Kept carried sticks");
        var sharedLogs=named(Items.OAK_LOG,4,"Kept shared logs");
        var sharedPlanks=named(Items.OAK_PLANKS,2,"Kept shared planks");
        woodStock.setItem(0,sharedLogs.copy());
        woodStock.setItem(1,new ItemStack(Items.OAK_LOG,3));
        woodStock.setItem(2,sharedPlanks.copy());
        woodStock.setItem(3,new ItemStack(Items.OAK_PLANKS,2));

        var name=WayfolkTests.spawn(h,new BlockPos(5,1,6),WayfolkTests.normalPolicy("wait")+"""
            jobs.register('charcoal_custody',function()
              local ok,why=upkeep.run('fuel')
              memory.set('fixture_result',{ok=ok,why=why or ''})
              return ok
            end)
            update=function()
              if memory.get('fixture_ready') and not memory.get('fixture_result') and not tasks.current() then
                jobs.start('charcoal_custody')
              end
              tasks.step()
            end
            """);
        var bot=Folks.get(name);
        var carried=bot.getInventory();
        carried.setItem(0,namedLogs.copy());
        carried.setItem(1,namedSticks.copy());
        carried.setItem(2,new ItemStack(Items.STICK,2));

        var f=h.absolutePos(oven);
        h.runAfterDelay(3,()->{
            String state=WayfolkTests.legacyChestHint(h,"wood",wood)+WayfolkTests.legacyChestHint(h,"metals",metals)+"""
                memory.set('house',{wood='oak'})
                memory.set('furnace',{x=%d,y=%d,z=%d})
                memory.set('stock_targets',{fuel=2})
                local due=tick+20000
                memory.set('requests',{{id=71,kind='craft',status='blocked',retryAt=due,retryClockTick=due,
                   retryClock=wallClock()+1000,recipient='previous-owner',actor='previous-owner',
                   outputs={{item='chest',count=1,delivered=0,ingredientReserve={stick=2}}}}})
                memory.set('fixture_clock',memory.get('requests')[1].retryClock)
                memory.set('fixture_ready',true)
                return true
                """.formatted(f.getX(),f.getY(),f.getZ());
            h.assertTrue("true".equals(WayfolkTests.lua(name,state)),"fixture fuel setup failed");
        });

        int[] generation={-1};
        h.onEachTick(()->{
            h.assertTrue(!furnace.getItem(0).hasCustomHoverName(),"charcoal upkeep loaded named logs");
            h.assertTrue(!furnace.getItem(1).hasCustomHoverName(),"charcoal upkeep loaded named fuel");
            if(generation[0]>=0&&!WayfolkTests.reloaded(h,bot,generation[0])) return;
            if(generation[0]<0&&"true".equals(WayfolkTests.lua(name,
                "local b=memory.get('charcoal_batch');return b and b.remaining==2 and b.inputRemaining==0 and memory.get('__transfer')==nil"))){
                server.saveEverything(true,false,true);
                generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("native");return;
            }
            var result=WayfolkTests.lua(name,"local r=memory.get('fixture_result');return r and (r.ok and 'done' or r.why) or 'pending'");
            if(result.equals("pending")||result.equals("error: no snapshot yet")) return;
            h.assertTrue(result.equals("done"),"ordinary charcoal upkeep stopped: "+result);
            if(generation[0]<0) h.fail("the actual batch was not observed before completion");
            h.assertTrue(WayfolkTests.stored(h,metals,Items.CHARCOAL)==2&&WayfolkTests.count(name,Items.CHARCOAL)==0,
                "exactly two actual charcoal should reach Metals");
            h.assertTrue(furnace.isEmpty(),"furnace contents were left after the confirmed batch");
            h.assertTrue(ItemStack.matches(carried.getItem(0),namedLogs)&&ItemStack.matches(carried.getItem(1),namedSticks),
                "the carried named wood or fuel was used");
            int plainSticks=0;
            for(var stack:carried.items) if(stack.is(Items.STICK)&&!stack.hasCustomHoverName()) plainSticks+=stack.getCount();
            h.assertTrue(plainSticks==2,"accepted reserved sticks were burned");
            h.assertTrue(ItemStack.matches(woodStock.getItem(0),sharedLogs)&&ItemStack.matches(woodStock.getItem(2),sharedPlanks)
                &&woodStock.getItem(1).getCount()==1&&woodStock.getItem(3).isEmpty(),"wrong logs or planks were used");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"""
                local r=memory.get('requests')[1]
                return r.id==71 and r.retryClock==memory.get('fixture_clock') and r.actor=='previous-owner'
                  and r.outputs[1].ingredientReserve.stick==2 and r.outputs[1].delivered==0
                  and memory.get('charcoal_batch')==nil and memory.get('__transfer')==nil
                """)),"other request or owned furnace custody changed across reload");
            System.out.println("PASS two ordinary charcoal stored across reload with named wood, named fuel and requested sticks intact");
            ((Container)h.getBlockEntity(metals)).clearContent();
            woodStock.clearContent();
            WayfolkTests.despawn(h,name);
            h.succeed();
        });
    }
}
