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
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_bulk_balance")
@PrefixGameTestTemplate(false)
public class BulkBalanceTests {
    @GameTest(template="empty16",timeoutTicks=3800)
    public static void fullWorkshopMovesTwoOrdinaryStacksAfterChangedSlotAndReload(GameTestHelper h) {
        var server=h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer,"requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false,server);
        WayfolkTests.floor(h);
        var source=new BlockPos(3,1,5);
        var target=new BlockPos(12,1,8);
        var personal=new BlockPos(13,1,13);
        for(var chest:new BlockPos[]{source,target,personal}) h.setBlock(chest,Blocks.CHEST);
        var workshop=(Container)h.getBlockEntity(source);
        var bulk=(Container)h.getBlockEntity(target);
        var privateStock=(Container)h.getBlockEntity(personal);
        for(int i=0;i<3;i++) workshop.setItem(i,new ItemStack(Items.COBBLESTONE,64));
        var granite=new ItemStack(Items.GRANITE,64);
        granite.setHoverName(Component.literal("Retained granite"));
        for(int i=3;i<27;i++) workshop.setItem(i,granite.copy());
        var named=new ItemStack(Items.COBBLESTONE,64);
        named.setHoverName(Component.literal("Do not move these stones"));
        privateStock.setItem(0,named.copy());
        workshop.setItem(3,named.copy());

        var name=WayfolkTests.spawn(h,new BlockPos(5,1,5),WayfolkTests.normalPolicy("wait")+"""
            local transfer=jobs.transfer
            jobs.transfer=function(handler,target,item,direction,count,slot,...)
              if handler=='storage_balance' and direction=='withdraw' and not memory.get('fixture_swap_done') then
                memory.set('fixture_slot',slot or 0)
                while not memory.get('fixture_swap_done') do coroutine.yield() end
              end
              return transfer(handler,target,item,direction,count,slot,...)
            end
            jobs.register('bulk_test',function()
              local ok,why=upkeep.run('storage_capacity')
              if ok and (memory.get('storage_capacity_needed') or {}).stone then ok,why=upkeep.run('storage_capacity') end
              memory.set('fixture_result',{ok=ok,why=why or ''})
              return ok
            end)
            update=function()
              if memory.get('fixture_ready') and not memory.get('fixture_result') and not tasks.current() then
                jobs.start('bulk_test')
              end
              tasks.step()
            end
            """);
        var bot=Folks.get(name);
        var a=h.absolutePos(source);
        var b=h.absolutePos(target);
        h.runAfterDelay(3,()->{
            String setup="""
                memory.set('settlement',{schema=1,roads={},buildings={
                  workshop={state='complete',plan={x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d}},
                  bulk_store={state='complete',plan={x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d}}}})
                memory.set('storage_capacity_needed',{stone=true})
                memory.set('storage_capacity_sources',{stone={x=%d,y=%d,z=%d}})
                memory.set('fixture_ready',true)
                return true
                """.formatted(a.getX()-1,a.getX()+1,a.getZ()-1,a.getZ()+1,a.getY()-1,
                    b.getX()-1,b.getX()+1,b.getZ()-1,b.getZ()+1,b.getY()-1,a.getX(),a.getY(),a.getZ());
            h.assertTrue("true".equals(WayfolkTests.lua(name,setup)),"bulk balance fixture setup failed");
        });

        int[] slot={-1},generation={-1};
        boolean[] resumed={false};
        h.onEachTick(()->{
            if(slot[0]<0){
                var text=WayfolkTests.lua(name,"memory.get('fixture_slot') or -1");
                if(text.equals("error: no snapshot yet")) return;
                if(text.equals("-1")) {
                    var result=WayfolkTests.lua(name,"local r=memory.get('fixture_result');return r and (r.ok and 'done' or r.why) or 'pending'");
                    h.assertTrue(result.equals("pending"),"balance stopped before selecting the first ordinary slot: "+result);
                    return;
                }
                slot[0]=(int)Double.parseDouble(text);
                var original=workshop.getItem(slot[0]);
                h.assertTrue(slot[0]==0&&original.is(Items.COBBLESTONE)&&original.getCount()==64&&!original.hasCustomHoverName(),
                    "the planned source was not the first ordinary stack");
                workshop.setItem(slot[0],privateStock.getItem(0));
                privateStock.setItem(0,original);
                WayfolkTests.lua(name,"memory.set('fixture_swap_done',true)");
                return;
            }

            h.assertTrue(ItemStack.matches(workshop.getItem(slot[0]),named),"bulk balance withdrew the replacement named stone");
            if(generation[0]>=0&&!WayfolkTests.reloaded(h,bot,generation[0])) {
                try { Thread.sleep(5); }
                catch (InterruptedException error) { Thread.currentThread().interrupt(); throw new IllegalStateException(error); }
                return;
            }
            var result=WayfolkTests.lua(name,"local r=memory.get('fixture_result');return r and (r.ok and 'done' or r.why) or 'pending'");
            if(result.equals("pending")) return;
            if(generation[0]<0){
                h.assertTrue(result.contains("the selected ordinary source changed"),"expected an ordinary-source refusal: "+result);
                h.assertTrue("true".equals(WayfolkTests.lua(name,"""
                    local b=memory.get('storage_balance')
                    return b and b.count==128 and b.collected==0 and b.stored==0 and memory.get('__transfer')==nil
                    """)),"the refused withdrawal changed its durable batch");
                server.saveEverything(true,false,true);
                generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("native");return;
            }
            if(!resumed[0]){
                h.assertTrue("true".equals(WayfolkTests.lua(name,"""
                    local b=memory.get('storage_balance')
                    return b and b.count==128 and b.collected==0 and b.stored==0 and memory.get('__transfer')==nil
                    """)),"the exact undelivered batch did not survive reload");
                WayfolkTests.lua(name,"memory.set('fixture_result',nil)");
                resumed[0]=true;return;
            }
            h.assertTrue(result.equals("done"),"bulk balance did not resume: "+result);
            h.assertTrue(workshop.getItem(1).isEmpty()&&workshop.getItem(2).isEmpty()&&
                WayfolkTests.stored(h,target,Items.COBBLESTONE)==128&&WayfolkTests.count(name,Items.COBBLESTONE)==0,
                "exactly two ordinary stacks should move and free two source slots");
            h.assertTrue(ItemStack.matches(workshop.getItem(3),named),"the existing named stone was moved");
            for(int i=4;i<27;i++) h.assertTrue(ItemStack.matches(workshop.getItem(i),granite),"named filler was moved");
            HarvestDepositTests.assertOrdinaryStorage(h,bulk,"named stone reached bulk storage");
            h.assertTrue(ItemStack.matches(privateStock.getItem(0),new ItemStack(Items.COBBLESTONE,64)),"private chest was accessed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"""
                local b=memory.get('storage_last_balance')
                return b and b.item=='cobblestone' and b.count==128 and b.collected==128 and b.stored==128
                  and memory.get('storage_balance')==nil and memory.get('__transfer')==nil and next(memory.get('storage') or {})==nil
                  and not (memory.get('storage_capacity_needed') or {}).stone
                """)),"durable movement or unregistered storage changed");
            System.out.println("PASS bulk balance preserved named stone and moved two ordinary stacks in the same batch after reload");
            WayfolkTests.despawn(h,name);
            h.succeed();
        });
    }
}
