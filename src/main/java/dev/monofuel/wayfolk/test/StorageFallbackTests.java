package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Real local fallback deposits, then one owned receipt across native restart. */
@GameTestHolder("wayfolk_capacity_fallback")
@PrefixGameTestTemplate(false)
public class StorageFallbackTests {
    @GameTest(template="empty16", timeoutTicks=1800)
    public static void fullChestFallbackAndOwnedReloadRetireOnlySettledPressure(GameTestHelper h) {
        if (!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("capacity fixture requires its isolated world");
        WayfolkTests.floor(h);
        h.onEachTick(()->{try {Thread.sleep(50);} catch(InterruptedException e) {Thread.currentThread().interrupt();throw new IllegalStateException(e);}});
        BlockPos full=new BlockPos(4,1,4), spare=new BlockPos(10,1,4);
        h.setBlock(full,Blocks.CHEST);h.setBlock(spare,Blocks.CHEST);
        var first=(ChestBlockEntity)h.getBlockEntity(full);
        for(int i=0;i<27;i++) first.setItem(i,new ItemStack(Items.WHEAT,64));
        first.getItem(0).setHoverName(Component.literal("Keep original full stock"));
        var before=first.saveWithoutMetadata().getList("Items",10).copy();
        var origin=h.absolutePos(BlockPos.ZERO);
        String fa=point(h,full), sb=point(h,spare);
        String body="jobs.registerTransfer('capacity_fixture',function(r,moved) local v=memory.get('fixture_receipt');v.stored=v.stored+moved;memory.set('fixture_receipt',v) end)\n"+
            "jobs.register('capacity_test',function()\n"+
            " if not memory.get('fixture_phase') then\n"+
            "  memory.set('settlement',{schema=1,buildings={home={footprint={x0="+origin.getX()+",x1="+(origin.getX()+15)+",z0="+origin.getZ()+",z1="+(origin.getZ()+15)+"}}},roads={}})\n"+
            "  memory.set('storage',{food={"+fa+","+sb+"}})\n"+
            "  memory.set('fixture_receipt',{id=77,owner='fixture-owner',count=8,stored=0});memory.set('other_receipt',{id=78,owner='other-owner',count=3,status='parked'})\n"+
            "  assert(storage.put('food','^wheat$',8),'ordinary fallback failed');assert(not storage.pendingCategory(),'ordinary local fallback left urgent capacity')\n"+
            "  assert(jobs.transfer('capacity_fixture',"+fa+",'wheat','deposit',8)==0,'full original chest accepted stock')\n"+
            "  assert(storage.pendingCategory()=='food','full source pressure not retained before fallback');memory.set('fixture_phase',2)\n"+
            "  while true do jobs.checkpoint({phase='awaiting isolated reload'});coroutine.yield() end\n"+
            " end\n"+
            " assert(memory.get('fixture_phase')==2,'wrong restored checkpoint')\n"+
            " assert(jobs.transfer('capacity_fixture',"+sb+",'wheat','deposit',8)==8,'owned fallback failed')\n"+
            " assert(not storage.pendingCategory(),'owned local fallback left urgent capacity');assert(memory.get('__transfer')==nil,'transfer not retired')\n"+
            " memory.set('fixture_phase',3);return true\nend)\n"+
            "function update() if not memory.get('done') and not memory.get('failure') and not tasks.current() then jobs.start('capacity_test') end;tasks.step() end\n"+
            "function on_task_done(name,ok,result) if name=='capacity_test' then memory.set('done',ok);if not ok then memory.set('failure',tostring(result)) end end end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(4,1,6),body);
        var bot=Folks.get(name);
        bot.getInventory().setItem(0,new ItemStack(Items.WHEAT,16));
        var custom=new ItemStack(Items.OAK_LOG,2);custom.setHoverName(Component.literal("Preserve personal logs"));
        bot.getInventory().setItem(1,custom);
        bot.getInventory().setItem(2,new ItemStack(Items.STONE_AXE));
        boolean[] restarted={false},finished={false};
        h.onEachTick(()->{
            if(finished[0]) return;
            String error=WayfolkTests.lua(name,"memory.get('failure') or 'none'");
            if(!error.equals("none")&&!error.equals("error: no snapshot yet")) h.fail("capacity executor: "+error);
            if(!restarted[0] && "2".equals(WayfolkTests.lua(name,"memory.get('fixture_phase')"))) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('__job').kind=='capacity_test' and memory.get('fixture_receipt').stored==0 and memory.get('storage_capacity_needed').food==true")),"missing pre-restart checkpoint/pressure");
                restarted[0]=true;
                ReloadCoordinator.stop();Folks.attach(h.getLevel().getServer());ReloadCoordinator.start();
                String result=dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,body);
                h.assertTrue(result.isEmpty(),"restore policy: "+result);
                return;
            }
            if(!"true".equals(WayfolkTests.lua(name,"memory.get('done') or false"))) return;
            h.assertTrue(restarted[0],"native restart was not exercised");
            h.assertTrue(before.equals(first.saveWithoutMetadata().getList("Items",10)),"full chest original contents/NBT changed");
            h.assertTrue(WayfolkTests.stored(h,spare,Items.WHEAT)==16 && WayfolkTests.count(name,Items.WHEAT)==0,"actual deposited stock not conserved");
            h.assertTrue(WayfolkTests.count(name,Items.OAK_LOG)==2 && bot.getInventory().getItem(1).hasCustomHoverName() && WayfolkTests.count(name,Items.STONE_AXE)==1,"personal stock/tool changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('fixture_receipt');local o=memory.get('other_receipt');return r.id==77 and r.count==8 and r.stored==8 and o.id==78 and o.count==3 and o.status=='parked' and memory.get('__transfer')==nil and memory.get('storage_expansion')==nil and (memory.get('minecraft_navigation_metrics') or {}).paths>0")),"receipt/isolation/real navigation not preserved");
            h.assertTrue(bot.onGround() && h.relativeVec(bot.position()).x>7,"fallback did not actually walk to spare storage");
            org.slf4j.LoggerFactory.getLogger("WayfolkCapacity").info("PASS real local storage fallback: full original/NBT unchanged, deposited16, carried0, personal2/tool1 preserved, owned8/reload/other receipt conserved, no pending expansion, actual feet={}",bot.position());
            finished[0]=true;WayfolkTests.despawn(h,name);h.succeed();
        });
    }
    private static String point(GameTestHelper h,BlockPos rel) {
        var p=h.absolutePos(rel);return "{x="+p.getX()+",y="+p.getY()+",z="+p.getZ()+"}";
    }
}
