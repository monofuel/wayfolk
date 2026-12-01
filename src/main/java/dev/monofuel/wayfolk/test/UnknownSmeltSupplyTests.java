package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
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
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Real private request with a known workshop and unknown storage registry. */
@GameTestHolder("wayfolk_smelt_unknown_sources")
@PrefixGameTestTemplate(false)
public class UnknownSmeltSupplyTests {
    @GameTest(template="empty64x16",timeoutTicks=1200)
    public static void missingStorageKnowledgeCannotBecomeCompletedZeroSupply(GameTestHelper h) throws Exception {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("isolated smelting fixture required");
        WayfolkTests.floor(h);
        BlockPos chest=new BlockPos(5,1,3),oven=new BlockPos(6,1,4);
        h.setBlock(chest,Blocks.CHEST);h.setBlock(oven,Blocks.FURNACE);
        ((ChestBlockEntity)h.getBlockEntity(chest)).setItem(0,new ItemStack(Items.RAW_IRON,8));
        String script=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"))+
            "\nlocal normalUpdate=update;function update() if memory.get('fixture_ready') then normalUpdate() end end\n"+
            "decide=function() return true end\nlocal normalSay=say;function say(text) memory.set('fixture_reply',text);normalSay(text) end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(5,1,5),script);
        Folks.get(name).getInventory().setItem(0,new ItemStack(Items.RAW_IRON,4));
        Folks.get(name).getInventory().setItem(1,new ItemStack(Items.COAL));
        var owner=new ServerPlayer(h.getLevel().getServer(),h.getLevel(),new GameProfile(UUID.randomUUID(),"UnknownSmelt"));
        owner.server.getPlayerList().placeNewPlayer(new FolkConnection(),owner);
        Vec3 at=h.absoluteVec(new Vec3(3.5,1,5.5));owner.teleportTo(h.getLevel(),at.x,at.y,at.z,0,0);
        BlockPos f=h.absolutePos(oven);
        String setup="on_decision('intent','stay');memory.set('house',{wood='oak'});memory.set('furnace',{x="+f.getX()+",y="+f.getY()+",z="+f.getZ()+"});"+
            "memory.set('storage',{});memory.set('shared_storage',nil);memory.set('request_sequence',0);local due=tick+100000;"+
            "memory.set('requests',{{id=900,kind='mine_ore',status='blocked',blockedAt=tick,retryAt=due,retryClockTick=due,retryClock=wallClock()+5000,"+
            "recipient='00000000-0000-0000-0000-000000000043',sender='Bob',item='raw_iron',family='iron',count=4,minedBlocks=4,yield={raw_iron=4},stored={},original={}}});memory.set('fixture_ready',true)";
        boolean[] configured={false},routed={false},interpreted={false},finished={false};
        h.onEachTick(()->{
            if(finished[0]) return;
            if(WayfolkTests.lua(name,"tick").startsWith("error:")) return;
            if(!configured[0]) {
                h.assertTrue(!WayfolkTests.lua(name,setup).startsWith("error:"),"workshop setup failed");configured[0]=true;
                owner.server.getCommands().performPrefixedCommand(owner.createCommandSourceStack(),"tell "+name+" please smelt the iron");return;
            }
            String key=WayfolkTests.lua(name,"local p=memory.get('pending_chats') or {};return p[1] and p[1].key or ''");
            if(!routed[0]) {if(!key.startsWith("intent:")) return;WayfolkTests.lua(name,"on_decision('"+key.replace("intent:","chat_route:")+"','task')");routed[0]=true;return;}
            if(!interpreted[0]) {if(!key.startsWith("intent:")) return;WayfolkTests.lua(name,"on_decision('"+key+"','smelt_iron')");interpreted[0]=true;return;}
            String state=WayfolkTests.lua(name,"for _,r in ipairs(memory.get('requests') or {}) do if r.id==1 then return r.status end end;return 'pending'");
            if(state.equals("done")) h.fail("unknown storage was falsely completed as zero supplies");
            if(!state.equals("blocked") || !WayfolkTests.lua(name,"tasks.current()==nil").equals("true")) return;
            h.assertTrue(WayfolkTests.count(name,Items.RAW_IRON)==4 && WayfolkTests.count(name,Items.COAL)==1,"other request stock or fuel moved");
            h.assertTrue(WayfolkTests.stored(h,chest,Items.RAW_IRON)==8,"unregistered chest was used as an authorized source");
            h.assertTrue(WayfolkTests.stored(h,oven,Items.RAW_IRON)==0 && WayfolkTests.stored(h,oven,Items.COAL)==0 && WayfolkTests.stored(h,oven,Items.IRON_INGOT)==0,"work began from unknown supplies");
            h.assertTrue(WayfolkTests.lua(name,"local a,r;for _,q in ipairs(memory.get('requests')) do if q.id==900 then a=q elseif q.id==1 then r=q end end;return r and r.kind=='smelt_iron' and r.recipient=='"+owner.getUUID()+"' and (r.delivered or 0)==0 and a.status=='blocked' and a.yield.raw_iron==4 and (a.stored.raw_iron or 0)==0 and a.retryClockTick==a.retryAt and a.retryClock>wallClock() and memory.get('fixture_reply'):find('usable shared storage',1,true)~=nil and memory.get('metal_batch')==nil and memory.get('__transfer')==nil").equals("true"),"private blocker or other-receipt custody changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkUnknownSmelt").info("PASS real unknown-storage request: blocked0 with practical private reason; unregistered raw8/other reservedraw4/fuel1/furnace unchanged, no false completion");
            finished[0]=true;owner.server.getPlayerList().remove(owner);WayfolkTests.despawn(h,name);h.succeed();
        });
    }
}
