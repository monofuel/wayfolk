package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.server.level.ServerPlayer;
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
    @GameTest(template="empty16",timeoutTicks=12000)
    public static void fullHistoryReturnsOnlyAlongActuallyReachedRoute(GameTestHelper h) throws Exception {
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
              memory.set('r78_ready',true)
              return true
            end)
            local normalUpdate=update
            update=function()
              if not memory.get('r78_ready') then
                survival.poll()
                if not tasks.current() then jobs.start('r78_history_stage') end
                tasks.step()
              else normalUpdate() end
            end
            local decision=on_decision
            on_decision=function(key,choice,args)
              decision(key,choice,args)
              if key:match('^intent:') and choice=='mine_ore' then
                local rows=memory.get('requests');local r=assert(rows[1]);local s=assert(memory.get('r78_history'))
                assert(r.count==4 and r.item=='raw_iron' and #s.visited==24 and #s.route==6)
                for _,p in ipairs(s.visited) do assert(mining.inDomain(r.target,p.x+.5,p.y,p.z+.5)) end
                local leaf=s.visited[24]
                r.explore={visited=s.visited,route=s.route,pathSchema=1,center=leaf,blocked={},hops=23,workHops=0}
                r.status,r.returnedFromMine='working',nil
                memory.set('requests',rows)
              end
            end
            decide=function(key,instructions,options)
              if key:match('^chat_route:') then assert(options.task);on_decision(key,'task')
              elseif key:match('^intent:') then assert(options.mine_ore);on_decision(key,'mine_ore',{name='',items={{item='raw_iron',count=4}}})
              elseif key:match('^homestead_plan:') then on_decision(key,options.wait and 'wait' or next(options)) end
              return true
            end
            local checkpoint=jobs.checkpoint
            jobs.checkpoint=function(p)
              checkpoint(p)
              if p and p.phase=='returning to a recorded mine junction' and not memory.get('r78_reload_boundary') then
                memory.set('r78_reload_boundary',true);waitTicks(5);checkpoint(p)
              end
            end
            """.formatted(nodes);
        String name=WayfolkTests.spawn(h,new BlockPos(2,2,2),Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"))+"\n"+setup);
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.STONE_PICKAXE));
        folk.getInventory().setItem(1,new ItemStack(Items.RAW_IRON,2));
        var named=new ItemStack(Items.RAW_IRON,2);named.setHoverName(net.minecraft.network.chat.Component.literal("Preserve personal iron"));
        folk.getInventory().setItem(2,named);
        var player=new ServerPlayer(h.getLevel().getServer(),h.getLevel(),new GameProfile(UUID.randomUUID(),"HistoryCheck"));
        player.server.getPlayerList().placeNewPlayer(new FolkConnection(),player);
        Vec3 anchor=h.absoluteVec(new Vec3(2.5,2,2.5));player.teleportTo(h.getLevel(),anchor.x,anchor.y,anchor.z,0,0);
        boolean[] ordered={false},reloading={false},parentSeen={false},finished={false};int[] generation={0};
        h.runAfterDelay(3,()->WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"metals",metal)+WayfolkTests.chestRegistration(h,"tools",tools)));
        h.onEachTick(()->{
            if(finished[0]) return;
            h.assertTrue(folk.isAlive(),"history-return bot died");
            if(!ordered[0]) {
                if(!"true".equals(WayfolkTests.lua(name,"return memory.get('r78_ready')==true"))) return;
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local s=memory.get('r78_history');return #s.visited==24 and #s.route==6 and s.route[2]==20 and s.route[6]==24")),"history preparation lost actual reached legs");
                h.assertTrue(h.relativeVec(folk.position()).distanceTo(new Vec3(37.5,2,2.5))<.5,"preparation did not physically reach the leaf");
                ordered[0]=true;
                player.server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),"tell "+name+" Mine four raw iron here and put it in shared storage.");
                return;
            }
            String state=WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[1];return r and r.status or 'pending'");
            if("true".equals(WayfolkTests.lua(name,"return memory.get('r78_reload_boundary')==true"))&&!reloading[0]) {
                generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");reloading[0]=true;
            }
            if(state.equals("blocked")) h.fail("same full-history request blocked: "+WayfolkTests.lua(name,"memory.get('requests')[1].error"));
            if(!parentSeen[0]&&state.equals("working")&&"true".equals(WayfolkTests.lua(name,"local e=memory.get('requests')[1].explore;return e and #e.route==5 and e.route[5]==23 and e.workHops==1 and #e.visited==24 and e.hops==23 and e.backtrack==nil"))) {
                h.assertTrue(h.relativeVec(folk.position()).distanceTo(new Vec3(30.5,2,2.5))<.8&&folk.onGround(),"recorded parent pop preceded actual grounded arrival");
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local e=memory.get('requests')[1].explore;local exit=memory.get('mine_exit');if not exit or #exit.points~=#e.route then return false end;for i,index in ipairs(e.route) do local p=e.visited[index];local q=exit.points[i];if q.x~=p.x+.5 or q.y~=p.y or q.z~=p.z+.5 then return false end end;return true")),"return custody used global coverage instead of current reached route");
                h.setBlock(37,2,2,Blocks.BEDROCK);h.setBlock(37,3,2,Blocks.BEDROCK);parentSeen[0]=true;
            }
            if(!state.equals("done")) return;
            h.assertTrue(parentSeen[0]&&reloading[0]&&ReloadCoordinator.generation()>generation[0]&&ReloadCoordinator.status().get("phase").getAsString().equals("committed"),"pending-leg reload or grounded parent was not observed");
            for(int x=25;x<=28;x++) h.assertBlockPresent(Blocks.AIR,new BlockPos(x,2,0));
            h.assertBlockPresent(Blocks.BEDROCK,new BlockPos(37,2,2));
            for(int x=1;x<=40;x++) for(int z=1;z<=29;z++) h.assertBlockPresent(Blocks.STONE,new BlockPos(x,1,z));
            h.assertTrue(WayfolkTests.stored(h,metal,Items.RAW_IRON)==4,"four actual new drops were not stored exactly");
            int plain=0,custom=0;for(var s:folk.getInventory().items) if(s.is(Items.RAW_IRON)) {if(s.hasCustomHoverName()) custom+=s.getCount();else plain+=s.getCount();}
            h.assertTrue(plain==2&&custom==2&&folk.getInventory().getItem(0).getDamageValue()==4,"original stock or actual four-break tool conservation changed");
            h.assertTrue(h.relativeVec(folk.position()).distanceTo(new Vec3(4.5,2,4.5))<5,"delivery did not actually return to base storage");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local rows=memory.get('requests');local r=rows[1];return #rows==1 and r.id==1 and r.count==4 and r.minedBlocks==4 and r.yield.raw_iron==4 and r.stored.raw_iron==4 and r.original.raw_iron==2 and r.actor=='"+player.getUUID()+"' and r.recipient==r.actor and r.target.x=="+anchor.x+" and r.target.y=="+anchor.y+" and r.target.z=="+anchor.z+" and r.explore==nil and memory.get('mine_exit')==nil and memory.get('__transfer')==nil")),"same private receipt/anchor/terminal custody changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkHistoryReturn").info("PASS full-history actual return: all24history physically reached, current6leg route/parent grounded, pending reload committed, history24/work<=6/domain retained, ore4/freshStore4/plain2+named2/toolWear4/base return, discarded leaf still blocked");
            finished[0]=true;player.server.getPlayerList().remove(player);WayfolkTests.despawn(h,name);h.succeed();
        });
    }
}
