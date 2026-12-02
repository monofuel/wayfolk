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

/** Normal private request, real furnace/crafting/delivery. Interpretation is controlled. */
@GameTestHolder("wayfolk_craft_acquisition")
@PrefixGameTestTemplate(false)
public class CraftAcquisitionTests {
    private static ItemStack named(net.minecraft.world.item.Item item,int count,String name) {
        var s=new ItemStack(item,count);s.setHoverName(Component.literal(name));return s;
    }
    private static int plain(Container c,net.minecraft.world.item.Item item) {
        int n=0;for(int i=0;i<c.getContainerSize();i++){var s=c.getItem(i);if(s.is(item)&&(!s.hasTag()||(s.isDamageableItem()&&s.getTag().size()==1&&s.getTag().contains("Damage"))))n+=s.getCount();}return n;
    }
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void privatePickaxePreparesOnlyMissingIngotsAndKeepsItsReceipt(GameTestHelper h) {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer)) throw new IllegalStateException("isolated world required");
        WayfolkTests.floor(h);
        var source=new BlockPos(3,1,5);var tools=new BlockPos(10,1,5);var metals=new BlockPos(10,1,9);
        var table=new BlockPos(7,1,8);var furnacePos=new BlockPos(6,1,8);
        for(var p:new BlockPos[]{source,tools,metals})h.setBlock(p,Blocks.CHEST);
        h.setBlock(table,Blocks.CRAFTING_TABLE);h.setBlock(furnacePos,Blocks.FURNACE);
        var stock=(Container)h.getBlockEntity(source);var destination=(Container)h.getBlockEntity(tools);
        var metalStore=(Container)h.getBlockEntity(metals);var furnace=(Container)h.getBlockEntity(furnacePos);
        var namedSource=named(Items.RAW_IRON,2,"Keep named source ore");
        var namedRaw=named(Items.RAW_IRON,2,"Keep carried ore");
        var namedIngots=named(Items.IRON_INGOT,2,"Keep carried ingots");
        var namedPick=named(Items.IRON_PICKAXE,1,"Keep personal pickaxe");
        stock.setItem(0,namedSource.copy());stock.setItem(1,new ItemStack(Items.RAW_IRON,8));
        stock.setItem(2,new ItemStack(Items.COAL,2));stock.setItem(3,new ItemStack(Items.STICK,4));
        stock.setItem(4,new ItemStack(Items.OAK_PLANKS,8));
        furnace.setItem(2,new ItemStack(Items.IRON_INGOT,1));
        var suffix=Long.toString(System.nanoTime()%1000000,36);
        var owner=NewOwnerWoodTests.player(h,"Ca"+suffix,new BlockPos(1,1,14));
        String policy=WayfolkTests.normalPolicy("wait")+"\nsurvival.poll=function() end;decide=function(key) if key:match('^chat_route:') then on_decision(key,'task') elseif key:match('^intent:') then on_decision(key,'craft_items',{items={{item='iron_pickaxe',count=1}}});local r=memory.get('requests')[2];memory.set('fixture_top_delivery',{has=r.delivered~=nil,value=r.delivered}) end return true end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(5,1,4),policy);var folk=Folks.get(name);
        folk.getInventory().setItem(0,namedRaw.copy());folk.getInventory().setItem(1,namedIngots.copy());
        folk.getInventory().setItem(2,namedPick.copy());folk.getInventory().setItem(3,new ItemStack(Items.TORCH,4));
        boolean[] sent={false},reloaded={false};int[] generation={0};
        h.runAfterDelay(3,()->{
            var server=h.getLevel().getServer();
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),"wayfolk owner "+name+" "+owner.getGameProfile().getName())==1,"owner assignment failed");
            var src=h.absolutePos(source);var dst=h.absolutePos(tools);var metal=h.absolutePos(metals);
            var station=h.absolutePos(table);var oven=h.absolutePos(furnacePos);String actor=owner.getUUID().toString();
            WayfolkTests.lua(name,"storage.registerShared({x="+src.getX()+",y="+src.getY()+",z="+src.getZ()+"},'fixture shared raw materials');"+
                "storage.register('metals',{x="+metal.getX()+",y="+metal.getY()+",z="+metal.getZ()+"});storage.register('tools',{x="+dst.getX()+",y="+dst.getY()+",z="+dst.getZ()+"});"+
                "memory.set('crafting_table',{x="+station.getX()+",y="+station.getY()+",z="+station.getZ()+"});memory.set('furnace',{x="+oven.getX()+",y="+oven.getY()+",z="+oven.getZ()+"});"+
                "memory.set('house',{wood='oak'});memory.set('request_sequence',34);memory.set('requests',{{id=34,kind='craft',status='blocked',sender='FixtureOwner',actor='"+actor+"',recipient='"+actor+"',blockedAt=tick,retryAt=tick+100000,retryClock=wallClock()+5000,retryClockTick=tick+100000,outputs={{item='oak_planks',count=8,delivered=0}}}});memory.set('fixture_other_clock',memory.get('requests')[1].retryClock)");
            ReloadCoordinator.privateChat(name,owner.getId(),owner.getGameProfile().getName(),"Please make one iron pickaxe from our raw metal supplies and put it in shared storage.",actor);
            sent[0]=true;
        });
        h.onEachTick(()->{
            if(!sent[0])return;
            if(!ItemStack.isSameItemSameTags(stock.getItem(0),namedSource)||stock.getItem(0).getCount()!=2)h.fail("named source ore changed");
            String state=WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];return r and r.status or 'none'");
            if(state.equals("blocked"))h.fail("normal craft prerequisite blocked: "+WayfolkTests.lua(name,"local r=memory.get('requests')[2];return r.error..' '..tostring(r.outputs[1].preparationBlocker)"));
            if(!reloaded[0]&&"true".equals(WayfolkTests.lua(name,"local b=memory.get('metal_batch');return b and not b.startup and b.inputRemaining==0 and b.remaining>0 or false"))) {
                generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");reloaded[0]=true;
            }
        });
        h.succeedWhen(()->{
            h.assertTrue("done".equals(WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];return r and r.status or 'none'")),"same craft is unfinished");
            h.assertTrue(reloaded[0]&&WayfolkTests.reloaded(h,folk,generation[0]),"smelting reload not committed");
            h.assertTrue(plain(destination,Items.IRON_PICKAXE)==1,"requested plain pickaxe not delivered");
            h.assertTrue(plain(stock,Items.RAW_IRON)==6&&plain(stock,Items.COAL)==1&&plain(stock,Items.STICK)==2&&plain(stock,Items.OAK_PLANKS)==8,"source quantity/reserve conservation failed");
            h.assertTrue(plain(metalStore,Items.IRON_INGOT)==0,"unnecessary ingots produced or left behind");
            for(var original:new ItemStack[]{namedRaw,namedIngots,namedPick}) {
                int n=folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,original)).mapToInt(ItemStack::getCount).sum();
                h.assertTrue(n==original.getCount(),"custom carried stock changed: "+original.getHoverName().getString());
            }
            h.assertTrue(WayfolkTests.count(name,Items.TORCH)==4,"unrelated torch stock changed");
            String actor=owner.getUUID().toString();
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local other,r=table.unpack(memory.get('requests'));local old=memory.get('fixture_top_delivery');return r.id==35 and r.kind=='craft' and r.actor=='"+actor+"' and r.recipient=='"+actor+"' and r.outputs[1].item=='iron_pickaxe' and r.outputs[1].count==1 and r.outputs[1].delivered==1 and (r.delivered~=nil)==old.has and r.delivered==old.value and other.id==34 and other.outputs[1].delivered==0 and other.retryClock==memory.get('fixture_other_clock') and memory.get('metal_batch')==nil and memory.get('__transfer')==nil")),"request identity/delivery/custody changed");
            System.out.println("PASS private iron pickaxe: existing plain ingot1 + fresh smelt2 -> correct tool1 stored; raw6/coal1/stick2/plank8/custom source2+carried2+2+1/other receipt/committed mid-smelt reload retained");
            Folks.despawn(h.getLevel().getServer(),name);
        });
    }
}
