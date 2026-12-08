package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import java.util.ArrayList;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Owned isolated terrain/history preparation; actual walking, private dispatch,
 * reload, survival mining and delivery. Language is controlled, not a human trial. */
@GameTestHolder("wayfolk_mine_history_return")
@PrefixGameTestTemplate(false)
public class MineHistoryReturnTests {
    @GameTest(template="empty16",timeoutTicks=12000,batch="legacy_mine_ascent_reload")
    public static void resumesTheLegacyAscentBeforeThePrivateDelivery(GameTestHelper h) throws java.io.IOException {
        MineReturnTests.run(h,true,true);
    }

    @GameTest(template="empty16",timeoutTicks=4500,batch="mine_frontier_reload")
    public static void interruptedForwardWalkCreditsOneReachedFrontier(GameTestHelper h) {
        WayfolkTests.floor(h);
        for (int x=0; x<=34; x++) for (int z=0; z<=8; z++) {
            h.setBlock(x,0,z,Blocks.STONE);
            h.setBlock(x,4,z,Blocks.BEDROCK);
            for (int y=1; y<=3; y++) {
                boolean passage = x>0 && x<34 && (z==4 || x<=7 && z>=2 && z<=6);
                h.setBlock(x,y,z,passage ? Blocks.AIR : Blocks.BEDROCK);
            }
        }
        var chest = new BlockPos(3,1,2);
        var ore = new BlockPos(26,2,5);
        h.setBlock(chest,Blocks.CHEST);
        NewOwnerWoodTests.label(h,chest,"Frontier Store");
        h.setBlock(ore,Blocks.IRON_ORE);
        var owner = NewOwnerWoodTests.player(h,"FrontierOwner",new BlockPos(4,1,4));
        String actor = owner.getUUID().toString();
        String policy = OrdinaryCraftSupplyTests.requestPolicy("mine_ore",
            "{items={{item='raw_iron',count=1}},destination='Frontier Store'}") + """
            local checkpoint=jobs.checkpoint
            jobs.checkpoint=function(progress)
              checkpoint(progress)
              if progress and progress.phase=='exploring the mine' and not memory.get('fixture_frontier_wait') then
                memory.set('fixture_frontier_wait',true)
                while not memory.get('fixture_frontier_resume') do
                  checkpoint(progress)
                  coroutine.yield()
                end
              end
            end
            local finish=nativeFinishMineFrontier
            nativeFinishMineFrontier=function(request,...)
              local result=finish(request,...)
              if result=='mineFrontierReached' and not memory.get('fixture_frontier_receipt') then
                local e=request.explore
                memory.set('fixture_frontier_receipt',{point=e.visited[2],visits=#e.visited,route=e.route[2],
                  hops=e.hops,work=e.workHops,clear=e.pending==nil,feet={x=me.x,y=me.y,z=me.z,grounded=me.onGround}})
              end
              return result
            end
            """;
        var name = WayfolkTests.spawn(h,new BlockPos(4,1,4),policy);
        var folk = Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.STONE_PICKAXE));
        folk.getInventory().setItem(1,new ItemStack(Items.RAW_IRON,2));
        h.runAfterDelay(3,()->{
            var server = h.getLevel().getServer();
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner "+name+" "+owner.getGameProfile().getName())==1,"fixture owner setup failed");
            ReloadCoordinator.privateChat(name,owner.getId(),owner.getGameProfile().getName(),
                "Mine one raw iron here and put it in Frontier Store.",actor);
        });
        int[] generation = {-1};
        boolean[] arrived = {false};
        h.onEachTick(()->{
            if (generation[0]<0 && "true".equals(WayfolkTests.lua(name,"""
                local r=(memory.get('requests') or {})[1]
                local e=r and r.explore
                if not (memory.get('fixture_frontier_wait') and e and e.pending and e.pending.tries==1 and e.hops==0) then return false end
                memory.set('fixture_frontier',e.pending)
                return true
                """))) {
                h.assertBlockPresent(Blocks.IRON_ORE,ore);
                generation[0]=ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"),"frontier reload was not admitted");
                return;
            }
            if (generation[0]>=0 && !arrived[0] && WayfolkTests.reloaded(h,folk,generation[0])) {
                arrived[0]="true".equals(WayfolkTests.lua(name,"""
                    if not memory.get('fixture_frontier_resume') then memory.set('fixture_frontier_resume',true) end
                    local saved=memory.get('fixture_frontier')
                    local e=memory.get('fixture_frontier_receipt')
                    local p=e and e.point
                    local feet=e and e.feet
                    return p and saved and p.x==saved.x and p.y==saved.y and p.z==saved.z
                      and e.visits==2 and e.hops==1 and e.work==1 and e.route==2 and e.clear
                      and feet.grounded and (feet.x-p.x-.5)^2+(feet.z-p.z-.5)^2<=1.69 and math.abs(feet.y-p.y)<=1.2
                    """));
            }
        });
        h.succeedWhen(()->{
            var state=WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[1];return r and r.status or 'pending'");
            if (state.equals("blocked")) h.fail("frontier request blocked: "+
                WayfolkTests.lua(name,"return memory.get('requests')[1].error"));
            h.assertTrue(arrived[0] && state.equals("done"),"the saved frontier or its original ore delivery has not finished");
            h.assertBlockPresent(Blocks.AIR,ore);
            h.assertTrue(WayfolkTests.stored(h,chest,Items.RAW_IRON)==1 && WayfolkTests.count(name,Items.RAW_IRON)==2
                && folk.getInventory().getItem(0).getDamageValue()==1,"actual ore, custody or tool use changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"""
                local r=memory.get('requests')[1]
                return r.count==1 and r.minedBlocks==1 and r.stored.raw_iron==1 and not r.active
                  and r.requestedDestination=='Frontier Store' and r.actor=='%s' and r.recipient=='%s'
                """.formatted(actor,actor))),"the original explicit mining goal changed");
            WayfolkTests.despawn(h,name);
        });
    }

    @GameTest(template="empty16",timeoutTicks=12000)
    public static void fullHistoryReturnsOnlyAlongActuallyReachedRoute(GameTestHelper h) throws Exception {
        fullHistoryReturn(h,false);
    }

    @GameTest(template="empty16",timeoutTicks=12000,batch="mine_approach_reload")
    public static void reentryResumesTheOriginalWaypoint(GameTestHelper h) throws Exception {
        fullHistoryReturn(h,true);
    }

    private static void fullHistoryReturn(GameTestHelper h, boolean reentry) throws Exception {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("history preparation requires its owned GameTest world");
        WayfolkTests.floor(h);
        h.getLevel().getGameRules().getRule(net.minecraft.world.level.GameRules.RULE_DOMOBSPAWNING).set(false,h.getLevel().getServer());
        for(int x=0;x<=41;x++) for(int z=-1;z<=30;z++) {
            h.setBlock(x,0,z,Blocks.STONE);h.setBlock(x,1,z,Blocks.STONE);
            for(int y=2;y<=4;y++) h.setBlock(x,y,z,(x==0||x==41||z<=0||z==30)?Blocks.BEDROCK:Blocks.AIR);
            h.setBlock(x,5,z,Blocks.BEDROCK);
        }
        for(int x=25;x<=28;x++) {h.setBlock(x,2,0,Blocks.IRON_ORE);h.setBlock(x,3,0,Blocks.AIR);}
        BlockPos metal=new BlockPos(4,2,4),tools=new BlockPos(6,2,4);
        h.setBlock(metal,Blocks.CHEST);h.setBlock(tools,Blocks.CHEST);
        NewOwnerWoodTests.label(h,metal,"Mine Return");
        ArrayList<BlockPos> points=new ArrayList<>();points.add(new BlockPos(2,2,2));
        for(int row=0;row<3;row++) for(int col=0;col<6;col++)
            points.add(new BlockPos(2+(row%2==0?col:5-col)*6,2,10+row*8));
        for(int i=1;i<=5;i++) points.add(new BlockPos(2+7*i,2,2));
        StringBuilder nodes=new StringBuilder("{");
        for(BlockPos relative:points) {
            BlockPos p=h.absolutePos(relative);
            nodes.append("{x=").append(p.getX()).append(",y=").append(p.getY()).append(",z=").append(p.getZ()).append("},");
        }
        nodes.append('}');
        String setup="""
            local points=%s
            local reentry=%s
            jobs.register('r78_history_stage',function()
              local visited,route={},{}
              local function arrive(p)
                assert(goTo(p.x+.5,p.z+.5,.2,1200,nil,p.y),'fixture history approach failed')
                if not me.onGround then waitUntil(function() return me.onGround end,20) end
                assert(me.onGround and math.abs(me.x-p.x-.5)<.4 and math.abs(me.y-p.y)<.3 and math.abs(me.z-p.z-.5)<.4,'fixture history did not physically arrive')
                visited[#visited+1]={x=p.x,y=p.y,z=p.z}
              end
              for i=1,19 do arrive(points[i]) end
              assert(goTo(points[1].x+.5,points[1].z+.5,.2,1200,nil,points[1].y),'fixture return to original entrance failed')
              route[1]=1
              for i=20,24 do arrive(points[i]);route[#route+1]=i end
              memory.set('r78_history',{visited=visited,route=route})
              if reentry then
                for i=#route-1,1,-1 do
                  local p=points[route[i]]
                  assert(goTo(p.x+.5,p.z+.5,.2,1200,nil,p.y),'fixture outgoing walk failed')
                end
              end
              memory.set('r78_ready',true)
              return true
            end)
            local normalUpdate=update
            local pending
            agentTurn=function(key,_,_,actions)
              assert(actions.mine_ore)
              pending=key
              return true
            end
            update=function()
              if not memory.get('r78_ready') then
                survival.poll()
                if not tasks.current() then jobs.start('r78_history_stage') end
                tasks.step()
                return
              end
              if pending then
                local key=pending
                pending=nil
                on_agent_action(key,'mine_ore',{name='',destination='Mine Return',items={{item='raw_iron',count=4}}})
                local rows=memory.get('requests');local r=assert(rows[1]);local s=assert(memory.get('r78_history'))
                assert(r.count==4 and r.item=='raw_iron' and #s.visited==24 and #s.route==6)
                for _,p in ipairs(s.visited) do assert(mining.inDomain(r.target,p.x+.5,p.y,p.z+.5)) end
                local leaf=s.visited[24]
                r.explore={visited=s.visited,route=s.route,pathSchema=1,center=leaf,blocked={},hops=23,workHops=0}
                r.status,r.returnedFromMine='working',nil
                if reentry then r.returnedFromMine=true;r.explore.approachNext=6 end
                memory.set('requests',rows)
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            local checkpoint=jobs.checkpoint
            jobs.checkpoint=function(p)
              checkpoint(p)
              if reentry and p and p.phase=='following the recorded mine passage' and p.leg==2
                  and not memory.get('fixture_approach_wait') then
                memory.set('fixture_approach_wait',p.target)
                while not memory.get('fixture_approach_resume') do checkpoint(p);coroutine.yield() end
              elseif reentry and p and p.phase=='returning through the mine entrance'
                  and not memory.get('fixture_reverse_wait') then
                local exit=memory.get('mine_exit')
                if exit and exit.next==4 then
                  memory.set('fixture_reverse_wait',{request=exit.request,at=exit.at,next=exit.next,point=p.target})
                  while not memory.get('fixture_reverse_resume') do checkpoint(p);coroutine.yield() end
                end
              elseif not reentry and p and p.phase=='returning to a recorded mine junction' and not memory.get('r78_reload_boundary') then
                memory.set('r78_reload_boundary',true);waitTicks(5);checkpoint(p)
              end
            end
            if reentry then
              local finish=nativeFinishMineApproach
              nativeFinishMineApproach=function(r,leg,...)
                local result=finish(r,leg,...)
                if result=='mineApproachReached' and leg.leg==2 and not memory.get('fixture_approach_receipt') then
                  local e=r.explore
                  memory.set('fixture_approach_receipt',{target=leg.point,feet={x=me.x,y=me.y,z=me.z,grounded=me.onGround},
                    next=e.approachNext,visits=#e.visited,route=e.route[2],hops=e.hops,work=e.workHops,clear=e.approachBlocked==nil})
                end
                return result
              end
              local reverse=nativeCommitMineExitLeg
              nativeCommitMineExitLeg=function(expected,current,...)
                local result=reverse(expected,current,...)
                local saved=memory.get('fixture_reverse_wait')
                if result=='mineExitReached' and saved and expected.request==saved.request and expected.at==saved.at
                    and expected.next==saved.next and not memory.get('fixture_reverse_receipt') then
                  memory.set('fixture_reverse_receipt',{point=current.points[expected.next],
                    feet={x=me.x,y=me.y,z=me.z,grounded=me.onGround},next=current.next})
                end
                return result
              end
            end
            """.formatted(nodes,reentry);
        String name=WayfolkTests.spawn(h,new BlockPos(2,2,2),WayfolkTests.normalPolicy("wait")+setup);
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.STONE_PICKAXE));
        folk.getInventory().setItem(1,new ItemStack(Items.RAW_IRON,2));
        var named=new ItemStack(Items.RAW_IRON,2);named.setHoverName(net.minecraft.network.chat.Component.literal("Preserve personal iron"));
        folk.getInventory().setItem(2,named);
        var player=NewOwnerWoodTests.player(h,"HistoryCheck",new BlockPos(2,2,2));
        Vec3 anchor=h.absoluteVec(new Vec3(2.5,2,2.5));
        boolean[] ordered={false},reloading={false},parentSeen={false},finished={false},approachSeen={!reentry},returnSeen={!reentry};
        int[] generation={0},returnGeneration={-1};
        h.runAfterDelay(3,()->{
            var server=h.getLevel().getServer();
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner "+name+" "+player.getGameProfile().getName())==1,"fixture owner setup failed");
        });
        h.onEachTick(()->{
            if(finished[0]) return;
            h.assertTrue(folk.isAlive(),"history-return bot died");
            if(!ordered[0]) {
                if(!"true".equals(WayfolkTests.lua(name,"return memory.get('r78_ready')==true"))) return;
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local s=memory.get('r78_history');return #s.visited==24 and #s.route==6 and s.route[2]==20 and s.route[6]==24")),"history preparation lost actual reached legs");
                Vec3 expected = new Vec3(reentry?2.5:37.5,2,2.5);
                h.assertTrue(h.relativeVec(folk.position()).distanceTo(expected)<.5,"preparation did not finish the original route");
                ordered[0]=true;
                ReloadCoordinator.privateChat(name,player.getId(),"HistoryCheck",
                    "Mine four raw iron here and put it in Mine Return.",player.getStringUUID());
                return;
            }
            String state=WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[1];return r and r.status or 'pending'");
            if(reentry && !reloading[0] && "true".equals(WayfolkTests.lua(name,"""
                local p=memory.get('fixture_approach_wait')
                local e=memory.get('requests')[1].explore
                local exit=memory.get('mine_exit')
                return p and e.approachNext==2 and e.route[2]==20 and exit.request==1 and exit.next==1
                  and p.x==exit.points[2].x and p.y==exit.points[2].y and p.z==exit.points[2].z
                """))) {
                h.assertTrue(h.relativeVec(folk.position()).distanceTo(new Vec3(2.5,2,2.5))<.5,"reload request came after the second physical leg");
                generation[0]=ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"),"approach reload was not admitted");
                reloading[0]=true;
            }
            if(reentry && reloading[0] && !approachSeen[0] && WayfolkTests.reloaded(h,folk,generation[0])) {
                approachSeen[0]="true".equals(WayfolkTests.lua(name,"""
                    if not memory.get('fixture_approach_resume') then memory.set('fixture_approach_resume',true) end
                    local p=memory.get('fixture_approach_wait')
                    local r=memory.get('fixture_approach_receipt')
                    if not r then return false end
                    local a,t=r.feet,r.target
                    return t.x==p.x and t.y==p.y and t.z==p.z and a.grounded and
                      (a.x-p.x)^2+(a.z-p.z)^2<=.64 and math.abs(a.y-p.y)<=.6 and
                      r.visits==24 and r.route==20 and r.next==3 and r.hops==23 and r.work==0 and r.clear
                    """));
            }
            if(reentry && approachSeen[0] && returnGeneration[0]<0 && "true".equals(WayfolkTests.lua(name,"""
                local saved=memory.get('fixture_reverse_wait')
                if not saved then return false end
                local e=memory.get('mine_exit')
                local p=e and e.points[e.next]
                return p and e.next==4 and saved.request==e.request and saved.at==e.at and
                  p.x==saved.point.x and p.y==saved.point.y and p.z==saved.point.z and
                  (me.x-p.x)^2+(me.z-p.z)^2>.64
                """))) {
                h.assertTrue(WayfolkTests.stored(h,metal,Items.RAW_IRON)==0,"ore was already delivered before the reverse leg");
                returnGeneration[0]=ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"),"reverse-leg reload was not admitted");
            }
            if(reentry && returnGeneration[0]>=0 && !returnSeen[0] && WayfolkTests.reloaded(h,folk,returnGeneration[0])) {
                returnSeen[0]="true".equals(WayfolkTests.lua(name,"""
                    if not memory.get('fixture_reverse_resume') then memory.set('fixture_reverse_resume',true) end
                    local r=memory.get('fixture_reverse_receipt')
                    if not r then return false end
                    local p=memory.get('fixture_reverse_wait').point
                    local a,t=r.feet,r.point
                    return t.x==p.x and t.y==p.y and t.z==p.z and a.grounded and r.next==3 and
                      (a.x-p.x)^2+(a.z-p.z)^2<=.64 and math.abs(a.y-p.y)<=.6
                    """));
            }
            if(!reentry && "true".equals(WayfolkTests.lua(name,"return memory.get('r78_reload_boundary')==true"))&&!reloading[0]) {
                generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");reloading[0]=true;
            }
            if(state.equals("blocked")) h.fail("same full-history request blocked: "+WayfolkTests.lua(name,"memory.get('requests')[1].error"));
            if(!parentSeen[0]&&state.equals("working")&&"true".equals(WayfolkTests.lua(name,"local e=memory.get('requests')[1].explore;return e and #e.route==5 and e.route[5]==23 and e.workHops==1 and #e.visited==24 and e.hops==23 and e.backtrack==nil"))) {
                h.assertTrue(h.relativeVec(folk.position()).distanceTo(new Vec3(30.5,2,2.5))<.8&&folk.onGround(),"recorded parent pop preceded actual grounded arrival");
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local e=memory.get('requests')[1].explore;local exit=memory.get('mine_exit');if not exit or #exit.points~=#e.route then return false end;for i,index in ipairs(e.route) do local p=e.visited[index];local q=exit.points[i];if q.x~=p.x+.5 or q.y~=p.y or q.z~=p.z+.5 then return false end end;return true")),"return custody used global coverage instead of current reached route");
                h.setBlock(37,2,2,Blocks.BEDROCK);h.setBlock(37,3,2,Blocks.BEDROCK);parentSeen[0]=true;
            }
            if(!state.equals("done")) return;
            h.assertTrue(approachSeen[0]&&returnSeen[0]&&parentSeen[0]&&reloading[0]&&ReloadCoordinator.generation()>generation[0]&&ReloadCoordinator.status().get("phase").getAsString().equals("committed"),"pending-leg reload or grounded arrival was not observed");
            for(int x=25;x<=28;x++) h.assertBlockPresent(Blocks.AIR,new BlockPos(x,2,0));
            h.assertBlockPresent(Blocks.BEDROCK,new BlockPos(37,2,2));
            for(int x=1;x<=40;x++) for(int z=1;z<=29;z++) h.assertBlockPresent(Blocks.STONE,new BlockPos(x,1,z));
            h.assertTrue(WayfolkTests.stored(h,metal,Items.RAW_IRON)==4,"four actual new drops were not stored exactly");
            int plain=0,custom=0;for(var s:folk.getInventory().items) if(s.is(Items.RAW_IRON)) {if(s.hasCustomHoverName()) custom+=s.getCount();else plain+=s.getCount();}
            h.assertTrue(plain==2&&custom==2&&folk.getInventory().getItem(0).getDamageValue()==4,"original stock or actual four-break tool conservation changed");
            h.assertTrue(h.relativeVec(folk.position()).distanceTo(new Vec3(4.5,2,4.5))<5,"delivery did not actually return to base storage");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local rows=memory.get('requests');local r=rows[1];return #rows==1 and r.id==1 and r.count==4 and r.minedBlocks==4 and r.yield.raw_iron==4 and r.stored.raw_iron==4 and r.original.raw_iron==2 and r.actor=='"+player.getUUID()+"' and r.recipient==r.actor and r.target.x=="+anchor.x+" and r.target.y=="+anchor.y+" and r.target.z=="+anchor.z+" and r.explore==nil and memory.get('mine_exit')==nil and memory.get('__transfer')==nil")),"same private receipt/anchor/terminal custody changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkHistoryReturn").info("PASS {}: current6leg route/parent grounded, pending reload committed, history24/work<=6/domain retained, ore4/freshStore4/plain2+named2/toolWear4/base return, discarded leaf still blocked",reentry?"original approach and reverse waypoints":"full-history actual return");
            finished[0]=true;player.server.getPlayerList().remove(player);WayfolkTests.despawn(h,name);h.succeed();
        });
    }
}
