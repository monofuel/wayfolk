package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.ClipContext;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Isolated capability contrast, controlled language, ordinary private dispatcher.
 * The only exposed natural wall face is stone. Buried ore is never supplied
 * as a request target or a remembered location. */
@GameTestHolder("wayfolk_mine_access")
@PrefixGameTestTemplate(false)
public class MineAccessTests {
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void normalIronRequestOpensOnlySafeVisibleAccess(GameTestHelper h) throws Exception {
        runAccess(h,false,false);
    }
    static void runAccess(GameTestHelper h,boolean protectedFace,boolean wetFace) throws Exception {
        runAccess(h,protectedFace,wetFace,false);
    }
    static void runAccess(GameTestHelper h,boolean protectedFace,boolean wetFace,boolean pickupWindow) throws Exception {
        runAccess(h,protectedFace,wetFace,pickupWindow,false);
    }
    static void runAccess(GameTestHelper h,boolean protectedFace,boolean wetFace,boolean pickupWindow,boolean checkpointWalk) throws Exception {
        runAccess(h,protectedFace,wetFace,pickupWindow,checkpointWalk,false);
    }
    static void runAccess(GameTestHelper h,boolean protectedFace,boolean wetFace,boolean pickupWindow,boolean checkpointWalk,boolean grownAccess) throws Exception {
        runAccess(h,protectedFace,wetFace,pickupWindow,checkpointWalk,grownAccess,checkpointWalk?3:0);
    }
    static void runCheckpointRecovery(GameTestHelper h) throws Exception {
        runAccess(h,false,false,false,true,false,1);
    }
    private static void runAccess(GameTestHelper h,boolean protectedFace,boolean wetFace,boolean pickupWindow,boolean checkpointWalk,boolean grownAccess,int checkpointDisplacements) throws Exception {
        runAccess(h,protectedFace,wetFace,pickupWindow,checkpointWalk,grownAccess,checkpointDisplacements,false);
    }
    static void runObservationRecheck(GameTestHelper h) throws Exception {
        runAccess(h,false,false,false,false,false,0,true);
    }
    private static void runAccess(GameTestHelper h,boolean protectedFace,boolean wetFace,boolean pickupWindow,boolean checkpointWalk,boolean grownAccess,int checkpointDisplacements,boolean observationRecheck) throws Exception {
        runAccess(h,protectedFace,wetFace,pickupWindow,checkpointWalk,grownAccess,checkpointDisplacements,observationRecheck,false);
    }
    static void runMissingDropFacts(GameTestHelper h) throws Exception {
        runAccess(h,false,false,false,false,false,0,false,true);
    }
    private static void runAccess(GameTestHelper h,boolean protectedFace,boolean wetFace,boolean pickupWindow,boolean checkpointWalk,boolean grownAccess,int checkpointDisplacements,boolean observationRecheck,boolean missingDropFacts) throws Exception {
        runAccess(h,protectedFace,wetFace,pickupWindow,checkpointWalk,grownAccess,checkpointDisplacements,observationRecheck,missingDropFacts,false);
    }
    static void runProductiveAccess(GameTestHelper h) throws Exception {
        runAccess(h,false,false,true,false,false,0,false,false,true);
    }
    private static void runAccess(GameTestHelper h,boolean protectedFace,boolean wetFace,boolean pickupWindow,boolean checkpointWalk,boolean grownAccess,int checkpointDisplacements,boolean observationRecheck,boolean missingDropFacts,boolean productiveAccess) throws Exception {
        boolean recoverCheckpoint=checkpointWalk&&checkpointDisplacements==1;
        boolean negative=protectedFace||wetFace||pickupWindow||(checkpointWalk&&!recoverCheckpoint)||missingDropFacts;
        boolean singleOre=checkpointWalk||observationRecheck||missingDropFacts;
        boolean openedBeforeBlock=pickupWindow||checkpointWalk||missingDropFacts;
        int expectedOre=singleOre?1:4;
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("mine access requires its owned isolated world");
        WayfolkTests.floor(h);
        h.getLevel().getGameRules().getRule(net.minecraft.world.level.GameRules.RULE_DOMOBSPAWNING).set(false,h.getLevel().getServer());
        for(int x=0;x<16;x++) for(int y=1;y<=8;y++) for(int z=0;z<16;z++) h.setBlock(x,y,z,Blocks.STONE);
        for(int x=1;x<=3;x++) for(int y=1;y<=3;y++) for(int z=1;z<=6;z++) h.setBlock(x,y,z,Blocks.AIR);
        for(int z=0;z<=7;z++) for(int y=1;y<=4;y++) {
            h.setBlock(0,y,z,Blocks.BEDROCK);h.setBlock(4,y,z,Blocks.BEDROCK);
        }
        for(int x=0;x<=4;x++) for(int y=1;y<=4;y++) {h.setBlock(x,y,0,Blocks.BEDROCK);h.setBlock(x,y,7,Blocks.BEDROCK);}
        for(int x=0;x<=4;x++) for(int z=0;z<=7;z++) h.setBlock(x,4,z,Blocks.BEDROCK);
        BlockPos access=new BlockPos(4,2,3),metal=new BlockPos(1,1,2),tools=new BlockPos(1,1,5);
        h.setBlock(access,grownAccess?Blocks.GRANITE:Blocks.STONE);
        for(int x=5;x<=6;x++) for(int z=3;z<=4;z++)
            h.setBlock(x,2,z,(!singleOre||(x==5&&z==3))?Blocks.IRON_ORE:Blocks.STONE);
        if(!pickupWindow) {
            h.setBlock(4,3,3,Blocks.AIR);
            for(int x=5;x<=6;x++) for(int z=3;z<=4;z++) h.setBlock(x,3,z,Blocks.AIR);
        }
        if(checkpointWalk) {
            h.setBlock(4,4,3,Blocks.AIR);
            for(int x=5;x<=6;x++) for(int z=3;z<=4;z++) h.setBlock(x,4,z,Blocks.AIR);
        }
        if(wetFace) h.setBlock(5,2,3,Blocks.WATER);
        h.setBlock(metal,Blocks.CHEST);h.setBlock(tools,Blocks.CHEST);
        String policy=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"))+
            "\ndecide=function(key,instructions,options) "+
            "if key:match('^chat_route:') then assert(options.task);on_decision(key,'task') "+
            "elseif key:match('^intent:') then assert(options.mine_ore);on_decision(key,'mine_ore',{name='',items={{item='raw_iron',count="+expectedOre+"}}}) "+
            "elseif key:match('^homestead_plan:') then on_decision(key,options.wait and 'wait' or next(options)) end;return true end\n";
        if(checkpointWalk) policy += "\nlocal priorCheckpoint=jobs.checkpoint\n"+
            "jobs.checkpoint=function(p) priorCheckpoint(p);"+
            "if p.phase=='mining exposed ore' and (memory.get('r74_checkpoint_walks') or 0)<"+checkpointDisplacements+" then "+
            "memory.set('r71_floor_walk_started',true);memory.set('r74_checkpoint_walks',(memory.get('r74_checkpoint_walks') or 0)+1);local t=p.target;assert(t and inspectBlock(t.x,t.y,t.z).ore);"+
            "local arrived=goTo(t.x+0.5,t.z+0.5,0.15,600,nil,t.y+1);"+
            "if arrived and not me.onGround then waitUntil(function() return me.onGround end,20) end;"+
            "assert(arrived and me.onGround and math.floor(me.x)==t.x and math.floor(me.z)==t.z and math.abs(me.y-t.y-1)<0.2,'checkpoint floor walk did not physically arrive');"+
            "memory.set('r71_floor_walk_finished',{x=t.x,y=t.y,z=t.z}) end end\n";
        if(observationRecheck) policy += "\nlocal actualInspect=inspectBlock;inspectBlock=function(...) local v,e=actualInspect(...);"+
            "if v and v.block=='iron_ore' then local n=(memory.get('r75_ore_reads') or 0)+1;memory.set('r75_ore_reads',n);"+
            "if n==2 then memory.set('r75_dropped_observation',true);return nil,'controlled unavailable block response' end end;return v,e end\n";
        if(missingDropFacts) policy += "\nlocal actualInspect=inspectBlock;inspectBlock=function(...) local v,e=actualInspect(...);"+
            "if v and v.ore==true then v.oreDrops=nil;memory.set('r76_missing_drop_facts',true) end;return v,e end\n";
        if(productiveAccess) policy += "\nlocal scan=Site.scan;Site.scan=function(...) local r=(memory.get('requests') or {})[1];"+
            "if r and r.status=='working' and r.prospect and #r.prospect.opened==1 and not memory.get('r77_access_boundary') then "+
            "memory.set('r77_access_boundary',true);jobs.checkpoint({phase='verified new access before survey',request=r.id});waitTicks(5);"+
            "jobs.checkpoint({phase='verified new access before survey',request=r.id}) end;return scan(...) end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(3,1,3),policy);
        var folk=Folks.get(name);
        int pickSlot=grownAccess?2:0;
        folk.getInventory().setItem(0,new ItemStack(grownAccess?Items.STONE_AXE:Items.STONE_PICKAXE));
        if(grownAccess) folk.getInventory().setItem(pickSlot,new ItemStack(Items.STONE_PICKAXE));
        var namedOre=new ItemStack(Items.RAW_IRON,2);namedOre.setHoverName(net.minecraft.network.chat.Component.literal("Preserve personal ore"));
        var namedStone=new ItemStack(Items.COBBLESTONE,2);namedStone.setHoverName(net.minecraft.network.chat.Component.literal("Preserve personal stone"));
        folk.getInventory().setItem(1,namedOre);folk.getInventory().setItem(grownAccess?7:2,new ItemStack(Items.RAW_IRON,2));
        folk.getInventory().setItem(3,new ItemStack(Items.COBBLESTONE,3));folk.getInventory().setItem(4,namedStone);
        Vec3 eye=h.absoluteVec(new Vec3(3.5,2.62,3.5));
        var before=h.getLevel().clip(new ClipContext(eye,h.absoluteVec(new Vec3(5.5,2.5,3.5)),ClipContext.Block.OUTLINE,ClipContext.Fluid.NONE,folk));
        h.assertTrue(before.getBlockPos().equals(h.absolutePos(access)),"buried ore was already visible to the independent vanilla ray");
        var player=new ServerPlayer(h.getLevel().getServer(),h.getLevel(),new GameProfile(UUID.randomUUID(),"AccessCheck"));
        player.server.getPlayerList().placeNewPlayer(new FolkConnection(),player);
        Vec3 entrance=h.absoluteVec(new Vec3(3.5,1,3.5));player.teleportTo(h.getLevel(),entrance.x,entrance.y,entrance.z,0,0);
        boolean[] reloaded={false},finished={false};int[] generation={0};
        h.runAfterDelay(3,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"metals",metal)+WayfolkTests.chestRegistration(h,"tools",tools));
            if(grownAccess) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,MiningRehearsalTests.largeRegistry(h))),"grown registry setup failed");
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local s=settlement.get();local b,r,n=0,0,0;for _ in pairs(s.buildings) do b=b+1 end;for _,v in pairs(s.roads) do r=r+1;n=n+#settlement.recordedRoadNodes(v) end;return b==9 and r==9 and n==447")),"grown synthetic protection inputs changed");
            }
            if(protectedFace) {
                BlockPos p=h.absolutePos(access);
                WayfolkTests.lua(name,"local s=settlement.get();s.buildings.protected_access={purpose='house',footprint={x0="+p.getX()+",x1="+p.getX()+",z0="+p.getZ()+",z1="+p.getZ()+",y0="+p.getY()+",y1="+(p.getY()+1)+"}};memory.set('settlement',s)");
            }
            player.server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),"tell "+name+" Mine "+(singleOre?"one":"four")+" raw iron here and put the collected ore in shared storage.");
        });
        h.onEachTick(()->{
            if(finished[0]) return;
            h.assertTrue(folk.isAlive()&&!folk.isInWater(),"mine access entered an unsafe cell");
            String state=WayfolkTests.lua(name,"local r=memory.get('requests');return r and r[1] and r[1].status or 'pending'");
            if(productiveAccess&&!reloaded[0]&&state.equals("working")&&"true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];return r and r.prospect and #r.prospect.opened==1"))) {
                reloaded[0]=true;generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");
            }
            if(state.equals("blocked")) {
                if(productiveAccess&&(!reloaded[0]||ReloadCoordinator.generation()<=generation[0]||!ReloadCoordinator.status().get("phase").getAsString().equals("committed"))) return;
                int broken=0;for(int x=5;x<=6;x++) for(int z=3;z<=4;z++) if(h.getBlockState(new BlockPos(x,2,z)).isAir()) broken++;
                org.slf4j.LoggerFactory.getLogger("WayfolkMineAccess").info("visible-access blocked: capAir={}, actualOreBroken={}, freshStored={}, receipt={}",h.getBlockState(access).isAir(),broken,WayfolkTests.stored(h,metal,Items.RAW_IRON),WayfolkTests.lua(name,"local r=memory.get('requests')[1];return r.id..'/'..r.kind..'/'..r.count..'/'..r.status..'/'..tostring(r.error)"));
                if(negative) {
                    h.assertBlockPresent(openedBeforeBlock?Blocks.AIR:Blocks.STONE,access);
                    h.assertTrue(broken==0&&WayfolkTests.stored(h,metal,Items.RAW_IRON)==0,"unsafe face produced false mining progress");
                    h.assertTrue(folk.getInventory().getItem(0).getDamageValue()==(openedBeforeBlock?1:0),"unsafe ore/access damage changed");
                    if(wetFace) h.assertBlockPresent(Blocks.WATER,new BlockPos(5,2,3));
                    h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];return r.kind=='mine_ore' and r.count=="+expectedOre+" and r.recipient=='"+player.getUUID()+"' and r.actor=='"+player.getUUID()+"' and r.minedBlocks==0 and next(r.yield)==nil and next(r.stored)==nil and memory.get('__transfer')==nil")),"blocked private ore receipt changed");
                    int original=0,named=0;for(var stack:folk.getInventory().items) if(stack.is(Items.RAW_IRON)) {if(stack.hasCustomHoverName()) named+=stack.getCount();else original+=stack.getCount();}
                    h.assertTrue(original==2&&named==2,"blocked access lost original stock");
                    if(!openedBeforeBlock) org.slf4j.LoggerFactory.getLogger("WayfolkMineAccess").info("PASS unsafe visible face left intact: protected={}, water={}, ore0/stored0, toolunworn, private/original custody",protectedFace,wetFace);
                    if(missingDropFacts) {
                        h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];return memory.get('r76_missing_drop_facts')==true and r.error=='ore drop observations are incomplete' and r.lastOreObservation.metadata_missing==1 and r.lastOreObservation.other_blocks_observed==0")),"incomplete drop facts were reported as nonmatching ore");
                        h.assertBlockPresent(Blocks.IRON_ORE,new BlockPos(5,2,3));
                        for(int x=1;x<=6;x++) for(int z=1;z<=6;z++) h.assertBlockPresent(Blocks.STONE,new BlockPos(x,0,z));
                        org.slf4j.LoggerFactory.getLogger("WayfolkMineAccess").info("PASS incomplete drop facts: actual access1/ore0/freshStored0/toolWear1, specific blocker, plain2+named2/private/floors conserved");
                    }
                    if(pickupWindow) org.slf4j.LoggerFactory.getLogger("WayfolkMineAccess").info("PASS original short pickup window: accessStone1/ore0/stored0, no stranded ore, original private stock retained");
                    if(productiveAccess) {
                        h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];return #r.prospect.opened==1 and r.noProgress==0 and r.retryAt>tick and r.retryAt-tick<=600 and r.notice:find('newly opened mine access face',1,true)~=nil")),"new verified access work lost productive scheduling across reload");
                        for(int x=1;x<=6;x++) for(int z=1;z<=6;z++) h.assertBlockPresent(Blocks.STONE,new BlockPos(x,0,z));
                        org.slf4j.LoggerFactory.getLogger("WayfolkMineAccess").info("PASS productive access across committed reload: actual access1/ore0/store0/toolWear1/plain2+named2, same private request, productive<=600ticks without false completion");
                    }
                    if(checkpointWalk) {
                        h.assertTrue("true".equals(WayfolkTests.lua(name,"local p=memory.get('r71_floor_walk_finished');return type(p)=='table' and math.floor(me.x)==p.x and math.floor(me.z)==p.z and math.abs(me.y-p.y-1)<0.2 and memory.get('requests')[1].error==\"I couldn't regain a safe mining position\"")),"blocked before actual checkpoint walking/target-floor refusal");
                        h.assertTrue(folk.onGround()&&h.getLevel().getBlockState(BlockPos.containing(folk.getX(),folk.getY()-0.1,folk.getZ())).is(Blocks.IRON_ORE),"checkpoint did not actually reach the ore support");
                        org.slf4j.LoggerFactory.getLogger("WayfolkMineAccess").info("PASS actual checkpoint native walk: grounded on sole ore support, ore1 intact, accessStone1/toolWear1/freshStored0, private/plain2+named2 conserved");
                    }
                    finished[0]=true;player.server.getPlayerList().remove(player);WayfolkTests.despawn(h,name);h.succeed();return;
                }
                h.fail("ordinary iron request cannot yet open safe visible stone access");return;
            }
            if(negative&&state.equals("done")) {h.fail("unsafe access request falsely completed");return;}
            if(!checkpointWalk&&!productiveAccess&&!reloaded[0]&&h.getBlockState(access).isAir()) {
                reloaded[0]=true;generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");
            }
            if(!state.equals("done")) return;
            h.assertBlockPresent(Blocks.AIR,access);
            for(int x=5;x<=6;x++) for(int z=3;z<=4;z++) h.assertBlockPresent((!singleOre||(x==5&&z==3))?Blocks.AIR:Blocks.STONE,new BlockPos(x,2,z));
            h.assertBlockPresent(Blocks.BEDROCK,new BlockPos(4,1,3));h.assertBlockPresent(Blocks.AIR,new BlockPos(4,3,3));
            for(int x=1;x<=6;x++) for(int z=1;z<=6;z++) h.assertBlockPresent(Blocks.STONE,new BlockPos(x,0,z));
            h.assertTrue(WayfolkTests.stored(h,metal,Items.RAW_IRON)==expectedOre&&WayfolkTests.stored(h,metal,Items.IRON_INGOT)==0,"actual fresh ore was not stored exactly");
            int plain=0,custom=0,oldStone=0,namedStoneCount=0;
            for(var stack:folk.getInventory().items) {
                if(stack.is(Items.RAW_IRON)) {if(stack.hasCustomHoverName()) custom+=stack.getCount();else plain+=stack.getCount();}
                if(stack.is(Items.COBBLESTONE)) {if(stack.hasCustomHoverName()) namedStoneCount+=stack.getCount();else oldStone+=stack.getCount();}
            }
            h.assertTrue(plain==2&&custom==2&&oldStone>=3&&namedStoneCount==2,"starting plain/custom custody changed");
            if(!checkpointWalk) h.assertTrue(reloaded[0]&&ReloadCoordinator.generation()>generation[0]&&ReloadCoordinator.status().get("phase").getAsString().equals("committed"),"access reload did not commit");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local rows=memory.get('requests');local r=rows[1];return #rows==1 and r.id==1 and r.item=='raw_iron' and r.count=="+expectedOre+" and r.minedBlocks=="+expectedOre+" and r.yield.raw_iron=="+expectedOre+" and r.stored.raw_iron=="+expectedOre+" and r.original.raw_iron==2 and r.recipient=='"+player.getUUID()+"' and r.actor=='"+player.getUUID()+"' and r.target.x=="+entrance.x+" and r.target.y=="+entrance.y+" and r.target.z=="+entrance.z+" and r.active==nil and memory.get('__transfer')==nil")),"ore receipt counted access stone or lost private target/custody");
            h.assertTrue(folk.getInventory().getItem(pickSlot).is(Items.STONE_PICKAXE)&&folk.getInventory().getItem(pickSlot).getDamageValue()>0,"survival tool was not used");
            if(grownAccess) org.slf4j.LoggerFactory.getLogger("WayfolkMineAccess").info("PASS grown-registry granite access: pickSlot2/granite1/ore4/freshStored4, private/plain2+named2/floors/reload conserved");
            if(observationRecheck) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];return memory.get('r75_dropped_observation')==true and memory.get('r75_ore_reads')>=3 and r.lastOreObservation.rechecks==1")),"ore was mined without the controlled missing-read/recheck boundary");
                h.assertTrue(folk.getInventory().getItem(pickSlot).getDamageValue()==2,"observation retry changed physical break/tool accounting");
                org.slf4j.LoggerFactory.getLogger("WayfolkMineAccess").info("PASS controlled unavailable pre-swing read: actualStone1/ore1/freshStored1/toolWear2, plain2+named2/floors/reload/private receipt conserved");
            }
            if(recoverCheckpoint) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"return memory.get('r74_checkpoint_walks')==1 and type(memory.get('r71_floor_walk_finished'))=='table'")),"recovery did not cross the actual checkpoint walk");
                h.assertTrue(folk.getInventory().getItem(pickSlot).getDamageValue()==2,"recovery broke another block or lost tool conservation");
                org.slf4j.LoggerFactory.getLogger("WayfolkMineAccess").info("PASS bounded checkpoint recovery: actual native floor walk then safe reposition, ore1/freshStored1, accessStone1/toolWear2/private/plain2+named2 conserved");
            } else if(!observationRecheck) org.slf4j.LoggerFactory.getLogger("WayfolkMineAccess").info("PASS visible access: actualStoneOpened=1, actualOreBroken=4, freshStored=4, originalPlain2+named2, floors/intactbedrock, reload/private receipt, no buried target supplied");
            finished[0]=true;player.server.getPlayerList().remove(player);WayfolkTests.despawn(h,name);h.succeed();
        });
    }
}
