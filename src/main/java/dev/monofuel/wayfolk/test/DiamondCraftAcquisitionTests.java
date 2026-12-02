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

/** Controlled interpretation; ordinary private craft and real acquisition/return. */
@GameTestHolder("wayfolk_diamond_craft_acquisition")
@PrefixGameTestTemplate(false)
public class DiamondCraftAcquisitionTests {
    private static final String GOAL="Please make one diamond pickaxe and put it in shared storage.";
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void samePickaxeGoalMinesIngredientsAndFinishesItsReturnAfterReload(GameTestHelper h) {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))throw new IllegalStateException("isolated world required");
        WayfolkTests.floor(h);
        for(int x=0;x<=34;x++)for(int z=0;z<=10;z++) {
            h.setBlock(x,0,z,Blocks.STONE);
            for(int y=1;y<=8;y++)h.setBlock(x,y,z,(z==0||z==10||x==0||x==34)?Blocks.BEDROCK:Blocks.AIR);
            h.setBlock(x,9,z,Blocks.BEDROCK);
        }
        for(int z=3;z<=5;z++)h.setBlock(28,1,z,Blocks.DIAMOND_ORE);
        var wet=new BlockPos(23,1,8);h.setBlock(wet,Blocks.DIAMOND_ORE);h.setBlock(24,1,8,Blocks.WATER);
        h.setBlock(25,1,8,Blocks.STONE);h.setBlock(24,1,7,Blocks.STONE);h.setBlock(24,1,9,Blocks.STONE);h.setBlock(24,2,8,Blocks.STONE);
        var unstable=new BlockPos(25,1,2);h.setBlock(unstable,Blocks.DIAMOND_ORE);h.setBlock(25,2,2,Blocks.SAND);
        var source=new BlockPos(3,1,5);var tools=new BlockPos(10,1,5);var table=new BlockPos(7,1,7);
        h.setBlock(source,Blocks.CHEST);h.setBlock(tools,Blocks.CHEST);h.setBlock(table,Blocks.CRAFTING_TABLE);
        var stock=(Container)h.getBlockEntity(source);var destination=(Container)h.getBlockEntity(tools);
        var namedPick=new ItemStack(Items.IRON_PICKAXE);namedPick.setHoverName(Component.literal("Keep personal pickaxe"));
        stock.setItem(0,namedPick.copy());stock.setItem(1,new ItemStack(Items.IRON_PICKAXE));
        var owner=NewOwnerWoodTests.player(h,"Dc"+Long.toString(System.nanoTime()%1000000,36),new BlockPos(1,1,14));
        String policy=WayfolkTests.normalPolicy("wait")+"\nsurvival.poll=function() end;decide=function(key) if key:match('^chat_route:') then on_decision(key,'task') elseif key:match('^intent:') then on_decision(key,'craft_items',{items={{item='diamond_pickaxe',count=1}}}) end return true end\n"+
            "local ordinaryCraft=craftRecipe;craftRecipe=function(...) local r=memory.get('requests')[2];assert(r.outputs[1].metalAcquisition.returned,'craft before material return');return ordinaryCraft(...) end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(5,1,4),policy);var folk=Folks.get(name);
        var namedDiamond=new ItemStack(Items.DIAMOND,2);namedDiamond.setHoverName(Component.literal("Keep personal diamonds"));
        var namedStick=new ItemStack(Items.STICK,2);namedStick.setHoverName(Component.literal("Keep personal sticks"));
        folk.getInventory().setItem(0,new ItemStack(Items.DIAMOND,2));folk.getInventory().setItem(1,namedDiamond.copy());
        folk.getInventory().setItem(2,new ItemStack(Items.STICK,4));folk.getInventory().setItem(3,namedStick.copy());
        folk.getInventory().setItem(4,new ItemStack(Items.TORCH,4));
        boolean[] sent={false},reloaded={false},returned={false};int[] generation={0};
        h.runAfterDelay(3,()->{
            var server=h.getLevel().getServer();String actor=owner.getUUID().toString();
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),"wayfolk owner "+name+" "+owner.getGameProfile().getName())==1,"owner assignment failed");
            var src=h.absolutePos(source);var dst=h.absolutePos(tools);var station=h.absolutePos(table);
            WayfolkTests.lua(name,"storage.registerShared({x="+src.getX()+",y="+src.getY()+",z="+src.getZ()+"},'ordinary shared tools');storage.register('tools',{x="+dst.getX()+",y="+dst.getY()+",z="+dst.getZ()+"});"+
                "memory.set('crafting_table',{x="+station.getX()+",y="+station.getY()+",z="+station.getZ()+"});memory.set('request_sequence',34);"+
                "memory.set('requests',{{id=34,kind='craft',status='blocked',sender='FixtureOwner',actor='"+actor+"',recipient='"+actor+"',blockedAt=tick,retryAt=tick+100000,retryClock=wallClock()+5000,retryClockTick=tick+100000,outputs={{item='clock',count=1,delivered=0,ingredientReserve={diamond=2,stick=2}}}}});memory.set('fixture_clock',memory.get('requests')[1].retryClock)");
            ReloadCoordinator.privateChat(name,owner.getId(),owner.getGameProfile().getName(),GOAL,actor);sent[0]=true;
        });
        h.onEachTick(()->{
            if(!sent[0])return;
            String state=WayfolkTests.lua(name,"local r=memory.get('requests')[2];return r and r.status or 'none'");
            if(state.equals("blocked")||state.equals("unsupported"))h.fail("normal diamond craft blocked: "+WayfolkTests.lua(name,"local r=memory.get('requests')[2];return tostring(r.error)..' / '..tostring(r.outputs[1].preparationBlocker)"));
            if(!reloaded[0]&&"true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];local a=r and r.outputs[1].metalAcquisition;return a and (a.step.harvested or 0)==3 and not a.returned or false"))) {
                generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");reloaded[0]=true;
            }
            if("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];local a=r and r.outputs[1].metalAcquisition;return a and a.returned and me.onGround and (me.x-a.returnTo.x)^2+(me.z-a.returnTo.z)^2<1 and math.abs(me.y-a.returnTo.y)<.6 or false")))returned[0]=true;
        });
        h.succeedWhen(()->{
            h.assertTrue("done".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];return r and r.status or 'none'")),"same craft unfinished");
            h.assertTrue(reloaded[0]&&WayfolkTests.reloaded(h,folk,generation[0])&&returned[0],"acquired-material reload or grounded original return not observed");
            h.assertTrue(destination.countItem(Items.DIAMOND_PICKAXE)==1,"exact requested tool not stored");
            for(int z=3;z<=5;z++)h.assertBlockPresent(Blocks.AIR,new BlockPos(28,1,z));
            h.assertBlockPresent(Blocks.DIAMOND_ORE,wet);h.assertBlockPresent(Blocks.WATER,new BlockPos(24,1,8));
            h.assertBlockPresent(Blocks.DIAMOND_ORE,unstable);h.assertBlockPresent(Blocks.SAND,new BlockPos(25,2,2));
            h.assertTrue(ItemStack.matches(stock.getItem(0),namedPick)&&stock.getItem(1).isEmpty(),"shared exact plain prerequisite/custom source changed");
            h.assertTrue(folk.getInventory().items.stream().anyMatch(s->s.is(Items.IRON_PICKAXE)&&!s.hasCustomHoverName()&&s.getDamageValue()==3),"three actual mining tool uses missing");
            h.assertTrue(WayfolkTests.count(name,Items.DIAMOND)==4&&WayfolkTests.count(name,Items.STICK)==4&&WayfolkTests.count(name,Items.TORCH)==4,"plain reserve or unrelated stock changed");
            for(var original:new ItemStack[]{namedDiamond,namedStick})h.assertTrue(folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,original)).mapToInt(ItemStack::getCount).sum()==2,"named recipe stock spent");
            String actor=owner.getUUID().toString();
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local other,r=table.unpack(memory.get('requests'));local o=r.outputs[1];local a=o.metalAcquisition;return r.id==35 and r.kind=='craft' and r.actor=='"+actor+"' and r.recipient=='"+actor+"' and r.source.text=='"+GOAL+"' and o.item=='diamond_pickaxe' and o.count==1 and o.delivered==1 and a.step.item=='diamond' and a.step.harvested==3 and a.returned and a.search.workHops<=6 and #a.search.visited<=24 and a.origin.x==r.materialOrigin.x and a.origin.y==r.materialOrigin.y and a.origin.z==r.materialOrigin.z and other.retryClock==memory.get('fixture_clock') and other.outputs[1].delivered==0 and memory.get('__transfer')==nil and r.toolPreparation==nil")),"same goal/private/reserve/domain/return custody changed");
            System.out.println("PASS same private diamond-pick goal: real distant3ore/toolwear3 -> acquired-material reload -> grounded original return -> one exact tool crafted/stored; starting plain2+named2 diamonds, plain2+named2 sticks, other clock/custom shared pick/unsafe ores preserved; controlled interpretation, not main-world progression");
            Folks.despawn(h.getLevel().getServer(),name);
        });
    }
}
