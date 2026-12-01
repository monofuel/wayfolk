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
import net.minecraft.world.level.block.FenceGateBlock;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Actual bounded navigation through an open gate, not a luring/procurement claim. */
@GameTestHolder("wayfolk_pasture_gate_walk")
@PrefixGameTestTemplate(false)
public class OpenPastureGateTests {
    @GameTest(template="empty16",timeoutTicks=1200)
    public static void ordinaryPathWalksThroughAnActuallyOpenGate(GameTestHelper h) throws java.io.IOException {
        run(h,false);
    }
    @GameTest(template="empty16",timeoutTicks=1200,batch="gate_changed_after_query")
    public static void changedClosedGateRefusesThePreviouslyOpenPath(GameTestHelper h) throws java.io.IOException {
        run(h,true);
    }
    private static void run(GameTestHelper h,boolean closeAfterQuery) throws java.io.IOException {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer)) throw new IllegalStateException("owned isolated world required");
        WayfolkTests.floor(h);
        for(int z=0;z<16;z++) for(int y=1;y<=4;y++) {
            h.setBlock(7,y,z,Blocks.STONE);h.setBlock(9,y,z,Blocks.STONE);
        }
        BlockPos gate=new BlockPos(8,1,8),target=new BlockPos(8,1,12);
        h.setBlock(gate,Blocks.OAK_FENCE_GATE.defaultBlockState().setValue(FenceGateBlock.OPEN,true));
        String name=WayfolkTests.spawn(h,new BlockPos(8,1,4),Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")));
        var folk=Folks.get(name);
        var stock=new ItemStack(Items.RAW_IRON,2);stock.setHoverName(net.minecraft.network.chat.Component.literal("Keep private stock"));
        folk.getInventory().setItem(0,stock);
        BlockPos t=h.absolutePos(target);
        h.runAfterDelay(3,()->WayfolkTests.lua(name,"tasks.cancel();memory.set('__job',nil);survival.poll=function() end;update=function() tasks.step() end;"+
            (closeAfterQuery?"local original=minecraftPath;local calls=0;minecraftPath=function(...) local p,why=original(...);calls=calls+1;if calls==2 and p and p.reached then for _,n in ipairs(p.nodes) do if n.gateY then memory.set('close_after_query',true) end end end;return p,why end;":"")+
            "jobs.register('gate-walk',function(payload) local p=assert(minecraftPath("+(t.getX()+.5)+","+(t.getZ()+.5)+",.3,nil,"+t.getY()+"));assert(p.reached,'vanilla did not reach the open gate corridor');memory.set('vanilla_gate_reached',true);"+
            "local ok,why=goTo("+(t.getX()+.5)+","+(t.getZ()+.5)+",.3,600,nil,"+t.getY()+");memory.set('gate_walk_result',ok);memory.set('gate_walk_reason',why);return ok end);jobs.start('gate-walk',{id=41})"));
        h.onEachTick(()->{
            if(closeAfterQuery && "true".equals(WayfolkTests.lua(name,"memory.get('close_after_query') or false"))) {
                h.setBlock(gate,Blocks.OAK_FENCE_GATE.defaultBlockState().setValue(FenceGateBlock.OPEN,false));
            }
            String result=WayfolkTests.lua(name,"tostring(memory.get('gate_walk_result'))");
            if(result.equals("false") && !closeAfterQuery) h.fail("ordinary open-gate path not traversed: "+WayfolkTests.lua(name,"tostring(memory.get('gate_walk_reason'))"));
        });
        h.succeedWhen(()->{
            if(closeAfterQuery) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('gate_walk_result')==false and memory.get('close_after_query')==true")),"changed gate not refused");
                h.assertTrue(!h.getBlockState(gate).getValue(FenceGateBlock.OPEN) && folk.getZ()<h.absolutePos(gate).getZ(),"bot crossed or opened the changed closed gate");
            } else {
            h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('gate_walk_result')==true and memory.get('vanilla_gate_reached')==true")),"ordinary open gate walk unfinished");
            h.assertTrue(folk.onGround() && folk.distanceToSqr(t.getX()+.5,t.getY(),t.getZ()+.5)<=.5,"no grounded actual arrival beyond the gate");
            h.assertTrue(h.getBlockState(gate).getValue(FenceGateBlock.OPEN),"walking changed the gate state");
            }
            for(int z=0;z<16;z++) for(int y=1;y<=4;y++) {
                h.assertBlockPresent(Blocks.STONE,new BlockPos(7,y,z));h.assertBlockPresent(Blocks.STONE,new BlockPos(9,y,z));
            }
            h.assertTrue(folk.getInventory().getItem(0).getCount()==2 && folk.getInventory().getItem(0).hasCustomHoverName(),"walk changed private stock");
            org.slf4j.LoggerFactory.getLogger("WayfolkPastureGateWalk").info("actual gate path closeAfterQuery={}; grounded open-gate traversal or changed-gate refusal; stone walls/gate/private raw2 retained",closeAfterQuery);
            WayfolkTests.despawn(h,name);
        });
    }
}
