package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Actual registered private craft executor, vanilla recipes and item transfers.
 * Interpretation and the independent blocked receipt are controlled fixtures. */
@GameTestHolder("wayfolk_craft_ingredients")
@PrefixGameTestTemplate(false)
public class CraftIngredientsTests {
    private static int units(ItemStack s) {
        if(s.isEmpty() || s.hasTag() || s.hasCustomHoverName()) return 0;
        return s.getCount()*(s.is(Items.OAK_LOG)?24:s.is(Items.OAK_PLANKS)?6:s.is(Items.STICK)?3:s.is(Items.OAK_FENCE)?10:s.is(Items.OAK_FENCE_GATE)?24:s.is(Items.CHEST)?48:0);
    }
    private static int plainPlanks(Container c) {
        int n=0;for(int i=0;i<c.getContainerSize();i++){var s=c.getItem(i);if(s.is(Items.OAK_PLANKS)&&!s.hasTag()&&!s.hasCustomHoverName())n+=s.getCount();}return n;
    }
    @GameTest(template="empty16",timeoutTicks=16000)
    public static void ordinaryPrivatePastureSuppliesKeepNamedSourcesAndOtherReceipt(GameTestHelper h) {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer)) throw new IllegalStateException("isolated world required");
        WayfolkTests.floor(h);
        BlockPos source=new BlockPos(3,1,5),sink=new BlockPos(10,1,5),stone=new BlockPos(10,1,9),table=new BlockPos(7,1,8);
        h.setBlock(source,Blocks.CHEST);h.setBlock(sink,Blocks.CHEST);h.setBlock(stone,Blocks.CHEST);h.setBlock(table,Blocks.CRAFTING_TABLE);
        var stock=(Container)h.getBlockEntity(source);var destination=(Container)h.getBlockEntity(sink);var building=(Container)h.getBlockEntity(stone);
        var namedBoards=new ItemStack(Items.OAK_PLANKS,3);namedBoards.setHoverName(Component.literal("Keep named source boards"));
        var namedLogs=new ItemStack(Items.OAK_LOG,2);namedLogs.setHoverName(Component.literal("Keep named source logs"));
        stock.setItem(0,namedBoards.copy());stock.setItem(1,new ItemStack(Items.OAK_PLANKS,64));stock.setItem(2,new ItemStack(Items.OAK_PLANKS,32));
        stock.setItem(3,namedLogs.copy());stock.setItem(4,new ItemStack(Items.OAK_LOG,16));
        var suffix=Long.toString(System.nanoTime()%1000000,36);
        var owner=NewOwnerWoodTests.player(h,"Ci"+suffix,new BlockPos(1,1,14));
        String policy=WayfolkTests.normalPolicy("wait")+"\nsurvival.poll=function() end;decide=function(key) if key:match('^chat_route:') then on_decision(key,'task') elseif key:match('^intent:') then on_decision(key,'craft_items',{items={{item='oak_fence',count=31},{item='oak_fence_gate',count=6},{item='chest',count=1}}}) end return true end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(5,1,4),policy);var folk=Folks.get(name);
        var carriedBoards=new ItemStack(Items.OAK_PLANKS,2);carriedBoards.setHoverName(Component.literal("Keep carried boards"));
        var carriedFence=new ItemStack(Items.OAK_FENCE,2);carriedFence.setHoverName(Component.literal("Keep carried fences"));
        folk.getInventory().setItem(0,carriedBoards.copy());folk.getInventory().setItem(1,carriedFence.copy());folk.getInventory().setItem(2,new ItemStack(Items.RAW_IRON,2));
        boolean[] sent={false},reload={false};int before=ReloadCoordinator.generation();
        h.runAfterDelay(3,()->{
            var server=h.getLevel().getServer();
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),"wayfolk owner "+name+" "+owner.getGameProfile().getName())==1,"owner assignment failed");
            var src=h.absolutePos(source);var dst=h.absolutePos(sink);var dstStone=h.absolutePos(stone);var station=h.absolutePos(table);
            String actor=owner.getUUID().toString();
            WayfolkTests.lua(name,"storage.registerShared({x="+src.getX()+",y="+src.getY()+",z="+src.getZ()+"},'fixture shared ordinary sources');"+
                "storage.register('wood',{x="+dst.getX()+",y="+dst.getY()+",z="+dst.getZ()+"});storage.register('stone',{x="+dstStone.getX()+",y="+dstStone.getY()+",z="+dstStone.getZ()+"});"+
                "memory.set('crafting_table',{x="+station.getX()+",y="+station.getY()+",z="+station.getZ()+"});"+
                "memory.set('request_sequence',34);memory.set('requests',{{id=34,kind='craft',status='blocked',actor='"+actor+"',recipient='"+actor+"',retryAt=tick+100000,retryClock=wallClock()+5000,retryClockTick=tick+100000,blockedAt=tick,outputs={{item='oak_planks',count=8,delivered=0}}}});memory.set('fixture_other_clock',memory.get('requests')[1].retryClock)");
            ReloadCoordinator.privateChat(name,owner.getId(),owner.getGameProfile().getName(),"Please craft 31 oak fences, six oak fence gates and one chest, and put the finished items in shared storage.",actor);
            sent[0]=true;
        });
        h.onEachTick(()->{
            if(!sent[0]) return;
            if(!ItemStack.isSameItemSameTags(stock.getItem(0),namedBoards)||stock.getItem(0).getCount()!=3 || !ItemStack.isSameItemSameTags(stock.getItem(3),namedLogs)||stock.getItem(3).getCount()!=2)
                h.fail("normal crafting moved protected source ingredients: namedBoards="+stock.getItem(0).getCount()+" namedLogs="+stock.getItem(3).getCount());
            String state=WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];return r and r.status or 'none'");
            if(state.equals("blocked")) h.fail("ordinary supply craft blocked: "+WayfolkTests.lua(name,"memory.get('requests')[2].error"));
            if(!reload[0] && WayfolkTests.count(name,Items.STICK)>0) {ReloadCoordinator.request("lua");reload[0]=true;}
        });
        h.succeedWhen(()->{
            h.assertTrue("done".equals(WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];return r and r.status or 'none'")),"supply delivery not complete");
            h.assertTrue(reload[0] && WayfolkTests.reloaded(h,folk,before),"intermediate craft reload not committed");
            h.assertTrue(WayfolkTests.stored(h,sink,Items.OAK_FENCE)==31 && WayfolkTests.stored(h,sink,Items.OAK_FENCE_GATE)==6 && WayfolkTests.stored(h,stone,Items.CHEST)==1,"requested quantities not actually stored");
            int namedCarriedBoards=0,namedCarriedFences=0,woodUnits=0,plain=plainPlanks(stock)+plainPlanks(destination)+plainPlanks(building);
            for(var stack:folk.getInventory().items) {
                woodUnits+=units(stack);
                if(ItemStack.isSameItemSameTags(stack,carriedBoards)) namedCarriedBoards+=stack.getCount();
                if(ItemStack.isSameItemSameTags(stack,carriedFence)) namedCarriedFences+=stack.getCount();
                if(stack.is(Items.OAK_PLANKS)&&!stack.hasTag()&&!stack.hasCustomHoverName())plain+=stack.getCount();
            }
            for(var c:new Container[]{stock,destination,building})for(int i=0;i<c.getContainerSize();i++)woodUnits+=units(c.getItem(i));
            h.assertTrue(woodUnits==960,"ordinary recipe wood conservation failed: "+woodUnits);
            h.assertTrue(namedCarriedBoards==2 && namedCarriedFences==2 && WayfolkTests.count(name,Items.RAW_IRON)==2,"original carried custom/raw stock changed");
            h.assertTrue(plain>=8,"other request's plain-plank reserve consumed");
            String actor=owner.getUUID().toString();
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local rs=memory.get('requests');local other,r=rs[1],rs[2];return other.id==34 and other.status=='blocked' and other.outputs[1].count==8 and other.outputs[1].delivered==0 and other.retryClock==memory.get('fixture_other_clock') and r.id==35 and r.actor=='"+actor+"' and r.recipient=='"+actor+"' and memory.get('__transfer')==nil")),"private receipt/reserve/custody changed");
            h.assertBlockPresent(Blocks.CRAFTING_TABLE,table);
            org.slf4j.LoggerFactory.getLogger("WayfolkCraftIngredients").info("actual normal private craft stored31fences6gates1chest; named source boards3/logs2 and carried boards2/fences2/raw2 retained; ordinary960units/other8plankreceipt/reload/private custody PASS");
            WayfolkTests.despawn(h,name);owner.connection.disconnect(Component.literal("isolated test complete"));
        });
    }
}
