package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.DevLog;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.DoorBlock;
import net.minecraft.world.level.block.SlabBlock;
import net.minecraft.world.level.block.state.properties.DoorHingeSide;
import net.minecraft.world.level.block.state.properties.DoubleBlockHalf;
import net.minecraft.world.level.block.state.properties.SlabType;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * The continuing base's storage doorway, reached by ordinary crafting
 * requests from a workshop to the north-east. The recessed slab lane runs
 * west along the storage's north wall, then south over the torch-post grass
 * cell onto the outside entrance cell, one step below an open west/left
 * spruce door. A two-wide slab road also leaves the entrance to the south.
 */
@GameTestHolder("wayfolk_doorway")
@PrefixGameTestTemplate(false)
public class DoorDispatchTests {
    private static final org.slf4j.Logger LOG = org.slf4j.LoggerFactory.getLogger("WayfolkDoorDispatch");

    private static BlockPos support(GameTestHelper h,Vec3 feet) {
        return BlockPos.containing(feet.x,feet.y-0.01,feet.z);
    }

    /** True when the block under the body's centre has a collision top at the feet. */
    private static boolean supported(GameTestHelper h,Vec3 feet) {
        BlockPos below=support(h,feet);
        var shape=h.getBlockState(below).getCollisionShape(h.getLevel(),h.absolutePos(below));
        return !shape.isEmpty() && Math.abs(below.getY()+shape.max(Direction.Axis.Y)-feet.y)<0.01;
    }

    @GameTest(template="empty16",timeoutTicks=12000,batch="dispatched_open_door")
    public static void craftRequestsEnterAndLeaveStorageThroughOpenDoorFromSouthRoad(GameTestHelper h) {
        WayfolkTests.floor(h);
        for(int x=5;x<=11;x++) for(int z=5;z<=11;z++) {
            h.setBlock(x,0,z,Blocks.GRASS_BLOCK);
            h.setBlock(x,4,z,Blocks.SPRUCE_PLANKS);
            h.setBlock(x,5,z,Blocks.SNOW);
            if(x==5 || x==11 || z==5 || z==11) for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.SPRUCE_PLANKS);
        }
        h.setBlock(5,0,7,Blocks.DIRT); h.setBlock(5,0,9,Blocks.DIRT);
        h.setBlock(6,1,9,Blocks.SNOW);
        // Recessed two-wide road along x=3..4 from the south, ending at the
        // entrance cell (4,8); the north side keeps its grass and torch post.
        for(int x=3;x<=4;x++) for(int z=7;z<=14;z++) {
            if(x==4 && z==7) continue;
            h.setBlock(x,-1,z,Blocks.DIRT);
            h.setBlock(x,0,z,Blocks.SPRUCE_SLAB.defaultBlockState().setValue(SlabBlock.TYPE,SlabType.BOTTOM));
        }
        h.setBlock(4,0,7,Blocks.GRASS_BLOCK);
        h.setBlock(4,1,7,Blocks.TORCH);
        // Recessed slab lane observed under the live approach: along z=4
        // beside the north wall, then south along x=4 to the torch-post cell.
        for(int x=4;x<=11;x++) {
            h.setBlock(x,-1,4,Blocks.DIRT);
            h.setBlock(x,0,4,Blocks.SPRUCE_SLAB.defaultBlockState().setValue(SlabBlock.TYPE,SlabType.BOTTOM));
        }
        for(int z=5;z<=6;z++) {
            h.setBlock(4,-1,z,Blocks.DIRT);
            h.setBlock(4,0,z,Blocks.SPRUCE_SLAB.defaultBlockState().setValue(SlabBlock.TYPE,SlabType.BOTTOM));
        }
        var door=Blocks.SPRUCE_DOOR.defaultBlockState().setValue(DoorBlock.FACING,Direction.WEST)
            .setValue(DoorBlock.HINGE,DoorHingeSide.LEFT).setValue(DoorBlock.OPEN,true);
        h.setBlock(5,1,8,door); h.setBlock(5,2,8,door.setValue(DoorBlock.HALF,DoubleBlockHalf.UPPER));
        BlockPos woodAt=new BlockPos(8,1,6),stoneAt=new BlockPos(12,1,1);
        h.setBlock(woodAt,Blocks.CHEST); h.setBlock(stoneAt,Blocks.CHEST); h.setBlock(14,1,1,Blocks.CRAFTING_TABLE);
        ((Container)h.getBlockEntity(woodAt)).setItem(0,new ItemStack(Items.OAK_PLANKS,24));
        var server=h.getLevel().getServer();
        var visitor=new ServerPlayer(server,h.getLevel(),new GameProfile(UUID.randomUUID(),"DoorDispatch"));
        server.getPlayerList().placeNewPlayer(new FolkConnection(),visitor);
        Vec3 standing=h.absoluteVec(new Vec3(14.5,1,14.5));
        visitor.teleportTo(h.getLevel(),standing.x,standing.y,standing.z,0,0);
        String policy=WayfolkTests.normalPolicy("wait")+"\ndecide=function(key,instructions,options) if key:match('^chat_route:') then on_decision(key,'task') "
            +"elseif key:match('^intent:') or key:match('^intent_args:') then on_decision(key,'craft_items',{items={{item='chest',count=1}}}) "
            +"elseif key:match('^homestead_plan:') then on_decision(key,options.wait and 'wait' or next(options)) end; return true end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(13,1,3),policy);
        var folk=Folks.get(name);
        BlockPos o=h.absolutePos(BlockPos.ZERO);
        String settlement="local v=settlement.get(); v.buildings.door_store={id='door_store',purpose='storage',state='existing',footprint={x0="+(o.getX()+5)+",x1="+(o.getX()+11)+",z0="+(o.getZ()+5)+",z1="+(o.getZ()+11)+"},entrance={x="+(o.getX()+4)+",y="+(o.getY()+1)+",z="+(o.getZ()+8)+"}}; memory.set('settlement',v)\n";
        String observer="memory.set('test_door_reads',0); memory.set('test_jumps',0); local originalInspect=inspectBlock; inspectBlock=function(...) memory.set('test_door_reads',memory.get('test_door_reads')+1); return originalInspect(...) end; local originalJump=jump; jump=function(...) memory.set('test_jumps',memory.get('test_jumps')+1); return originalJump(...) end; return true";
        // Rounds 1 and 2 must complete; round 3 seals the interior behind the
        // door and must end in an honest blocked request.
        int[] round={0},entries={0},exits={0},stalls={0},sealedStalls={0},transientBlocks={0},traceLines={0};
        long[] sentAt={0},logCursor={0},collisions={0};
        String[] side={"out"},lastState={""};
        StringBuilder roundTimes=new StringBuilder();
        h.runAfterDelay(3,()->{
            String installed=WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"wood",woodAt)+WayfolkTests.chestRegistration(h,"stone",stoneAt)
                +"memory.set('storage_labeled',true); memory.set('storage_label_style','wall'); "+settlement+observer);
            h.assertTrue(installed.equals("true"),"fixture observer/registration failed to install: "+installed);
            h.assertTrue(h.getBlockState(new BlockPos(5,1,8)).equals(door),"fixture lower door differs from live state");
            LOG.info("dispatch door fixture {} start={} maxUpStep={} bodyWidth={}",name,h.relativeVec(folk.position()),folk.maxUpStep(),folk.getBbWidth());
            for(var entry:DevLog.since(0)) logCursor[0]=Math.max(logCursor[0],entry.seq());
            round[0]=1; sentAt[0]=h.getTick();
            server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(),"tell "+name+" please craft one chest");
        });
        h.onEachTick(()->{
            if(round[0]==0) return;
            Vec3 p=h.relativeVec(folk.position());
            boolean grounded=folk.onGround();
            if(p.x>3.9 && p.x<7.1 && p.z>6.3 && p.z<9.7 && traceLines[0]<1500) {
                traceLines[0]++;
                LOG.info("doorway trace round={} tick={} x={} y={} z={} onGround={} collision={} yaw={}",round[0],h.getTick(),p.x,p.y,p.z,grounded,folk.horizontalCollision,folk.getYRot());
            }
            if(folk.horizontalCollision && p.x>4.5 && p.x<5.0 && Math.abs(p.y-0.5)<0.05) collisions[0]++;
            // A crossing counts only once the whole 0.6-wide body has left the
            // door column (x 5..6) and stands on a block whose top is the feet.
            if(grounded && side[0].equals("out") && p.x>6.3 && p.x<10.7 && p.z>6.3 && p.z<10.7 && supported(h,p)) { side[0]="in"; entries[0]++; LOG.info("grounded inside round={} tick={} at {} on {}",round[0],h.getTick(),p,h.getBlockState(support(h,p))); }
            else if(grounded && side[0].equals("in") && p.x<4.7 && supported(h,p)) { side[0]="out"; exits[0]++; LOG.info("grounded outside round={} tick={} at {} on {}",round[0],h.getTick(),p,h.getBlockState(support(h,p))); }
            for(var entry:DevLog.since(logCursor[0])) {
                logCursor[0]=Math.max(logCursor[0],entry.seq());
                if(!entry.line().startsWith("lua: "+name+": ")) continue;
                if(entry.line().contains("navigation:") || entry.line().contains("storage")) LOG.info("round={} tick={} {}",round[0],h.getTick(),entry.line());
                if(entry.line().contains("navigation: blocked Minecraft node")) { if(round[0]<=2) stalls[0]++; else sealedStalls[0]++; }
            }
            String state=WayfolkTests.lua(name,"local r=memory.get('requests'); if not r or #r<"+round[0]+" then return 'pending' end; return r["+round[0]+"].status..'|'..tostring(r["+round[0]+"].error)");
            if(!state.equals(lastState[0])) {
                LOG.info("round={} tick={} request state {}",round[0],h.getTick(),state);
                if(round[0]<=2 && state.startsWith("blocked")) transientBlocks[0]++;
                lastState[0]=state;
            }
            if(round[0]<=2) {
                if(state.startsWith("unsupported") || state.startsWith("rejected") || state.startsWith("cancelled")) h.fail("round "+round[0]+" request ended "+state);
                if(!state.startsWith("done|")) return;
                h.assertTrue(WayfolkTests.stored(h,stoneAt,Items.CHEST)==round[0],"round "+round[0]+" did not deliver exactly one crafted chest");
                h.assertTrue(entries[0]>=round[0] && exits[0]>=round[0] && side[0].equals("out"),"round "+round[0]+" lacks grounded entry/exit: entries="+entries[0]+" exits="+exits[0]+" side="+side[0]);
                long ticks=h.getTick()-sentAt[0];
                roundTimes.append("r").append(round[0]).append('=').append(ticks).append("t ");
                LOG.info("dispatch round {} done ticks={} entries={} exits={} stalls={} collisionFrames={} inspectCalls={} jumpCalls={} metrics={}",round[0],ticks,entries[0],exits[0],stalls[0],collisions[0],
                    WayfolkTests.lua(name,"memory.get('test_door_reads')"),WayfolkTests.lua(name,"memory.get('test_jumps')"),
                    WayfolkTests.lua(name,"local m=memory.get('minecraft_navigation_metrics') or {}; return tostring(m.paths)..' paths '..tostring(m.nodes)..' nodes '..tostring(m.legs)..' legs '..tostring(m.ticks)..' ticks'"));
                round[0]++; sentAt[0]=h.getTick();
                if(round[0]==3) {
                    h.setBlock(6,1,8,Blocks.SPRUCE_PLANKS); h.setBlock(6,2,8,Blocks.SPRUCE_PLANKS);
                }
                server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(),"tell "+name+" please craft one chest");
                return;
            }
            if(state.startsWith("done")) h.fail("sealed storage round reported done");
            if(!state.startsWith("blocked|")) {
                if(h.getTick()-sentAt[0]>3000) h.fail("sealed storage round did not reach an honest blocked outcome: "+state);
                return;
            }
            LOG.info("dispatch sealed round blocked ticks={} state={} at={}",h.getTick()-sentAt[0],state,p);
            h.assertTrue(state.length()>"blocked|".length() && !state.endsWith("|nil"),"blocked request lacks its reason");
            h.assertTrue(side[0].equals("out") && p.x<5,"bot entered the sealed storage");
            h.assertTrue(WayfolkTests.stored(h,stoneAt,Items.CHEST)==2 && WayfolkTests.stored(h,woodAt,Items.OAK_PLANKS)==8 && WayfolkTests.count(name,Items.OAK_PLANKS)==0,"sealed round changed supplies or crafted output");
            h.assertTrue(h.getBlockState(new BlockPos(5,1,8)).equals(door) && h.getBlockState(new BlockPos(5,2,8)).equals(door.setValue(DoorBlock.HALF,DoubleBlockHalf.UPPER)),"open west/left door changed");
            for(int x=3;x<=4;x++) for(int z=8;z<=14;z++) h.assertTrue(h.getBlockState(new BlockPos(x,0,z)).is(Blocks.SPRUCE_SLAB) && h.getBlockState(new BlockPos(x,0,z)).getValue(SlabBlock.TYPE)==SlabType.BOTTOM,"road slab changed at "+x+","+z);
            for(int i=0;i<10;i++) { BlockPos lane=i<8?new BlockPos(4+i,0,4):new BlockPos(4,0,i-3); h.assertTrue(h.getBlockState(lane).is(Blocks.SPRUCE_SLAB) && h.getBlockState(lane).getValue(SlabBlock.TYPE)==SlabType.BOTTOM,"north lane slab changed at "+lane); }
            h.assertBlockPresent(Blocks.SPRUCE_PLANKS,new BlockPos(5,3,8));
            h.assertBlockPresent(Blocks.TORCH,new BlockPos(4,1,7));
            h.assertBlockPresent(Blocks.GRASS_BLOCK,new BlockPos(4,0,7));
            LOG.info("normal dispatched doorway rounds={} entries={} exits={} stalls={} sealedStalls={} transientBlocks={} collisionFrames={} inspectCalls={} jumpCalls={} {}",2,entries[0],exits[0],stalls[0],sealedStalls[0],transientBlocks[0],collisions[0],
                WayfolkTests.lua(name,"memory.get('test_door_reads')"),WayfolkTests.lua(name,"memory.get('test_jumps')"),roundTimes);
            h.assertTrue(stalls[0]==0 && transientBlocks[0]==0,"ordinary dispatched doorway stalled "+stalls[0]+" time(s), transient blocks "+transientBlocks[0]+"; collisionFrames="+collisions[0]+" "+roundTimes);
            server.getPlayerList().remove(visitor); WayfolkTests.despawn(h,name);
            h.succeed();
        });
    }
}
