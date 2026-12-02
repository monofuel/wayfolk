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

/** A real finite no-ore search, return and ordinary retry of the SAME craft goal. */
@GameTestHolder("wayfolk_resource_exhaustion")
@PrefixGameTestTemplate(false)
public class ResourceExhaustionTests {
    @GameTest(template="empty16",timeoutTicks=48000)
    public static void exhaustedCraftMaterialsReturnWithoutRenewingOrRepeatingTheExpedition(GameTestHelper h) {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))throw new IllegalStateException("isolated world required");
        WayfolkTests.floor(h);
        for(int x=0;x<=76;x++)for(int z=0;z<=32;z++) {
            h.setBlock(x,-1,z,Blocks.BEDROCK);h.setBlock(x,0,z,Blocks.STONE);
            for(int y=1;y<=8;y++)h.setBlock(x,y,z,x>0&&x<76&&z>0&&z<32?Blocks.AIR:Blocks.BEDROCK);
            h.setBlock(x,9,z,Blocks.BEDROCK);
        }
        var woodPos=new BlockPos(3,1,2);var stonePos=new BlockPos(9,1,2);var tablePos=new BlockPos(5,1,6);
        h.setBlock(woodPos,Blocks.CHEST);h.setBlock(stonePos,Blocks.CHEST);h.setBlock(tablePos,Blocks.CRAFTING_TABLE);
        var wood=(Container)h.getBlockEntity(woodPos);var stone=(Container)h.getBlockEntity(stonePos);
        wood.setItem(0,new ItemStack(Items.OAK_PLANKS,16));
        var owner=NewOwnerWoodTests.player(h,"Ex"+Long.toString(System.nanoTime()%1000000,36),new BlockPos(1,1,3));
        String policy=WayfolkTests.normalPolicy("wait")+"\nsurvival.poll=function() end;wallClock=function() return 1796000000+math.floor(tick/20) end;"+
            "decide=function(key) if key:match('^chat_route:') then on_decision(key,'task') elseif key:match('^intent:') then local chest=false;for _,c in ipairs(memory.get('pending_chats') or {}) do if c.key==key then chest=c.text:find('chest',1,true)~=nil end end;"+
            "on_decision(key,'craft_items',{items={{item=chest and 'chest' or 'diamond_pickaxe',count=1}}}) end return true end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(5,1,4),policy);var folk=Folks.get(name);
        var namedDiamond=new ItemStack(Items.DIAMOND,2);namedDiamond.setHoverName(Component.literal("Keep personal diamonds"));
        var namedTool=new ItemStack(Items.IRON_PICKAXE);namedTool.setHoverName(Component.literal("Keep personal pickaxe"));
        folk.getInventory().setItem(0,new ItemStack(Items.DIAMOND,2));folk.getInventory().setItem(1,namedDiamond.copy());
        folk.getInventory().setItem(2,new ItemStack(Items.IRON_PICKAXE));folk.getInventory().setItem(3,namedTool.copy());
        folk.getInventory().setItem(4,new ItemStack(Items.TORCH,4));folk.getInventory().setItem(5,new ItemStack(Items.STICK,4));
        boolean[] sent={false},baseWork={false},nearLimitReload={false},terminal={false},terminalReload={false},retried={false};
        int[] generation={0};
        long[] terminalBlockedAt={0};
        double[] afterTerminalDistance={0};
        h.runAfterDelay(3,()->{
            var server=h.getLevel().getServer();String actor=owner.getUUID().toString();
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),"wayfolk owner "+name+" "+owner.getGameProfile().getName())==1,"owner assignment failed");
            var w=h.absolutePos(woodPos);var s=h.absolutePos(stonePos);var t=h.absolutePos(tablePos);
            WayfolkTests.lua(name,"storage.register('wood',{x="+w.getX()+",y="+w.getY()+",z="+w.getZ()+"});storage.register('stone',{x="+s.getX()+",y="+s.getY()+",z="+s.getZ()+"});memory.set('crafting_table',{x="+t.getX()+",y="+t.getY()+",z="+t.getZ()+"});"+
                "memory.set('request_sequence',34);memory.set('requests',{{id=34,kind='craft',status='blocked',sender='FixtureOwner',actor='"+actor+"',recipient='"+actor+"',blockedAt=tick,retryAt=tick+100000,retryClock=wallClock()+5000,retryClockTick=tick+100000,outputs={{item='oak_planks',count=8,delivered=0,ingredientReserve={stick=2}}}}});memory.set('fixture_other_clock',memory.get('requests')[1].retryClock)");
            ReloadCoordinator.privateChat(name,owner.getId(),owner.getGameProfile().getName(),"Make one diamond pickaxe",actor);sent[0]=true;
        });
        h.onEachTick(()->{
            if(!sent[0])return;
            String state=WayfolkTests.lua(name,"local r=memory.get('requests')[2];return r and r.status or 'none'");
            if(state.equals("done")||state.equals("unsupported"))h.fail("missing diamond became completed/unsupported instead of retaining the accepted goal");
            String progress=WayfolkTests.lua(name,"local r=memory.get('requests')[2];local a=r and r.outputs[1].metalAcquisition;return a and tostring(#a.search.visited) or '0'");
            int visited=(int)Double.parseDouble(progress);
            if(visited>=23&&!nearLimitReload[0]) {nearLimitReload[0]=true;generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");}
            boolean returned="true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];local a=r and r.outputs[1].metalAcquisition;return r and r.status=='blocked' and a and a.trip and a.trip.returned or false"));
            if(returned&&!baseWork[0]) {
                WayfolkTests.lua(name,"local a=memory.get('requests')[2].outputs[1].metalAcquisition;memory.set('fixture_first_trip',{origin=a.origin,visited=#a.search.visited})");
                ReloadCoordinator.privateChat(name,owner.getId(),owner.getGameProfile().getName(),"Make one chest and put it in shared storage",owner.getUUID().toString());baseWork[0]=true;
            }
            boolean exhausted="true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];local a=r and r.outputs[1].metalAcquisition;return r and r.status=='blocked' and a and a.trip and a.trip.exhausted and a.trip.returned or false"));
            if(exhausted&&!terminal[0]) {
                var start=h.absolutePos(new BlockPos(5,1,4));
                h.assertTrue(folk.onGround()&&folk.position().distanceToSqr(new net.minecraft.world.phys.Vec3(start.getX()+.5,start.getY(),start.getZ()+.5))<.2,"lifetime exhaustion parked before an actual grounded return");
                WayfolkTests.lua(name,"local r=memory.get('requests')[2];local a=r.outputs[1].metalAcquisition;assert(#a.search.visited==24);memory.set('fixture_terminal',{hops=a.search.workHops,point=a.trip.point,blockedAt=r.blockedAt})");
                terminalBlockedAt[0]=(long)Double.parseDouble(WayfolkTests.lua(name,"memory.get('requests')[2].blockedAt"));
                terminal[0]=true;ReloadCoordinator.request("lua");terminalReload[0]=true;
            }
            if(terminal[0]) {
                var start=h.absolutePos(new BlockPos(5,1,4));
                double dx=folk.getX()-start.getX()-.5,dz=folk.getZ()-start.getZ()-.5;
                afterTerminalDistance[0]=Math.max(afterTerminalDistance[0],Math.sqrt(dx*dx+dz*dz));
                long blocked=(long)Double.parseDouble(WayfolkTests.lua(name,"memory.get('requests')[2].blockedAt or 0"));
                if(exhausted&&blocked>terminalBlockedAt[0])retried[0]=true;
            }
            if(state.equals("blocked")&&"true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];return r.error and r.error:find('work stopped unexpectedly',1,true)~=nil or false")))h.fail("unexpected executor failure in the finite physical search");
        });
        h.succeedWhen(()->{
            h.assertTrue(retried[0],"full actual search/return/reload/later natural retry unfinished");
            h.assertTrue(baseWork[0]&&nearLimitReload[0]&&terminalReload[0]&&WayfolkTests.reloaded(h,folk,generation[0]),"base craft or committed boundary reload unobserved");
            h.assertTrue(afterTerminalDistance[0]<12,"terminal retry repeated a remote expedition");
            h.assertTrue(wood.countItem(Items.OAK_PLANKS)+WayfolkTests.count(name,Items.OAK_PLANKS)==8&&stone.countItem(Items.CHEST)==1,"real base craft or other material custody changed");
            h.assertTrue(WayfolkTests.count(name,Items.DIAMOND)==4&&WayfolkTests.count(name,Items.DIAMOND_PICKAXE)==0&&WayfolkTests.count(name,Items.STICK)==4&&WayfolkTests.count(name,Items.TORCH)==4,"unfulfilled tool goal spent original/reserved supplies");
            h.assertTrue(folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,namedDiamond)).mapToInt(ItemStack::getCount).sum()==2&&folk.getInventory().items.stream().anyMatch(s->ItemStack.matches(s,namedTool)),"custom stock changed");
            h.assertTrue(folk.getInventory().items.stream().anyMatch(s->s.is(Items.IRON_PICKAXE)&&!s.hasCustomHoverName()&&s.getDamageValue()==0),"finite no-ore search damaged the ordinary pick");
            String actor=owner.getUUID().toString();
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local other,r,c=table.unpack(memory.get('requests'));local a=r.outputs[1].metalAcquisition;local f=memory.get('fixture_first_trip');local last=memory.get('fixture_terminal');return #memory.get('requests')==3 and r.id==35 and r.kind=='craft' and r.status=='blocked' and r.actor=='"+actor+"' and r.recipient=='"+actor+"' and r.source.text=='Make one diamond pickaxe' and r.outputs[1].item=='diamond_pickaxe' and r.outputs[1].count==1 and r.outputs[1].delivered==0 and a.step.harvested==0 and (a.step.breaks or 0)==0 and #a.search.visited==24 and a.search.workHops==last.hops and a.search.workHops<=6 and a.trip.exhausted and a.trip.returned and not a.returned and a.origin.x==f.origin.x and a.origin.y==f.origin.y and a.origin.z==f.origin.z and c.id==36 and c.status=='done' and c.outputs[1].delivered==1 and other.retryClock==memory.get('fixture_other_clock') and other.outputs[1].delivered==0 and memory.get('__transfer')==nil")),"same original request/domain/history/other private custody changed");
            for(int x=0;x<=76;x++)for(int z=0;z<=32;z++){h.assertBlockPresent(Blocks.STONE,new BlockPos(x,0,z));h.assertBlockPresent(Blocks.BEDROCK,new BlockPos(x,-1,z));}
            System.out.println("PASS real finite24-area craft-material search -> actual original grounded return -> committed boundary reload -> SAME accepted craft goal later natural retry without renewed hops/remote expedition. Separate chest1/planks8, diamonds plain2+named2/sticks4/tools/torches/private/other clocks strict; no ore or completion fabricated. Controlled interpretation/integer test clock, not main acceptance.");
            Folks.despawn(h.getLevel().getServer(),name);
        });
    }
}
