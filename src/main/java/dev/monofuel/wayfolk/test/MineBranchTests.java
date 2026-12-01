package dev.monofuel.wayfolk.test;

import com.google.gson.JsonParser;
import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Queries;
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
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Owned staged terrain/supplies; ordinary private orders and real survival actions. */
@GameTestHolder("wayfolk_mine_branch")
@PrefixGameTestTemplate(false)
public class MineBranchTests {
    private static final String TAG="[Isolated mine-return rehearsal] ";
    private static void carve(GameTestHelper h,int x0,int x1,int y0,int y1,int z0,int z1) {
        for(int x=x0;x<=x1;x++) for(int y=y0;y<=y1;y++) for(int z=z0;z<=z1;z++) h.setBlock(x,y,z,Blocks.AIR);
    }
    private static void tell(ServerPlayer player,String name,String text) {
        player.server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),"tell "+name+" "+TAG+text);
    }
    private static void readyRetry(String name) {
        // Isolated scheduler stimulus only: no physical helper/job call. Main
        // request34's deadline is never changed by this rehearsal.
        WayfolkTests.lua(name,"local rows=memory.get('requests');local r=rows[1];r.retryAt=tick;r.retryClock=nil;r.retryClockTick=nil;memory.set('requests',rows)");
    }
    private static void checkPending(GameTestHelper h,String name) {
        String result=WayfolkTests.lua(name,"for _,c in ipairs(memory.get('pending_chats') or {}) do if c.suspended then return c.validationError or 'suspended interpretation' end end;return 'ok'");
        if(!result.equals("ok") && !result.equals("error: no snapshot yet")) h.fail("ordinary interpretation ended without acceptance: "+result);
    }
    @GameTest(template="empty16",timeoutTicks=12000)
    public static void acceptedMineFindsSecondBranchAndReturnsWithoutClosedOldLegs(GameTestHelper h) throws java.io.IOException {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("continuation requires the owned isolated GameTest world");
        WayfolkTests.floor(h);
        h.getLevel().getGameRules().getRule(net.minecraft.world.level.GameRules.RULE_DOMOBSPAWNING).set(false,h.getLevel().getServer());
        h.onEachTick(()->{try {Thread.sleep(50);} catch(InterruptedException e) {Thread.currentThread().interrupt();throw new IllegalStateException(e);}});
        // One case owns this entire extended column. Same proven descending
        // stair as R46. The deep arm is a dead end; another already open arm
        // leaves the earlier junction. No target is injected into the receipt.
        for(int x=0;x<=34;x++) for(int y=1;y<=28;y++) for(int z=0;z<16;z++) h.setBlock(x,y,z,Blocks.STONE);
        carve(h,0,8,24,26,0,3);
        carve(h,2,2,24,26,4,8);
        carve(h,2,14,24,26,8,8);
        for(int i=0;i<6;i++) carve(h,3+i,3+i,23-i,25-i,9,9);
        carve(h,8,8,17,19,10,10);
        for(int i=0;i<6;i++) carve(h,7-i,7-i,16-i,18-i,10,10);
        carve(h,2,2,10,12,11,11);
        for(int i=0;i<4;i++) carve(h,3+i,3+i,9-i,11-i,11,11);
        carve(h,6,12,6,8,11,11);
        carve(h,8,28,17,19,10,10);
        h.setBlock(10,7,12,Blocks.COPPER_ORE);
        for(int x=24;x<=27;x++) h.setBlock(x,18,11,Blocks.IRON_ORE);
        BlockPos wood=new BlockPos(1,24,1),tools=new BlockPos(3,24,1),stone=new BlockPos(5,24,1),metals=new BlockPos(7,24,1);
        for(BlockPos p:new BlockPos[]{wood,tools,stone,metals}) h.setBlock(p,Blocks.CHEST);
        h.setBlock(4,24,2,Blocks.CRAFTING_TABLE);
        ((net.minecraft.world.Container)h.getBlockEntity(wood)).setItem(0,new ItemStack(Items.OAK_PLANKS,24));
        String name=WayfolkTests.spawn(h,new BlockPos(2,24,2),Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")));
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.STONE_PICKAXE));
        var personal=new ItemStack(Items.RAW_IRON,2);
        personal.setHoverName(net.minecraft.network.chat.Component.literal("Keep synthetic personal ore"));
        folk.getInventory().setItem(1,personal);
        folk.getInventory().setItem(2,new ItemStack(Items.RAW_IRON,2));
        var player=new ServerPlayer(h.getLevel().getServer(),h.getLevel(),new GameProfile(UUID.randomUUID(),"ContinueCheck"));
        player.server.getPlayerList().placeNewPlayer(new FolkConnection(),player);
        Vec3 entrance=h.absoluteVec(new Vec3(2.5,24,8.5));
        player.teleportTo(h.getLevel(),entrance.x,entrance.y,entrance.z,0,0);
        int[] phase={0},generation={0},firstVisits={0},branchGeneration={0};
        boolean[] continued={false},secondStarted={false};
        BlockPos[] closed={null};
        String[] center={null};
        long started=System.nanoTime();
        h.runAfterDelay(3,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"wood",wood)+WayfolkTests.chestRegistration(h,"tools",tools)+WayfolkTests.chestRegistration(h,"stone",stone)+WayfolkTests.chestRegistration(h,"metals",metals));
            tell(player,name,"Remember that this is our mine entrance.");
        });
        h.onEachTick(()->{
            if(phase[0]==6) return;
            h.assertTrue(folk.isAlive(),"continuation bot died");
            checkPending(h,name);
            if(phase[0]==0) {
                if(!"true".equals(WayfolkTests.lua(name,"local p=recallLocation('mine entrance','"+player.getUUID()+"',true);return p and math.abs(p.x-("+entrance.x+"))<0.2 and math.abs(p.y-("+entrance.y+"))<0.2 and math.abs(p.z-("+entrance.z+"))<0.2 or false"))) return;
                phase[0]=1;
                tell(player,name,"Mine four raw iron at the mine entrance and put what you collect in shared storage.");
                return;
            }
            String state=WayfolkTests.lua(name,"local r=memory.get('requests');return r and r[1] and r[1].status or 'pending'");
            if(phase[0]==1) {
                if(!state.equals("blocked")) return;
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];local e=r.explore;return r.minedBlocks==0 and next(r.yield)==nil and next(r.stored)==nil and e and e.hops==6 and e.workHops==6 and #e.visited==7 and memory.get('mine_exit')~=nil")),"first bounded segment lost progress or mined before the continuation");
                h.assertTrue(h.relativeVec(folk.position()).y<=7.2,"first segment did not physically descend");
                firstVisits[0]=Integer.parseInt(WayfolkTests.lua(name,"#memory.get('requests')[1].explore.visited"));
                center[0]=WayfolkTests.lua(name,"local c=memory.get('requests')[1].explore.center;return c.x..','..c.y..','..c.z");
                var leg=WayfolkTests.lua(name,"local p=memory.get('requests')[1].explore.visited[5];return p.x..','..p.y..','..p.z").split(",");
                closed[0]=new BlockPos(Integer.parseInt(leg[0]),Integer.parseInt(leg[1]),Integer.parseInt(leg[2]));
                phase[0]=2;
                tell(player,name,"Please craft one chest and put it in shared storage.");
                return;
            }
            if(phase[0]==2) {
                String craft=WayfolkTests.lua(name,"local r=memory.get('requests');return r and r[2] and r[2].status or 'pending'");
                if(craft.equals("blocked")) h.fail("base work blocked: "+WayfolkTests.lua(name,"memory.get('requests')[2].error"));
                if(!craft.equals("done")) return;
                h.assertTrue(h.relativeVec(folk.position()).y>=23.4,"craft completed without actual return to base");
                h.assertTrue(WayfolkTests.stored(h,stone,Items.CHEST)==1 && WayfolkTests.stored(h,wood,Items.OAK_PLANKS)==16,"base craft/delivery conservation failed");
                var c=center[0].split(",");
                String query="{\"x\":"+(Double.parseDouble(c[0])+0.5)+",\"z\":"+(Double.parseDouble(c[2])+0.5)+",\"radius\":0.2,\"targetY\":"+Double.parseDouble(c[1])+"}";
                h.assertTrue(!JsonParser.parseString(Queries.walkingPath(folk,query)).getAsJsonObject().get("ok").getAsBoolean(),"saved center did not exceed native direct-path vertical bound");
                generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");phase[0]=3;return;
            }
            if(phase[0]==3) {
                if(ReloadCoordinator.generation()<=generation[0] || !ReloadCoordinator.status().get("phase").getAsString().equals("committed")) return;
                readyRetry(name);phase[0]=4;return;
            }
            if(phase[0]==4) {
                if(state.equals("working")) secondStarted[0]=true;
                if(state.equals("blocked") && secondStarted[0]) h.fail("same mine stopped before reaching its other branch: "+WayfolkTests.lua(name,"memory.get('requests')[1].error"));
            }
            if(state.equals("working") && "true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];local e=r.explore;if not e or e.hops<=6 or #e.visited<="+firstVisits[0]+" then return false end;local c=e.center;local dx,dz=me.x-c.x-0.5,me.z-c.z-0.5;return me.onGround and dx*dx+dz*dz<=1.69 and math.abs(me.y-c.y)<=1.2"))) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];local e=r.explore;for _,p in ipairs(e.visited) do if (p.x-r.target.x)^2+(p.z-r.target.z)^2>40^2 or math.abs(p.y-r.target.y)>24 then return false end end;return r.id==1 and e.workHops<=6 and r.target.x=="+entrance.x+" and r.target.y=="+entrance.y+" and r.target.z=="+entrance.z)),"working continuation changed the original domain or work budget");
                if(!continued[0]) {
                    h.assertTrue(h.relativeVec(folk.position()).y>=16.4,"new frontier was not on the second branch");
                    h.assertTrue("true".equals(WayfolkTests.lua(name,"local e=memory.get('requests')[1].explore;local exit=memory.get('mine_exit');if e.pathSchema~=1 or not e.route or #e.route>=#e.visited or not exit or #exit.points~=#e.route or exit.next~=#e.route then return false end;for i,index in ipairs(e.route) do if index>=5 and index<=7 then return false end;local p=e.visited[index];local q=exit.points[i];if i>1 and (q.x~=p.x+0.5 or q.y~=p.y or q.z~=p.z+0.5) then return false end end;return true")),"current branch return route includes discarded deep-arm coverage");
                    // Change only the owned OLD arm AFTER the real branch
                    // transition. The correct reached route must avoid it.
                    h.assertTrue(h.getLevel().getBlockState(closed[0]).is(Blocks.AIR) && h.getLevel().getBlockState(closed[0].above()).is(Blocks.AIR),"old owned leg was not actually open");
                    h.getLevel().setBlockAndUpdate(closed[0],Blocks.STONE.defaultBlockState());
                    h.getLevel().setBlockAndUpdate(closed[0].above(),Blocks.STONE.defaultBlockState());
                    branchGeneration[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");
                    org.slf4j.LoggerFactory.getLogger("WayfolkMineBranch").info("second branch actual grounded arrival: {}",WayfolkTests.lua(name,"local e=memory.get('requests')[1].explore;return 'hops='..e.hops..', visited='..#e.visited..', route='..table.concat(e.route,',')"));
                    continued[0]=true;phase[0]=5;
                }
            }
            if(phase[0]==5 && state.equals("blocked")) h.fail("second branch/delivery blocked: "+WayfolkTests.lua(name,"memory.get('requests')[1].error"));
            if(!state.equals("done")) return;
            h.assertTrue(continued[0],"no grounded new-frontier arrival was observed while SAME receipt was working");
            h.assertTrue(h.relativeVec(folk.position()).y>=23.4,"mining completed without actual return for delivery");
            h.assertTrue(ReloadCoordinator.generation()>branchGeneration[0] && ReloadCoordinator.status().get("phase").getAsString().equals("committed"),"branch-transition reload did not commit");
            for(int x=24;x<=27;x++) h.assertBlockPresent(Blocks.AIR,new BlockPos(x,18,11));
            h.assertTrue(h.getLevel().getBlockState(closed[0]).is(Blocks.STONE) && h.getLevel().getBlockState(closed[0].above()).is(Blocks.STONE),"old branch obstruction was removed to hide a bad return route");
            h.assertBlockPresent(Blocks.COPPER_ORE,new BlockPos(10,7,12));
            h.assertTrue(WayfolkTests.stored(h,metals,Items.RAW_IRON)==4,"actual fresh mined yield was not stored exactly");
            h.assertTrue(WayfolkTests.stored(h,stone,Items.CHEST)==1 && WayfolkTests.stored(h,wood,Items.OAK_PLANKS)==16,"continued mining changed base-craft custody");
            int named=0,plain=0;
            for(var stack:folk.getInventory().items) if(stack.is(Items.RAW_IRON)) {if(stack.hasCustomHoverName()) named+=stack.getCount();else plain+=stack.getCount();}
            h.assertTrue(named==2 && plain==2,"continuation consumed/deposited/duplicated starting ore");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local a=memory.get('requests');local r=a[1];return #a==2 and r.id==1 and r.count==4 and r.minedBlocks==4 and r.yield.raw_iron==4 and r.stored.raw_iron==4 and r.original.raw_iron==2 and r.recipient=='"+player.getUUID()+"' and r.target.x=="+entrance.x+" and r.target.y=="+entrance.y+" and r.target.z=="+entrance.z+" and r.explore==nil and a[2].status=='done' and a[2].outputs[1].delivered==1 and memory.get('mine_exit')==nil and memory.get('__transfer')==nil")),"same accepted/private request, terminal cleanup, original anchor or actual custody changed");
            h.assertTrue(folk.getInventory().getItem(0).is(Items.STONE_PICKAXE) && folk.getInventory().getItem(0).getDamageValue()>0,"real mining tool was not used");
            org.slf4j.LoggerFactory.getLogger("WayfolkMineBranch").info("mine branch: firstSegmentHops=6, actualSecondBranch=true, baseChest=1, baseAndBranchReloads=true, oldArmStillBlocked=true, actualOreBroken=4, freshStored=4, startingPlain=2, startingNamed=2, originalAnchorRetained=true, upperY={}, elapsedMs={}",h.relativeVec(folk.position()).y,(System.nanoTime()-started)/1000000);
            phase[0]=6;player.server.getPlayerList().remove(player);WayfolkTests.despawn(h,name);h.succeed();
        });
    }
}
