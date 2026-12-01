package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.*;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.UUID;
import com.mojang.authlib.GameProfile;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.Difficulty;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Collected owned output is fixture custody, not newly produced/mined items. */
@GameTestHolder("wayfolk_owned_furnace")
@PrefixGameTestTemplate(false)
public class OwnedFurnaceTests {
    @GameTest(template="empty64x16",timeoutTicks=6000,batch="owned_output_ordinary")
    public static void collectedOutputDoesNotNeedAnUnrelatedWoodSurvey(GameTestHelper h) throws Exception { run(h,false); }
    @GameTest(template="empty64x16",timeoutTicks=6000,batch="owned_output_reload")
    public static void appliedOutputDepositResumesOnceAcrossNativeReload(GameTestHelper h) throws Exception { run(h,true); }
    private static void run(GameTestHelper h,boolean reload) throws Exception {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer)) throw new IllegalStateException("isolated world only");
        h.getLevel().getServer().setDifficulty(Difficulty.PEACEFUL,true);
        for(int x=0;x<64;x++) for(int z=0;z<16;z++) {
            h.setBlock(x,0,z,Blocks.STONE);
            for(int y=1;y<=8;y++) h.setBlock(x,y,z,Blocks.AIR);
        }
        for(int x=35;x<=45;x++) for(int z=3;z<=13;z++) for(int y=1;y<=6;y++)
            if(x==35||x==45||z==3||z==13||y==6) h.setBlock(x,y,z,Blocks.BEDROCK);
        BlockPos metal=new BlockPos(20,1,3),wood=new BlockPos(40,1,8),oven=new BlockPos(6,1,4);
        BlockPos stone=new BlockPos(3,1,6),food=new BlockPos(6,1,6),tools=new BlockPos(8,1,4);
        for(var p:new BlockPos[]{metal,wood,stone,food,tools}) h.setBlock(p,Blocks.CHEST);
        h.setBlock(oven,Blocks.FURNACE);
        ((ChestBlockEntity)h.getBlockEntity(wood)).setItem(0,new ItemStack(Items.OAK_LOG,64));
        BlockPos w=h.absolutePos(wood);
        String policy=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"))+"\n"+
            "local normalUpdate=update;function update() if memory.get('r86_ready') then normalUpdate() end end\n"+
            "decide=function() return true end\n"+
            "local realApproach=approachContainer;function approachContainer(x,y,z) local b=memory.get('metal_batch');"+
            "if x=="+w.getX()+" and y=="+w.getY()+" and z=="+w.getZ()+" and b and b.collected and b.collected>0 then memory.set('r86_unrelated_trip',true) end;return realApproach(x,y,z) end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(5,1,5),policy);
        var bot=Folks.get(name);
        var named=new ItemStack(Items.IRON_INGOT,3);named.setHoverName(Component.literal("Keep named ingots"));
        bot.getInventory().setItem(0,named);bot.getInventory().setItem(1,new ItemStack(Items.IRON_INGOT,11));
        bot.getInventory().setItem(2,new ItemStack(Items.STONE_PICKAXE));
        var server=h.getLevel().getServer();
        var visitor=new ServerPlayer(server,h.getLevel(),new GameProfile(UUID.randomUUID(),"OutputVisitor"));
        server.getPlayerList().placeNewPlayer(new FolkConnection(),visitor);
        Vec3 at=h.absoluteVec(new Vec3(4.5,1,5.5));visitor.teleportTo(h.getLevel(),at.x,at.y,at.z,0,0);
        BlockPos o=h.absolutePos(BlockPos.ZERO),f=h.absolutePos(oven);
        String setup=WayfolkTests.chestRegistration(h,"metals",metal)+WayfolkTests.chestRegistration(h,"wood",wood)+
            WayfolkTests.chestRegistration(h,"stone",stone)+WayfolkTests.chestRegistration(h,"food",food)+WayfolkTests.chestRegistration(h,"tools",tools)+
            "on_decision('intent','stay');memory.set('house',{wood='oak',x0="+o.getX()+",x1="+(o.getX()+10)+",z0="+o.getZ()+",z1="+(o.getZ()+10)+",floorY="+o.getY()+"});"+
            "memory.set('furnace',"+point(f)+");memory.set('metal_batch',{furnace="+point(f)+",input='raw_iron',output='iron_ingot',remaining=0,inputRemaining=0,fuelRemaining=0,collected=8});"+
            "local due=tick+100000;memory.set('requests',{{id=900,kind='craft',status='blocked',blockedAt=tick,retryAt=due,retryClockTick=due,retryClock=wallClock()+5000,recipient='00000000-0000-0000-0000-000000000043',outputs={{item='iron_pickaxe',count=1,delivered=0,ingredientReserve={iron_ingot=3}}}}});memory.set('r86_ready',true)";
        boolean[] configured={false},routed={false},interpreted={false},requested={false},finished={false};
        int before=ReloadCoordinator.generation();double[] walked={0};Vec3[] last={bot.position()};
        h.onEachTick(()->{
            if(finished[0]) return;
            walked[0]+=bot.position().distanceTo(last[0]);last[0]=bot.position();
            if(requested[0]&&!WayfolkTests.reloaded(h,bot,before)) return;
            if(WayfolkTests.lua(name,"tick").startsWith("error:")) return;
            if(!configured[0]) {
                h.assertTrue(!WayfolkTests.lua(name,setup).startsWith("error:"),"output setup failed");configured[0]=true;
                server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(),"tell "+name+" please maintain the shared base");return;
            }
            if(!routed[0]||!interpreted[0]) {
                String key=WayfolkTests.lua(name,"local p=memory.get('pending_chats') or {};return p[1] and p[1].key or ''");
                if(!key.startsWith("intent:")) return;
                if(!routed[0]) {WayfolkTests.lua(name,"on_decision('"+key.replace("intent:","chat_route:")+"','task')");routed[0]=true;}
                else {WayfolkTests.lua(name,"on_decision('"+key+"','maintain_base')");interpreted[0]=true;}return;
            }
            if(reload&&!requested[0]&&WayfolkTests.stored(h,metal,Items.IRON_INGOT)==8&&WayfolkTests.lua(name,"local t=memory.get('__transfer');return t and t.handler=='metal' and t.payload.operation=='store'").equals("true")) {
                requested[0]=true;ReloadCoordinator.request("native");return;
            }
            if(WayfolkTests.stored(h,metal,Items.IRON_INGOT)!=8||!WayfolkTests.lua(name,"memory.get('metal_batch')==nil and memory.get('__transfer')==nil").equals("true")) return;
            h.assertTrue(!reload||requested[0]&&ReloadCoordinator.generation()>before,"applied owned store reload was not observed");
            h.assertTrue(bot.onGround()&&walked[0]>8,"no actual grounded delivery walk");
            h.assertTrue(bot.getInventory().getItem(0).getCount()==3&&bot.getInventory().getItem(0).hasCustomHoverName(),"named ingots moved");
            h.assertTrue(bot.getInventory().getItem(1).is(Items.IRON_INGOT)&&bot.getInventory().getItem(1).getCount()==3,"other reserved ingots moved");
            h.assertTrue(WayfolkTests.count(name,Items.STONE_PICKAXE)==1&&WayfolkTests.stored(h,wood,Items.OAK_LOG)==64,"unrelated tool/wood changed");
            h.assertTrue(WayfolkTests.lua(name,"memory.get('r86_unrelated_trip')==nil and memory.get('upkeep_metrics').completed==1").equals("true"),"delivery needed unrelated wood survey or counted twice");
            h.assertTrue(WayfolkTests.lua(name,"local r=memory.get('requests')[1];return r.id==900 and r.status=='blocked' and r.recipient=='00000000-0000-0000-0000-000000000043' and r.outputs[1].delivered==0 and r.outputs[1].ingredientReserve.iron_ingot==3 and r.retryAt==r.retryClockTick and r.retryClock>wallClock()").equals("true"),"other request/reserve/deadline changed");
            for(int x=35;x<=45;x++) for(int z=3;z<=13;z++) for(int y=1;y<=6;y++)
                if(x==35||x==45||z==3||z==13||y==6) h.assertBlockPresent(Blocks.BEDROCK,new BlockPos(x,y,z));
            System.out.println("PASS owned collected output normal whisper/controlled maintain_base: stored8 once; plain3+named3/private reservation retained; wood64/bedrock/tool unchanged; grounded walk="+walked[0]+" reload="+reload+"; collected fixture custody, not new mining/smelting or main acceptance");
            finished[0]=true;server.getPlayerList().remove(visitor);WayfolkTests.despawn(h,name);h.succeed();
        });
    }
    private static String point(BlockPos p) {return "{x="+p.getX()+",y="+p.getY()+",z="+p.getZ()+"}";}
}
