package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.*;
import java.util.ArrayList;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.*;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.item.*;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.*;

/** Extra read-only review counterexample, owned disposable world only. */
@GameTestHolder("wayfolk_new_owner_contrast")
@PrefixGameTestTemplate(false)
public class WoodGroundContrastTests {
    @GameTest(template="empty64",timeoutTicks=2000,batch="old_ground_wood")
    public static void storedTotalSeparatesPhysicalNewTrunkFromOldGround(GameTestHelper h) {
        int before=ReloadCoordinator.generation();
        var priorBots=new java.util.HashSet<>(Folks.names());
        var priorPlayers=new java.util.HashSet<>(h.getLevel().getServer().getPlayerList().getPlayers());
        NewOwnerWoodTests.run(h,3); // unchanged real dispatcher, carried3plain+2named, stop/resume/reload
        var ownedBots=new ArrayList<>(Folks.names());ownedBots.removeAll(priorBots);
        var ownedPlayers=new ArrayList<>(h.getLevel().getServer().getPlayerList().getPlayers());ownedPlayers.removeAll(priorPlayers);
        var at=Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(12,1,3)));
        var old=new ItemEntity(h.getLevel(),at.x+0.6,at.y+0.1,at.z,new ItemStack(Items.OAK_LOG,3));
        old.setDeltaMovement(Vec3.ZERO);old.setNoPickUpDelay();h.getLevel().addFreshEntity(old);
        boolean[] stopped={false},sawPause={false};long[] stopAt={0};
        h.onEachTick(()->{
            String second=null;
            for(String name:new ArrayList<>(Folks.names())) {
                if("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests') or {};return #r==1 and r[1].kind=='wood'"))) {second=name;break;}
            }
            if(second==null) return;
            if("stay".equals(WayfolkTests.lua(second,"memory.get('mode')"))) sawPause[0]=true;
            if(!"done".equals(WayfolkTests.lua(second,"memory.get('requests')[1].status"))) return;
            h.assertTrue(WayfolkTests.stored(h,new BlockPos(3,1,7),Items.OAK_LOG)==7,"expected exact stored total4new+3old ground, not a NEW-yield assertion");
            h.assertTrue(WayfolkTests.count(second,Items.OAK_LOG)==5,"original3plain+2named carried logs changed");
            var inv=Folks.get(second).getInventory();int plain=0,named=0;
            for(int i=0;i<inv.getContainerSize();i++) if(inv.getItem(i).is(Items.OAK_LOG)) {
                if(inv.getItem(i).hasCustomHoverName()) named+=inv.getItem(i).getCount();else plain+=inv.getItem(i).getCount();
            }
            h.assertTrue(plain==3 && named==2,"original plain/custom custody changed");
            for(int y=1;y<=4;y++) h.assertTrue(!h.getBlockState(new BlockPos(12,y,3)).is(Blocks.OAK_LOG),"original real trunk was not actually harvested");
            h.assertTrue(h.getBlockState(new BlockPos(12,1,3)).is(Blocks.OAK_SAPLING),"real stump was not replanted");
            h.assertTrue(!old.isAlive(),"old ground stock was not actually picked up");
            h.assertTrue(WayfolkTests.stored(h,new BlockPos(3,1,7),Items.OAK_SAPLING)+WayfolkTests.count(second,Items.OAK_SAPLING)+1==8,"saplings lost/duplicated");
            h.assertTrue(WayfolkTests.stored(h,new BlockPos(8,1,12),Items.DIAMOND)==3 && WayfolkTests.stored(h,new BlockPos(11,1,6),Items.DIAMOND)==2,"personal containers changed");
            h.assertTrue(WayfolkTests.count(second,Items.IRON_AXE)==1,"working shared axe lost");
            var toolBox=(net.minecraft.world.Container)h.getBlockEntity(new BlockPos(5,1,7));
            h.assertTrue(toolBox.getItem(1).hasCustomHoverName() && toolBox.getItem(1).is(Items.DIAMOND_AXE),"custom shared-chest tool changed");
            h.assertTrue(sawPause[0] && ReloadCoordinator.generation()>before,"normal owner pause/resume and reload were not exercised");
            h.assertTrue("true".equals(WayfolkTests.lua(second,"local r=memory.get('requests')[1];return r.delivered==7 and r.wood.yield.oak_log==7 and r.wood.stored.oak_log==7 and memory.get('__transfer')==nil")),"exact collected/delivery receipt mismatch");
            if(!stopped[0]) {
                String actor=WayfolkTests.lua(second,"memory.get('requests')[1].actor");
                var owner=h.getLevel().getServer().getPlayerList().getPlayer(UUID.fromString(actor));
                h.assertTrue(owner!=null,"fixture owner missing");
                h.assertTrue("true".equals(WayfolkTests.lua(second,"local s=memory.get('fixture_speech') or '';return s:find('I stored 7 logs',1,true)~=nil and not s:find('harvested 7',1,true)")),"stored-total completion missing or claimed unproved new harvest");
                WayfolkTests.lua(second,"decide=function(key) if key:match('^chat_route:') then on_decision(key,'task') elseif key:match('^intent:') then on_decision(key,'stay',{items={},name=''}) end return true end");
                ReloadCoordinator.chat(owner.getId(),owner.getGameProfile().getName(),second+" stop and wait here",owner.getUUID().toString());
                stopped[0]=true;stopAt[0]=h.getTick();return;
            }
            if(h.getTick()-stopAt[0]<5) return;
            h.assertTrue("stay".equals(WayfolkTests.lua(second,"memory.get('mode')")),"final owner stop failed");
            org.slf4j.LoggerFactory.getLogger("WoodGroundContrast").info("CONTRAST PASS actual trunk4 + pre-existing ground3 = stored7; carried original3plain+2named preserved; root/saplings/personal containers/stop+reload conserved. work.yield7 is COLLECTED, not7NEW harvest.");
            for(var player:ownedPlayers) {
                if(!(player instanceof FolkPlayer)) h.getLevel().getServer().getPlayerList().remove(player);
            }
            for(String name:ownedBots) WayfolkTests.despawn(h,name);
            h.succeed();
        });
    }
}
