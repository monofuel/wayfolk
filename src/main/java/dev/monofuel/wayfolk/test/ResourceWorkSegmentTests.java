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

/** Real passage/return/base craft/resume; controlled interpretation and tick clock. */
@GameTestHolder("wayfolk_resource_work_segments")
@PrefixGameTestTemplate(false)
public class ResourceWorkSegmentTests {
    @GameTest(template="empty16",timeoutTicks=12000)
    public static void sameResourceGoalReturnsWorksAtBaseReloadsAndContinuesItsReachedPassage(GameTestHelper h) {
        exercise(h,false);
    }

    static void exercise(GameTestHelper h,boolean refuseUncutAccess) {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))throw new IllegalStateException("isolated world required");
        WayfolkTests.floor(h);
        for(int x=0;x<=76;x++)for(int z=0;z<=8;z++) {
            h.setBlock(x,-1,z,refuseUncutAccess?Blocks.STONE:Blocks.BEDROCK);h.setBlock(x,0,z,Blocks.STONE);
            for(int y=1;y<=8;y++)h.setBlock(x,y,z,(x>0&&x<76&&(z==4||x<=10&&z>=2&&z<=6))?Blocks.AIR:Blocks.BEDROCK);
            h.setBlock(x,9,z,Blocks.BEDROCK);
        }
        var ore=new BlockPos(68,1,4);h.setBlock(ore,Blocks.DIAMOND_ORE);
        var woodPos=new BlockPos(3,1,2);var metalsPos=new BlockPos(7,1,2);var buildingPos=new BlockPos(9,1,2);var tablePos=new BlockPos(5,1,6);
        h.setBlock(woodPos,Blocks.CHEST);h.setBlock(metalsPos,Blocks.CHEST);h.setBlock(buildingPos,Blocks.CHEST);h.setBlock(tablePos,Blocks.CRAFTING_TABLE);
        NewOwnerWoodTests.label(h,metalsPos,"Ores & Metals");
        NewOwnerWoodTests.label(h,buildingPos,"Stone & Building");
        var wood=(Container)h.getBlockEntity(woodPos);var metals=(Container)h.getBlockEntity(metalsPos);
        var building=(Container)h.getBlockEntity(buildingPos);
        wood.setItem(0,new ItemStack(Items.OAK_PLANKS,16));
        var owner=NewOwnerWoodTests.player(h,"Rs"+Long.toString(System.nanoTime()%1000000,36),new BlockPos(1,1,3));
        String policy=WayfolkTests.normalPolicy("wait")+"\n"+"""
            survival.poll=function() end
            wallClock=function() return 1796000000+math.floor(tick/20) end
            local normalUpdate=update
            local pending
            agentTurn=function(key,chatKey,_,actions)
              for _,chat in ipairs(memory.get('pending_chats') or {}) do
                if chat.key==chatKey then
                  local craft=chat.text=='Make one chest and put it in shared storage'
                  assert(craft or chat.text=='Mine one diamond')
                  local action=craft and 'craft_items' or 'mine_ore'
                  assert(actions[action])
                  pending={key=key,action=action,item=craft and 'chest' or 'diamond'}
                  return true
                end
              end
              error('fixture conversation is missing')
            end
            function update()
              if pending then
                local turn=pending
                pending=nil
                on_agent_action(turn.key,turn.action,{items={{item=turn.item,count=1}}})
                on_agent_reply(turn.key,{text=''})
              end
              return normalUpdate()
            end
            """;
        if (refuseUncutAccess) policy += """
            local observedBlock,extract,searchHop=inspectBlock,goalSkills.extract,goalSkills.searchHop
            goalSkills.extract=function(work,step,...)
              local found,why,outcome=extract(work,step,...)
              if outcome=='source_missing' and not memory.get('fixture_access_plan') then
                assert(not work.search.dig and me.onGround)
                local p=nativeProspectCandidates(me,nil,{})[1]
                assert(p and observedBlock(p.support.x,p.support.y,p.support.z).block=='stone')
                local floor=p.cells[#p.cells]
                assert(observedBlock(floor.x,floor.y,floor.z).block=='stone')
                work.search.dig={steps=0,opened={},attempted={}}
                nativeRecordAccessCandidate(work.search.dig,p,{x=me.x,y=me.y,z=me.z,grounded=true})
                memory.set('fixture_access_plan',{key=p.key,cell=floor})
              end
              return found,why,outcome
            end
            inspectBlock=function(x,y,z)
              local v,why=observedBlock(x,y,z)
              local plan=memory.get('fixture_access_plan')
              local floor=plan and plan.cell
              if floor and not memory.get('fixture_retired_access') and v and v.block=='stone' and
                  x==floor.x and y==floor.y and z==floor.z then
                v.visible=false
                memory.set('fixture_refused_access',true)
              end
              return v,why
            end
            goalSkills.searchHop=function(request,search,...)
              local plan=memory.get('fixture_access_plan')
              if plan and not memory.get('fixture_retired_access') then
                local dig=assert(search.dig)
                assert(memory.get('fixture_refused_access') and dig.attempted[plan.key] and
                  not dig.cells and not dig.pending and not dig.destination and dig.steps==0 and not next(dig.opened))
                memory.set('fixture_retired_access',true)
              end
              return searchHop(request,search,...)
            end
            """;
        String name=WayfolkTests.spawn(h,new BlockPos(5,1,4),policy);var folk=Folks.get(name);
        var namedDiamond=new ItemStack(Items.DIAMOND,2);namedDiamond.setHoverName(Component.literal("Keep personal diamonds"));
        var namedTool=new ItemStack(Items.IRON_PICKAXE);namedTool.setHoverName(Component.literal("Keep personal pickaxe"));
        folk.getInventory().setItem(0,new ItemStack(Items.DIAMOND,2));folk.getInventory().setItem(1,namedDiamond.copy());
        folk.getInventory().setItem(2,new ItemStack(Items.IRON_PICKAXE));folk.getInventory().setItem(3,namedTool.copy());folk.getInventory().setItem(4,new ItemStack(Items.TORCH,4));
        boolean[] sent={false},returned={false},resumed={false},pickupReload={false};
        int[] generation={0},outboundReload={-1};
        h.runAfterDelay(3,()->{
            var server=h.getLevel().getServer();String actor=owner.getUUID().toString();
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),"wayfolk owner "+name+" "+owner.getGameProfile().getName())==1,"owner assignment failed");
            var t=h.absolutePos(tablePos);
            WayfolkTests.lua(name,"memory.set('crafting_table',{x="+t.getX()+",y="+t.getY()+",z="+t.getZ()+"});"+
                "memory.set('request_sequence',34);memory.set('requests',{{id=34,kind='craft',status='blocked',sender='FixtureOwner',actor='"+actor+"',recipient='"+actor+"',blockedAt=tick,retryAt=tick+100000,retryClock=wallClock()+5000,retryClockTick=tick+100000,outputs={{item='oak_planks',count=8,delivered=0}}}});memory.set('fixture_other_clock',memory.get('requests')[1].retryClock)");
            ReloadCoordinator.privateChat(name,owner.getId(),owner.getGameProfile().getName(),"Mine one diamond",actor);sent[0]=true;
        });
        h.onEachTick(()->{
            if(!sent[0])return;
            String state=WayfolkTests.lua(name,"local r=memory.get('requests')[2];return r and r.status or 'none'");
            if(outboundReload[0]<0&&"true".equals(WayfolkTests.lua(name,"""
                local r=memory.get('requests')[2]
                local a=r and r.discovery
                local trip=a and a.trip
                if not (trip and trip.point and not trip.returned and a.search.workHops==6) then return false end
                memory.set('fixture_pending_trip',{job=trip.job,point=trip.point,visits=#a.search.visited})
                return true
                """))) {
                var base=h.absolutePos(new BlockPos(5,1,4));
                h.assertTrue(folk.position().distanceToSqr(new net.minecraft.world.phys.Vec3(base.getX()+.5,base.getY(),base.getZ()+.5))>1,
                    "the first reload must interrupt travel before the base is reached");
                h.assertBlockPresent(Blocks.DIAMOND_ORE,ore);
                outboundReload[0]=ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"),"trip reload was not admitted");
                return;
            }
            boolean atTrip="true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];local a=r and r.discovery;return r and r.status=='blocked' and a and a.trip and a.trip.returned and a.search.workHops==6 or false"));
            if(atTrip&&!returned[0]) {
                h.assertTrue(outboundReload[0]>=0&&WayfolkTests.reloaded(h,folk,outboundReload[0]),"the pending return was not reloaded");
                h.assertTrue("true".equals(WayfolkTests.lua(name,"""
                    local saved=memory.get('fixture_pending_trip')
                    local a=memory.get('requests')[2].discovery
                    local point=a.trip.point
                    return saved and a.trip.job==saved.job and point.x==saved.point.x and point.y==saved.point.y
                      and point.z==saved.point.z and #a.search.visited==saved.visits and not a.returned
                    """)),"the return changed the original frontier, job, visits or material delivery");
                var p=h.absolutePos(new BlockPos(5,1,4));
                h.assertTrue(folk.onGround()&&folk.position().distanceToSqr(new net.minecraft.world.phys.Vec3(p.getX()+.5,p.getY(),p.getZ()+.5))<.2,"trip was parked before an actual grounded base return");
                h.assertBlockPresent(Blocks.DIAMOND_ORE,ore);
                WayfolkTests.lua(name,"local a=memory.get('requests')[2].discovery;memory.set('fixture_first_trip',{job=a.trip.job,visited=#a.search.visited,origin=a.origin,count=a.step.count,harvested=a.step.harvested})");
                ReloadCoordinator.privateChat(name,owner.getId(),owner.getGameProfile().getName(),"Make one chest and put it in shared storage",owner.getUUID().toString());
                generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");returned[0]=true;
            }
            if(state.equals("blocked")&&!atTrip)h.fail("resource work blocked elsewhere: "+WayfolkTests.lua(name,"memory.get('requests')[2].error"));
            if(returned[0]&&"true".equals(WayfolkTests.lua(name,"local r=memory.get('requests');local a=r[2].discovery;local first=memory.get('fixture_first_trip');return first and #a.search.visited>first.visited and a.search.workHops>0 and a.search.workHops<=6 and r[3] and r[3].status=='done' or false")))resumed[0]=true;
            if(returned[0]&&!pickupReload[0]&&"true".equals(WayfolkTests.lua(name,"local a=memory.get('requests')[2].discovery;return a and a.step.cut and a.step.cut.stage=='pickup' or false"))) {
                ReloadCoordinator.request("lua");pickupReload[0]=true;
            }
        });
        h.succeedWhen(()->{
            h.assertTrue("done".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];return r and r.status or 'none'")),"same resource receipt unfinished");
            h.assertTrue(returned[0]&&resumed[0]&&pickupReload[0]&&WayfolkTests.reloaded(h,folk,generation[0]),"trip/base work/new frontier/pickup reload was not observed");
            h.assertBlockPresent(Blocks.AIR,ore);
            h.assertTrue(metals.countItem(Items.DIAMOND)==1&&WayfolkTests.count(name,Items.DIAMOND)==4,"new storage versus original diamond custody changed");
            // The ordinary recipe fetch retains the other request's eight
            // planks in carried custody; it need not return them to this chest.
            h.assertTrue(wood.countItem(Items.OAK_PLANKS)+WayfolkTests.count(name,Items.OAK_PLANKS)==8&&building.countItem(Items.CHEST)==1,"independent actual base craft or other material reserve changed: wood="+wood.countItem(Items.OAK_PLANKS)+", chest="+building.countItem(Items.CHEST)+", carriedPlanks="+WayfolkTests.count(name,Items.OAK_PLANKS));
            h.assertTrue(wood.countItem(Items.CHEST)==0&&wood.countItem(Items.DIAMOND)==0&&
                metals.countItem(Items.CHEST)==0&&building.countItem(Items.DIAMOND)==0,"a delivery went into a second destination");
            h.assertTrue(folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,namedDiamond)).mapToInt(ItemStack::getCount).sum()==2&&folk.getInventory().items.stream().anyMatch(s->ItemStack.matches(s,namedTool)),"custom stock changed");
            h.assertTrue(folk.getInventory().items.stream().anyMatch(s->s.is(Items.IRON_PICKAXE)&&!s.hasCustomHoverName()&&s.getDamageValue()==1)&&WayfolkTests.count(name,Items.TORCH)==4,"actual tool/unrelated supply conservation failed");
            if(refuseUncutAccess) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('fixture_retired_access')")),
                    "the refused unissued access plan was not retired before open passage travel");
                for(int x=0;x<=76;x++)for(int z=0;z<=8;z++) {
                    h.assertBlockPresent(Blocks.STONE,new BlockPos(x,0,z));h.assertBlockPresent(Blocks.STONE,new BlockPos(x,-1,z));
                }
            }
            String actor=owner.getUUID().toString();
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local other,r,c=table.unpack(memory.get('requests'));local a=r.discovery;local first=memory.get('fixture_first_trip');return r.id==35 and r.kind=='mine_ore' and r.item=='diamond' and r.count==1 and r.actor=='"+actor+"' and r.recipient=='"+actor+"' and r.source.text=='Mine one diamond' and a.origin.x==first.origin.x and a.origin.y==first.origin.y and a.origin.z==first.origin.z and first.harvested==0 and #a.search.visited>first.visited and #a.search.visited<=24 and a.search.workHops<=6 and a.trip==nil and a.returned and a.step.breaks==1 and a.step.harvested==1 and r.yield.diamond==1 and r.stored.diamond==1 and c.id==36 and c.status=='done' and c.outputs[1].item=='chest' and c.outputs[1].delivered==1 and other.retryClock==memory.get('fixture_other_clock') and other.outputs[1].delivered==0 and memory.get('__transfer')==nil")),"same receipt/domain/history/private route/other work changed");
            System.out.println("PASS actual bounded resource trips: first six-hop search -> grounded original base return -> ordinary separate chest craft/reload -> SAME accepted mining receipt through known reentry/new frontier -> one fresh ore/toolwear/pickup reload/store; original plain2/named2/other8planks/private clocks retained. Controlled interpretation/tick clock, not live-main acceptance");
            if(refuseUncutAccess) System.out.println("PASS controlled access-visibility refusal -> actual open-passage continuation/return/base craft/resume/ore store; all stone floor/support cells untouched and ironwear1. Visibility refusal is controlled, not a reproduced vanilla-ray geometry or live attribution.");
            Folks.despawn(h.getLevel().getServer(),name);
        });
    }
}
