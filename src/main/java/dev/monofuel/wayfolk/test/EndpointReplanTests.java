package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** A staged checkpoint trigger; every displacement and arrival is real walking. */
@GameTestHolder("wayfolk_endpoint")
@PrefixGameTestTemplate(false)
public class EndpointReplanTests {
    @GameTest(template="empty16",timeoutTicks=1600,batch="partial_path")
    public static void partialLegReplansAroundAnObstacleAddedAfterDeparture(GameTestHelper h) {
        if (!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer)) {
            throw new IllegalStateException("isolated world only");
        }
        WayfolkTests.floor(h);
        String name=WayfolkTests.spawn(h,new BlockPos(3,1,8),"""
            function update() tasks.step() end
            function on_task_done(_,ok)
              memory.set('partial_leg_arrived',ok)
            end
            """);
        var folk=Folks.get(name);
        Vec3 start=folk.position();
        Vec3 goal=h.absoluteVec(new Vec3(13.5,1,8.5));
        var named=new ItemStack(Items.RAW_IRON,2);
        named.setHoverName(net.minecraft.network.chat.Component.literal("Keep personal ore"));
        folk.getInventory().setItem(0,named);
        boolean[] started={false},wall={false};
        h.onEachTick(()->{
            if (!started[0]) {
                if (WayfolkTests.lua(name,"tick").startsWith("error:")) return;
                String setup="task('partial_leg',function() return goTo("+goal.x+","+goal.z+",0.3,700,nil,"+goal.y+") end)";
                h.assertTrue(!WayfolkTests.lua(name,setup).startsWith("error:"),"could not start the partial path fixture");
                started[0]=true;
            }
            if (!wall[0] && folk.getX()>start.x+1.5) {
                h.assertTrue(folk.getX()<h.absolutePos(new BlockPos(8,1,8)).getX(),"bot passed the wall site before placement");
                for (int z=2; z<=13; z++) for (int y=1; y<=3; y++) h.setBlock(8,y,z,Blocks.STONE);
                wall[0]=true;
            }
            String result=WayfolkTests.lua(name,"memory.get('partial_leg_arrived')");
            if (result.equals("nil")) return;
            if (!result.equals("true")) h.fail("partially completed path stopped at the new wall");
            h.assertTrue(wall[0] && folk.onGround() && folk.position().distanceTo(goal)<0.31,"did not reach the grounded goal after the wall appeared");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"return memory.get('minecraft_navigation_metrics').paths>=2")),
                "partial travel did not use another observed path");
            h.assertTrue(h.getBlockState(new BlockPos(8,1,8)).is(Blocks.STONE) && folk.getInventory().getItem(0).getCount()==2
                && folk.getInventory().getItem(0).hasCustomHoverName(),"navigation consumed or changed protected materials");
            System.out.println("PASS partial vanilla path: actual departure, new wall, replanned detour and grounded arrival.");
            WayfolkTests.despawn(h,name);
            h.succeed();
        });
    }

    @GameTest(template="empty16",timeoutTicks=2000)
    public static void endpointCorrectionReplansAfterActuallyWalkingToRefuge(GameTestHelper h) throws java.io.IOException {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("endpoint rehearsal requires the owned isolated world");
        WayfolkTests.floor(h);
        String name=WayfolkTests.spawn(h,new BlockPos(4,1,8),Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")));
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.RAW_IRON,2));
        var named=new ItemStack(Items.RAW_IRON,2);
        named.setHoverName(net.minecraft.network.chat.Component.literal("Keep synthetic personal ore"));
        folk.getInventory().setItem(1,named);
        Vec3 goal=h.absoluteVec(new Vec3(8.8,1,8.5));
        Vec3 refuge=h.absoluteVec(new Vec3(4.5,1,12.5));
        boolean[] finished={false};
        long started=System.nanoTime();
        h.runAfterDelay(3,()->WayfolkTests.lua(name,
            "tasks.cancel();memory.set('__job',nil);memory.set('minecraft_navigation_metrics',nil)\n"+
            "local gx,gy,gz="+goal.x+","+goal.y+","+goal.z+"\n"+
            "local rx,ry,rz="+refuge.x+","+refuge.y+","+refuge.z+"\n"+
            "local checkpoint=jobs.checkpoint;local displaced=false\n"+
            "jobs.checkpoint=function(p)\n"+
            " checkpoint(p)\n"+
            " if not displaced and p and p.phase=='moving' and math.abs(p.target.x-gx)<0.001 and math.abs(p.target.z-gz)<0.001 then\n"+
            "  displaced=true;memory.set('endpoint_displaced',true)\n"+
            // This stages the same movement a defense checkpoint may perform,
            // through the actual navigator, not a position edit or fake return.
            "  local ok=goTo(rx,rz,0.2,600,nil,ry)\n"+
            "  assert(ok and me.onGround and (me.x-rx)^2+(me.z-rz)^2<0.25 and math.abs(me.y-ry)<0.3,'staged refuge walk did not arrive')\n"+
            "  memory.set('endpoint_refuge_reached',true)\n"+
            " end\n"+
            "end\n"+
            "jobs.register('endpoint_rehearsal',function(payload) assert(payload.id==77);return goTo(gx,gz,0.1,1200,nil,gy) end)\n"+
            "local started=false;update=function() if not started then started=true;jobs.start('endpoint_rehearsal',{id=77}) end;tasks.step() end\n"+
            "on_task_done=function(kind,ok,result,payload) assert(kind=='endpoint_rehearsal' and payload.id==77);memory.set('endpoint_result',ok and 'arrived' or 'blocked') end"));
        h.onEachTick(()->{
            if(finished[0]) return;
            h.assertTrue(folk.isAlive(),"endpoint bot died");
            String result=WayfolkTests.lua(name,"memory.get('endpoint_result') or 'pending'");
            if(result.equals("pending") || result.equals("error: no snapshot yet")) return;
            h.assertTrue(result.equals("arrived"),"final endpoint returned failure after the checkpoint walked to refuge");
            h.assertTrue(folk.onGround() && Math.abs(folk.getY()-goal.y)<0.25 &&
                Math.pow(folk.getX()-goal.x,2)+Math.pow(folk.getZ()-goal.z,2)<0.0225,"reported arrival away from actual grounded goal");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local m=memory.get('minecraft_navigation_metrics');return memory.get('endpoint_displaced') and memory.get('endpoint_refuge_reached') and m and m.paths>=3")),"no actual refuge walk and fresh endpoint path were observed");
            int plain=0,custom=0;
            for(var stack:folk.getInventory().items) if(stack.is(Items.RAW_IRON)) {if(stack.hasCustomHoverName())custom+=stack.getCount();else plain+=stack.getCount();}
            h.assertTrue(plain==2 && custom==2,"navigation changed staged plain/custom stock");
            org.slf4j.LoggerFactory.getLogger("WayfolkEndpointReplan").info("endpoint replan: actualRefugeWalk=true, actualGroundedGoal=true, plain2/custom2 preserved, paths={}, elapsedMs={}",WayfolkTests.lua(name,"memory.get('minecraft_navigation_metrics').paths"),(System.nanoTime()-started)/1000000);
            finished[0]=true;WayfolkTests.despawn(h,name);h.succeed();
        });
    }
}
