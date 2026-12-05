package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.DevLog;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.DoorBlock;
import net.minecraft.world.level.block.SlabBlock;
import net.minecraft.world.level.block.state.properties.DoorHingeSide;
import net.minecraft.world.level.block.state.properties.DoubleBlockHalf;
import net.minecraft.world.level.block.state.properties.SlabType;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** The continuing base's bottom-slab to full floor/open west door/low roof. */
@GameTestHolder("wayfolk_travel")
@PrefixGameTestTemplate(false)
public class DoorTraversalTests {
    private static final String CONTROLLED_TURNS = """
        local actions={
          ['[Isolated doorway rehearsal] Follow me, please.']='follow',
          ['[Isolated doorway rehearsal] Stop and wait here, please.']='stay',
          ['[Isolated doorway rehearsal] Come over to me, please.']='come',
          ['[Isolated doorway rehearsal] Please stop walking and wait.']='stay',
          ['[Isolated doorway rehearsal] Follow me again, please.']='follow'
        }
        local pending,normalUpdate=nil,update
        agentTurn=function(key,chatKey,_,offers)
          for _,chat in ipairs(memory.get('pending_chats') or {}) do
            if chat.key==chatKey then
              local action=assert(actions[chat.text],chat.text)
              assert(offers[action])
              pending={key=key,action=action}
              return true
            end
          end
          error('the fixture took a turn without its original chat')
        end
        function update()
          if pending then
            local turn=pending;pending=nil
            on_agent_action(turn.key,turn.action,{})
            on_agent_reply(turn.key,{text=''})
          end
          return normalUpdate()
        end
        """;

    private static void target(GameTestHelper h,ServerPlayer player,double x,double y) {
        Vec3 p=h.absoluteVec(new Vec3(x,y,8.5));
        player.teleportTo(h.getLevel(),p.x,p.y,p.z,0,0);
    }
    private static void tell(ServerPlayer player,String name,String text) {
        player.server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),
            "tell "+name+" [Isolated doorway rehearsal] "+text);
    }

    @GameTest(template="empty16",timeoutTicks=12000,batch="fractional_open_door")
    public static void normalFollowAndComeCrossDoorBothWaysAndHonorStop(GameTestHelper h) throws java.io.IOException {
        run(h, false);
    }

    static void run(GameTestHelper h, boolean controlledTurns) throws java.io.IOException {
        WayfolkTests.floor(h);
        // Only the owned outside approach is extended for real-time stop latency.
        for(int x=-32;x<=4;x++) for(int z=7;z<=9;z++) {
            h.setBlock(x,-1,z,Blocks.DIRT);
            h.setBlock(x,0,z,Blocks.SPRUCE_SLAB.defaultBlockState().setValue(SlabBlock.TYPE,SlabType.BOTTOM));
            for(int y=1;y<=4;y++) h.setBlock(x,y,z,Blocks.AIR);
        }
        for(int x=5;x<=11;x++) for(int z=5;z<=11;z++) {
            h.setBlock(x,0,z,Blocks.GRASS_BLOCK);
            h.setBlock(x,4,z,Blocks.SPRUCE_PLANKS);
            h.setBlock(x,5,z,Blocks.SNOW);
            if(x==5 || x==11 || z==5 || z==11) for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.SPRUCE_PLANKS);
        }
        h.setBlock(4,0,7,Blocks.GRASS_BLOCK);
        h.setBlock(4,1,7,Blocks.TORCH);
        h.setBlock(5,0,7,Blocks.DIRT); h.setBlock(5,0,9,Blocks.DIRT);
        h.setBlock(6,1,9,Blocks.SNOW);
        var door=Blocks.SPRUCE_DOOR.defaultBlockState().setValue(DoorBlock.FACING,Direction.WEST)
            .setValue(DoorBlock.HINGE,DoorHingeSide.LEFT).setValue(DoorBlock.OPEN,true);
        h.setBlock(5,1,8,door); h.setBlock(5,2,8,door.setValue(DoorBlock.HALF,DoubleBlockHalf.UPPER));
        String policy=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        if(controlledTurns) policy+="\n"+CONTROLLED_TURNS;
        String name=WayfolkTests.spawn(h,new BlockPos(4,1,8),policy);
        var folk=Folks.get(name); var server=h.getLevel().getServer();
        // Exact initial fixture placement only; all requested movement uses
        // the ordinary pathfinder and player inputs after this point.
        Vec3 atEdge=h.absoluteVec(new Vec3(4.6999999880791,0.5,8.51352299156174));
        folk.teleportTo(h.getLevel(),atEdge.x,atEdge.y,atEdge.z,-90,0);
        var player=new ServerPlayer(server,h.getLevel(),new GameProfile(UUID.randomUUID(),"DoorwayCheck"));
        server.getPlayerList().placeNewPlayer(new FolkConnection(),player);
        target(h,player,10.5,1);
        int[] phase={0},round={0};
        long[] phaseTick={0},startedTick={0},queryStart={0};
        double[] stoppedX={0};
        boolean[] stopSent={false};
        long[] collisions={0};
        long begin=System.nanoTime();
        h.runAfterDelay(3,()->{
            String installed=WayfolkTests.lua(name,"""
                memory.set('test_door_reads',0)
                memory.set('test_jumps',0)
                memory.set('test_stops',{})
                local originalInspect=inspectBlock
                inspectBlock=function(...)
                  memory.set('test_door_reads',memory.get('test_door_reads')+1)
                  return originalInspect(...)
                end
                local originalJump=jump
                jump=function(...)
                  memory.set('test_jumps',memory.get('test_jumps')+1)
                  return originalJump(...)
                end
                local originalAction=on_agent_action
                on_agent_action=function(key,choice,details)
                  local before,previousMode,px=tasks.current(),memory.get('mode'),me.x
                  local result=originalAction(key,choice,details)
                  if choice=='stay' and memory.get('mode')=='stay' and previousMode~='stay' then
                    local stops=memory.get('test_stops')
                    stops[#stops+1]={task=before,x=px,tick=tick}
                    memory.set('test_stops',stops)
                  end
                  return result
                end
                return true
                """);
            h.assertTrue(installed.equals("true"),"fixture observer failed to install: "+installed);
            h.assertTrue(h.getBlockState(new BlockPos(5,1,8)).equals(door),"fixture lower door differs from live state");
            h.assertTrue(h.getBlockState(new BlockPos(5,2,8)).equals(door.setValue(DoorBlock.HALF,DoubleBlockHalf.UPPER)),"fixture upper door differs from live state");
            h.assertBlockPresent(Blocks.SPRUCE_PLANKS,new BlockPos(5,3,8));
            h.assertBlockPresent(Blocks.AIR,new BlockPos(6,3,8));
            org.slf4j.LoggerFactory.getLogger("WayfolkDoorTraversal").info("settled door fixture {} maxUpStep={} bodyHeight={} actualPos={} west/left/open lintelY={} roofY={}",name,folk.maxUpStep(),folk.getBbHeight(),h.relativeVec(folk.position()),h.absolutePos(new BlockPos(0,3,0)).getY(),h.absolutePos(new BlockPos(0,4,0)).getY());
            tell(player,name,"Follow me, please.");
        });
        // Scheduled callbacks make irreversible geometry failures terminal;
        // succeedWhen would retry GameTestAssertException until its timeout.
        h.onEachTick(()->{
            // Match ordinary survival time while production inference is in flight.
            try { Thread.sleep(50); } catch(InterruptedException error) { Thread.currentThread().interrupt(); throw new IllegalStateException(error); }
            Vec3 p=h.relativeVec(folk.position());
            if(folk.horizontalCollision && Math.abs(p.x-4.7)<0.1 && Math.abs(p.z-8.5)<0.3) collisions[0]++;
            for(var entry:DevLog.since(0)) if(entry.line().startsWith("lua: "+name+": navigation: blocked Minecraft node")) {
                org.slf4j.LoggerFactory.getLogger("WayfolkDoorTraversal").error("fractional doorway stalled at relative{} phase{} maxUpStep={} reads={} jumps={} collisionFrames={}: {}",p,phase[0],folk.maxUpStep(),WayfolkTests.lua(name,"memory.get('test_door_reads')"),WayfolkTests.lua(name,"memory.get('test_jumps')"),collisions[0],entry.line());
                server.getPlayerList().remove(player); WayfolkTests.despawn(h,name);
                h.fail("real fractional slab/open-door path stalled: "+entry.line());
            }
            if(phase[0]==0 && p.x>5.3 && Math.abs(p.y-1)<0.15 && folk.onGround() && folk.distanceTo(player)<=3) {
                startedTick[0]=h.getTick(); phase[0]=1;
                target(h,player,-28.5,0.5);
            } else if(phase[0]==1 && p.x<3.5 && !stopSent[0]) {
                stopSent[0]=true; tell(player,name,"Stop and wait here, please.");
            } else if(phase[0]==1 && stopSent[0] && "stay".equals(WayfolkTests.lua(name,"memory.get('mode')"))
                && folk.onGround() && folk.getDeltaMovement().horizontalDistance()<0.01) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('test_stops')[1].task=='approach_player'")),"outward stop did not interrupt an active ordinary path");
                stoppedX[0]=p.x; phaseTick[0]=h.getTick(); phase[0]=2;
            } else if(phase[0]==2 && h.getTick()-phaseTick[0]>=20) {
                h.assertTrue(Math.abs(p.x-stoppedX[0])<0.15,"outward stop left movement running");
                target(h,player,10.5,1); tell(player,name,"Come over to me, please.");
                stopSent[0]=false; phase[0]=3;
            } else if(phase[0]==3 && "approach_player".equals(WayfolkTests.lua(name,"tasks.current()")) && !stopSent[0]) {
                stopSent[0]=true; tell(player,name,"Please stop walking and wait.");
            } else if(phase[0]==3 && stopSent[0] && "stay".equals(WayfolkTests.lua(name,"memory.get('mode')"))
                && folk.onGround() && folk.getDeltaMovement().horizontalDistance()<0.01) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local s=memory.get('test_stops'); return #s==2 and s[2].task=='approach_player'")),"inward stop did not interrupt an active ordinary path");
                stoppedX[0]=p.x; phaseTick[0]=h.getTick(); phase[0]=4;
            } else if(phase[0]==4 && h.getTick()-phaseTick[0]>=20) {
                h.assertTrue(Math.abs(p.x-stoppedX[0])<0.15,"inward stop left movement running");
                tell(player,name,"Follow me again, please."); phase[0]=5; queryStart[0]=Long.parseLong(WayfolkTests.lua(name,"memory.get('test_door_reads')"));
            } else if(phase[0]==5 && p.x>5.3 && Math.abs(p.y-1)<0.15 && folk.onGround() && folk.distanceTo(player)<=3) {
                phase[0]=6; target(h,player,-8.5,0.5);
            } else if(phase[0]==6 && p.x<4.5 && Math.abs(p.y-0.5)<0.15 && folk.onGround() && folk.distanceTo(player)<=3) {
                round[0]++; phase[0]=5; target(h,player,10.5,1);
                if(round[0]>=3) phase[0]=7;
            }
            if(phase[0]!=7) return;
            h.assertTrue("true".equals(WayfolkTests.lua(name,"#memory.get('test_stops')==2 and #(memory.get('pending_chats') or {})==0")),"stop receipts or queued interpretation unresolved");
            h.assertTrue(h.getBlockState(new BlockPos(4,0,8)).getValue(SlabBlock.TYPE)==SlabType.BOTTOM,"bottom slab changed");
            h.assertTrue(h.getBlockState(new BlockPos(5,1,8)).equals(door),"open west/left door changed");
            h.assertBlockPresent(Blocks.SPRUCE_PLANKS,new BlockPos(5,3,8));
            h.assertBlockPresent(Blocks.SPRUCE_PLANKS,new BlockPos(5,1,7));
            h.assertBlockPresent(Blocks.TORCH,new BlockPos(4,1,7));
            h.assertBlockPresent(Blocks.GRASS_BLOCK,new BlockPos(4,0,7));
            long reads=Long.parseLong(WayfolkTests.lua(name,"memory.get('test_door_reads')"));
            org.slf4j.LoggerFactory.getLogger("WayfolkDoorTraversal").info("normal doorway repeated trips={} elapsedMs={} totalTicks={} movementTicks={} inspectCalls={} repeatInspectCalls={} jumpCalls={} collisionFrames={} stopReceipts={}",round[0],(System.nanoTime()-begin)/1000000,h.getTick(),h.getTick()-startedTick[0],reads,reads-queryStart[0],WayfolkTests.lua(name,"memory.get('test_jumps')"),collisions[0],WayfolkTests.lua(name,"local out={}; for _,s in ipairs(memory.get('test_stops')) do out[#out+1]=s.task..'@'..s.x end return table.concat(out,',')"));
            server.getPlayerList().remove(player); WayfolkTests.despawn(h,name);
            h.succeed();
        });
    }
}
