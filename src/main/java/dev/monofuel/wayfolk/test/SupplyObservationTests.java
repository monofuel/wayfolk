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
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Normal whisper/controlled interpretation, real upkeep/source walk/furnace/custody. */
@GameTestHolder("wayfolk_supply_observation")
@PrefixGameTestTemplate(false)
public class SupplyObservationTests {
    @GameTest(template="empty64x16",timeoutTicks=9000)
    public static void upkeepUsesObservedDistantInputAndStoresOneOwnedBatch(GameTestHelper h) throws Exception {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("isolated world only");
        h.getLevel().getServer().setDifficulty(Difficulty.PEACEFUL,true);
        for(int x=-2;x<64;x++) for(int z=0;z<16;z++) {
            h.setBlock(x,0,z,Blocks.STONE);
            // The terrain above an arena can drain onto the long approach.
            // Keep the disposable workshop dry without shortening the route.
            for(int y=1;y<=4;y++) {
                boolean edge=x==-2||x==63||z==0||z==15||y==4;
                h.setBlock(x,y,z,edge?Blocks.GLASS:Blocks.AIR);
            }
        }
        BlockPos near=new BlockPos(5,1,3),far=new BlockPos(44,1,8),oven=new BlockPos(6,1,4);
        BlockPos wood=new BlockPos(3,1,3),stone=new BlockPos(3,1,6),food=new BlockPos(6,1,6),tools=new BlockPos(8,1,4);
        for(var p:new BlockPos[]{near,far,wood,stone,food,tools}) h.setBlock(p,Blocks.CHEST);
        h.setBlock(oven,Blocks.FURNACE);
        chest(h,near).setItem(0,new ItemStack(Items.COAL,8));
        chest(h,far).setItem(0,named(Items.RAW_IRON,3,"Keep shared named ore"));
        chest(h,far).setItem(1,new ItemStack(Items.RAW_IRON,8));
        chest(h,wood).setItem(0,new ItemStack(Items.OAK_LOG,64));
        chest(h,wood).setItem(1,new ItemStack(Items.OAK_PLANKS,32));
        chest(h,stone).setItem(0,new ItemStack(Items.COBBLESTONE,8));
        chest(h,stone).setItem(1,new ItemStack(Items.TORCH,32));
        chest(h,food).setItem(0,new ItemStack(Items.WHEAT_SEEDS,8));
        BlockPos remote=h.absolutePos(far);
        String policy=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"))+"\n"+
            """
            local normalUpdate, pending = update, nil
            agentTurn=function(key,_,_,actions)
              assert(actions.maintain_base)
              pending=key
              return true
            end
            function update()
              if not memory.get('r85_ready') then return end
              if pending then
                local key=pending
                pending=nil
                on_agent_action(key,'maintain_base',{name='',items={}})
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            """+
            "decide=function() error('upkeep must not request model inference') end\n"+
            "local realSmelt=smeltSuppliedMetals;function smeltSuppliedMetals(...) if not memory.get('r85_offered') then "+
            "memory.set('r85_offered',true);memory.set('r85_start_x',me.x) end;return realSmelt(...) end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(5,1,5),policy);
        var bot=Folks.get(name);
        bot.getInventory().setItem(0,named(Items.RAW_IRON,2,"Keep personal ore"));
        bot.getInventory().setItem(1,new ItemStack(Items.RAW_IRON,4));
        bot.getInventory().setItem(2,named(Items.IRON_INGOT,3,"Keep personal ingots"));
        bot.getInventory().setItem(3,new ItemStack(Items.IRON_INGOT,3));
        bot.getInventory().setItem(4,new ItemStack(Items.STONE_PICKAXE));
        var server=h.getLevel().getServer();
        var visitor=new ServerPlayer(server,h.getLevel(),new GameProfile(UUID.randomUUID(),"SupplyVisitor"));
        server.getPlayerList().placeNewPlayer(new FolkConnection(),visitor);
        Vec3 at=h.absoluteVec(new Vec3(4.5,1,5.5));visitor.teleportTo(h.getLevel(),at.x,at.y,at.z,0,0);
        BlockPos o=h.absolutePos(BlockPos.ZERO),f=h.absolutePos(oven);
        String setup=WayfolkTests.legacyChestHint(h,"metals",near)+
            WayfolkTests.legacyChestHint(h,"wood",wood)+WayfolkTests.legacyChestHint(h,"stone",stone)+
            WayfolkTests.legacyChestHint(h,"food",food)+WayfolkTests.legacyChestHint(h,"tools",tools)+
            "memory.set('house',{wood='oak',x0="+o.getX()+",x1="+(o.getX()+10)+",z0="+o.getZ()+",z1="+(o.getZ()+10)+",floorY="+o.getY()+"});"+
            "memory.set('furnace',"+point(f)+");local due=tick+100000;local wall=wallClock()+5000;"+
            "memory.set('requests',{{id=900,kind='mine_ore',status='blocked',blockedAt=tick,retryAt=due,retryClockTick=due,retryClock=wall,recipient='00000000-0000-0000-0000-000000000043',item='raw_iron',count=4,yield={raw_iron=4},stored={},original={}},"+
            "{id=901,kind='craft',status='blocked',blockedAt=tick,retryAt=due,retryClockTick=due,retryClock=wall,recipient='00000000-0000-0000-0000-000000000043',outputs={{item='iron_pickaxe',count=1,delivered=0,ingredientReserve={iron_ingot=3}}}}});memory.set('r85_ready',true)";
        boolean[] configured={false},requested={false},finished={false};
        int before=ReloadCoordinator.generation();
        double[] walked={0},maxX={bot.getX()};Vec3[] last={bot.position()};
        h.onEachTick(()->{
            if(finished[0]) return;
            walked[0]+=bot.position().distanceTo(last[0]);last[0]=bot.position();maxX[0]=Math.max(maxX[0],bot.getX());
            if(requested[0]&&!WayfolkTests.reloaded(h,bot,before)) return;
            if(WayfolkTests.lua(name,"tick").startsWith("error:")) return;
            if(!configured[0]) {
                h.assertTrue(h.getLevel().hasChunkAt(remote),"fixture ordinary ore chest is not loaded");
                h.assertTrue(!WayfolkTests.lua(name,setup).startsWith("error:"),"supply setup failed");
                configured[0]=true;server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(),"tell "+name+" please maintain the shared base");return;
            }
            if(h.getTick()>280 && "false".equals(WayfolkTests.lua(name,"return not not memory.get('r85_offered')")))
                h.fail("upkeep did not schedule smelting despite eight ordinary loaded ore in the unlabeled chest");
            if(!requested[0]&&WayfolkTests.stored(h,oven,Items.RAW_IRON)>0&&
                WayfolkTests.lua(name,"memory.get('metal_batch')~=nil").equals("true")) {
                requested[0]=true;ReloadCoordinator.request("native");return;
            }
            if(WayfolkTests.stored(h,near,Items.IRON_INGOT)!=8) return;
            if(!WayfolkTests.lua(name,"memory.get('last_chore')=='smelt_metals' and memory.get('metal_batch')==nil and memory.get('__transfer')==nil").equals("true")) return;
            h.assertTrue(requested[0]&&ReloadCoordinator.generation()>before,"owned batch did not resume across reload");
            h.assertTrue(WayfolkTests.lua(name,"return memory.get('r85_offered')==true and #((memory.get('storage') or {}).metals or {})==1").equals("true"),
                "unlabeled ore needed a storage registration");
            double startX=h.absoluteVec(new Vec3(5.5,1,5.5)).x;
            h.assertTrue(Math.abs(Double.parseDouble(WayfolkTests.lua(name,"memory.get('r85_start_x')"))-startX)<1,
                "planning walked to count ore before starting the real smelting chore");
            h.assertTrue(bot.onGround()&&walked[0]>60&&maxX[0]>=remote.getX()-6,"no actual source walk and return");
            h.assertTrue(WayfolkTests.stored(h,far,Items.RAW_IRON)==3&&chest(h,far).getItem(0).hasCustomHoverName(),"shared named ore changed or plain input not consumed");
            h.assertTrue(plain(name,Items.RAW_IRON)==4&&custom(name,Items.RAW_IRON)==2,"reserved or named carried ore consumed");
            h.assertTrue(plain(name,Items.IRON_INGOT)==3&&custom(name,Items.IRON_INGOT)==3,"reserved or named carried ingots moved");
            h.assertTrue(WayfolkTests.stored(h,oven,Items.RAW_IRON)==0&&WayfolkTests.stored(h,oven,Items.IRON_INGOT)==0,"furnace not settled");
            h.assertTrue(WayfolkTests.stored(h,near,Items.COAL)==7,"expected exactly one ordinary coal consumed");
            h.assertTrue(WayfolkTests.stored(h,wood,Items.OAK_LOG)==64&&WayfolkTests.stored(h,wood,Items.OAK_PLANKS)==32,"unrelated wood consumed");
            h.assertTrue(WayfolkTests.lua(name,"local a,b=memory.get('requests')[1],memory.get('requests')[2];return a.id==900 and a.status=='blocked' and a.recipient=='00000000-0000-0000-0000-000000000043' and a.yield.raw_iron==4 and (a.stored.raw_iron or 0)==0 and a.retryAt==a.retryClockTick and a.retryClock>wallClock() and b.id==901 and b.status=='blocked' and b.outputs[1].delivered==0 and b.outputs[1].ingredientReserve.iron_ingot==3").equals("true"),"other receipt/deadline changed");
            System.out.println("PASS normal whisper/controlled maintain_base -> observed distant chest -> actual raw8 smelted/stored8; grounded walk="+walked[0]+"; owned batch native reload; reserved raw4/ingot3 and named raw2/ingot3/sharedraw3 intact; no new mined credit/main-world acceptance");
            finished[0]=true;server.getPlayerList().remove(visitor);WayfolkTests.despawn(h,name);h.succeed();
        });
    }
    private static ChestBlockEntity chest(GameTestHelper h,BlockPos p) {return (ChestBlockEntity)h.getBlockEntity(p);}
    private static String point(BlockPos p) {return "{x="+p.getX()+",y="+p.getY()+",z="+p.getZ()+"}";}
    private static ItemStack named(Item i,int n,String text) {var s=new ItemStack(i,n);s.setHoverName(Component.literal(text));return s;}
    private static int plain(String n,Item i) {int c=0;for(var s:Folks.get(n).getInventory().items) if(s.is(i)&&!s.hasTag()) c+=s.getCount();return c;}
    private static int custom(String n,Item i) {int c=0;for(var s:Folks.get(n).getInventory().items) if(s.is(i)&&s.hasCustomHoverName()) c+=s.getCount();return c;}
}
