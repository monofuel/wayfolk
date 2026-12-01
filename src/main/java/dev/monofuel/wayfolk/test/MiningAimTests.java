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

/** Delegated isolated test: controlled interpretation, normal dispatcher and real survival actions. */
@GameTestHolder("wayfolk_mining_aim")
@PrefixGameTestTemplate(false)
public class MiningAimTests {
    private static void carve(GameTestHelper h,int x0,int x1,int y0,int y1,int z0,int z1) {
        for(int x=x0;x<=x1;x++) for(int y=y0;y<=y1;y++) for(int z=z0;z<=z1;z++) h.setBlock(x,y,z,Blocks.AIR);
    }
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void normalMineReachesFootLevelOreWithoutClearingItsUpperWall(GameTestHelper h) throws java.io.IOException {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("aiming requires the owned isolated world");
        WayfolkTests.floor(h);
        h.getLevel().getGameRules().getRule(net.minecraft.world.level.GameRules.RULE_DOMOBSPAWNING).set(false,h.getLevel().getServer());
        h.onEachTick(()->{try {Thread.sleep(50);} catch(InterruptedException e) {Thread.currentThread().interrupt();throw new IllegalStateException(e);}});
        // Exact original R42 passage/foot-row geometry, before the wall-positive
        // fixture moved those four ores up. No extra standing pocket is carved.
        for(int x=0;x<16;x++) for(int y=1;y<=8;y++) for(int z=0;z<16;z++) h.setBlock(x,y,z,Blocks.STONE);
        carve(h,0,4,1,4,0,2);carve(h,2,2,2,5,3,3);carve(h,2,2,3,6,4,4);
        carve(h,1,3,3,6,5,7);carve(h,4,9,3,5,6,6);carve(h,10,10,2,5,6,6);
        carve(h,11,15,2,4,6,6);
        for(int x=12;x<=15;x++) h.setBlock(x,2,7,Blocks.IRON_ORE);
        h.setBlock(14,3,5,Blocks.IRON_ORE);h.setBlock(14,4,5,Blocks.SAND);
        carve(h,11,11,2,4,1,5);h.setBlock(11,1,4,Blocks.WATER);h.setBlock(11,2,0,Blocks.IRON_ORE);
        carve(h,6,6,3,4,7,9);h.setBlock(6,3,11,Blocks.IRON_ORE);
        BlockPos metal=new BlockPos(1,1,0),tools=new BlockPos(3,1,0);
        h.setBlock(metal,Blocks.CHEST);h.setBlock(tools,Blocks.CHEST);
        String policy=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"))+
            "\n-- Isolated controlled interpretation only; no live/model substitution.\n"+
            "decide=function(key,instructions,options) "+
            "if key:match('^chat_route:') then assert(options.task);on_decision(key,'task') "+
            "elseif key:match('^intent:') then assert(options.mine_ore);on_decision(key,'mine_ore',{name='',items={{item='raw_iron',count=4}}}) "+
            "elseif key:match('^homestead_plan:') then on_decision(key,options.wait and 'wait' or next(options)) end;return true end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(2,1,1),policy);
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.STONE_PICKAXE));
        var named=new ItemStack(Items.RAW_IRON,2);named.setHoverName(net.minecraft.network.chat.Component.literal("Preserve personal ore"));
        folk.getInventory().setItem(1,named);folk.getInventory().setItem(2,new ItemStack(Items.RAW_IRON,2));
        // Independent VANILLA collision rays, before any mining. Centre hits
        // the upper wall; the lower point hits the ore from a supported cell.
        Vec3 eye=h.absoluteVec(new Vec3(14.5,3.62,6.5));
        var center=h.getLevel().clip(new ClipContext(eye,h.absoluteVec(new Vec3(14.5,2.5,7.5)),ClipContext.Block.OUTLINE,ClipContext.Fluid.NONE,folk));
        var lower=h.getLevel().clip(new ClipContext(eye,h.absoluteVec(new Vec3(14.5,2.1,7.5)),ClipContext.Block.OUTLINE,ClipContext.Fluid.NONE,folk));
        h.assertTrue(center.getBlockPos().equals(h.absolutePos(new BlockPos(14,3,7))),"old centre ray did not hit the retained upper wall");
        h.assertTrue(lower.getBlockPos().equals(h.absolutePos(new BlockPos(14,2,7))),"lower ray did not independently hit the actual ore");
        var player=new ServerPlayer(h.getLevel().getServer(),h.getLevel(),new GameProfile(UUID.randomUUID(),"AimCheck"));
        player.server.getPlayerList().placeNewPlayer(new FolkConnection(),player);
        Vec3 entrance=h.absoluteVec(new Vec3(2.5,3,6.5));
        player.teleportTo(h.getLevel(),entrance.x,entrance.y,entrance.z,0,0);
        boolean[] reloaded={false},finished={false};int[] generation={0};long start=System.nanoTime();
        h.runAfterDelay(3,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"metals",metal)+WayfolkTests.chestRegistration(h,"tools",tools));
            player.server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),"tell "+name+
                " [Isolated mining aiming rehearsal] Mine four raw iron here and put the collected ore in shared storage.");
        });
        h.onEachTick(()->{
            if(finished[0]) return;
            h.assertTrue(folk.isAlive() && !folk.isInWater(),"mining entered an unsafe cell");
            String state=WayfolkTests.lua(name,"local r=memory.get('requests');return r and r[1] and r[1].status or 'pending'");
            if(state.equals("blocked")) h.fail("normal foot-level mining blocked: "+WayfolkTests.lua(name,"memory.get('requests')[1].error"));
            if(!reloaded[0] && "true".equals(WayfolkTests.lua(name,"local r=memory.get('requests');return r and r[1] and ((r[1].yield or {}).raw_iron or 0)>=1 and r[1].active==nil or false"))) {
                reloaded[0]=true;generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");
            }
            if(!state.equals("done")) return;
            for(int x=12;x<=15;x++) {h.assertBlockPresent(Blocks.AIR,new BlockPos(x,2,7));h.assertBlockPresent(Blocks.STONE,new BlockPos(x,3,7));}
            h.assertBlockPresent(Blocks.IRON_ORE,new BlockPos(14,3,5));h.assertBlockPresent(Blocks.SAND,new BlockPos(14,4,5));
            h.assertBlockPresent(Blocks.WATER,new BlockPos(11,1,4));h.assertBlockPresent(Blocks.IRON_ORE,new BlockPos(11,2,0));
            h.assertBlockPresent(Blocks.IRON_ORE,new BlockPos(6,3,11));
            h.assertTrue(reloaded[0] && ReloadCoordinator.generation()>generation[0] && ReloadCoordinator.status().get("phase").getAsString().equals("committed"),"mid-mining reload did not commit");
            h.assertTrue(WayfolkTests.stored(h,metal,Items.RAW_IRON)==4 && WayfolkTests.stored(h,metal,Items.IRON_INGOT)==0,"actual fresh ore was not stored exactly, or was smelted instead");
            int plain=0,custom=0;
            for(var item:folk.getInventory().items) if(item.is(Items.RAW_IRON)) {if(item.hasCustomHoverName()) custom+=item.getCount();else plain+=item.getCount();}
            h.assertTrue(plain==2 && custom==2,"starting plain/custom stock custody changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local rows=memory.get('requests');local r=rows[1];return #rows==1 and r.id==1 and r.item=='raw_iron' and r.count==4 and r.minedBlocks==4 and r.yield.raw_iron==4 and r.stored.raw_iron==4 and r.original.raw_iron==2 and r.recipient=='"+player.getUUID()+"' and r.actor=='"+player.getUUID()+"' and r.target.x=="+entrance.x+" and r.target.y=="+entrance.y+" and r.target.z=="+entrance.z+" and r.active==nil and memory.get('__transfer')==nil")),"ordinary private receipt/target/quantities/cleanup changed");
            h.assertTrue(folk.getInventory().getItem(0).is(Items.STONE_PICKAXE) && folk.getInventory().getItem(0).getDamageValue()>0,"survival tool was not actually used");
            org.slf4j.LoggerFactory.getLogger("WayfolkMiningAim").info("foot-level mining: vanillaCenterUpperWall=true, vanillaLowerOre=true, actualOreBroken=4, freshStored=4, upperWallIntact=true, startingPlain=2, startingNamed=2, reload=true, controlledPrivateDispatcher=true, elapsedMs={}",(System.nanoTime()-start)/1000000);
            finished[0]=true;player.server.getPlayerList().remove(player);WayfolkTests.despawn(h,name);h.succeed();
        });
    }
}
