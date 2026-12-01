package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.animal.Animal;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.FenceGateBlock;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Fixture-only entities test observations/gate behavior, not legitimate procurement. */
@GameTestHolder("wayfolk_pasture_interface")
@PrefixGameTestTemplate(false)
public class PastureInterfaceTests {
    private static <T extends Animal> T animal(GameTestHelper h,EntityType<T> type,int x,int z) {
        T value=type.create(h.getLevel());value.setNoAi(true);value.setNoGravity(true);
        Vec3 p=h.absoluteVec(new Vec3(x+0.5,1,z+0.5));value.moveTo(p.x,p.y,p.z);
        h.getLevel().addFreshEntity(value);return value;
    }

    @GameTest(template="empty16",timeoutTicks=600)
    public static void observationsStayBoundedAndGateChangesAreIdempotentAndSafe(GameTestHelper h) throws java.io.IOException {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer)) throw new IllegalStateException("owned isolated world required");
        WayfolkTests.floor(h);
        h.getLevel().getGameRules().getRule(net.minecraft.world.level.GameRules.RULE_DOMOBSPAWNING).set(false,h.getLevel().getServer());
        BlockPos gate=new BlockPos(8,1,8);
        h.setBlock(gate,Blocks.OAK_FENCE_GATE.defaultBlockState().setValue(FenceGateBlock.OPEN,true));
        BlockPos peer=new BlockPos(8,1,12);
        h.setBlock(peer,Blocks.OAK_FENCE_GATE.defaultBlockState().setValue(FenceGateBlock.OPEN,true));
        var wild=animal(h,EntityType.COW,3,3);
        var named=animal(h,EntityType.SHEEP,4,3);named.setCustomName(Component.literal("Player sheep stays put"));
        var baby=animal(h,EntityType.CHICKEN,3,4);baby.setBaby(true);
        var tethered=animal(h,EntityType.COW,4,4);
        var outside=animal(h,EntityType.COW,40,4);
        var occupant=animal(h,EntityType.COW,8,8);
        String name=WayfolkTests.spawn(h,new BlockPos(8,1,5),Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")));
        var folk=Folks.get(name);tethered.setLeashedTo(folk,true);
        var stock=new ItemStack(Items.OAK_PLANKS,2);stock.setHoverName(Component.literal("Keep these boards"));
        folk.getInventory().setItem(0,stock);folk.getInventory().selected=0;
        BlockPos g=h.absolutePos(gate);
        BlockPos p=h.absolutePos(peer);
        String code="tasks.cancel();survival.poll=function() end;update=function() tasks.step() end;"+
            "task('pasture-interface',function() local v=assert(inspectLivestock());assert(v.radius==24 and not v.truncated);local ids={};for _,a in ipairs(v.animals) do ids[a.uuid]=a end;"+
            "assert(ids['"+wild.getUUID()+"'].type=='cow' and not ids['"+wild.getUUID()+"'].named);"+
            "assert(ids['"+named.getUUID()+"'].named and ids['"+named.getUUID()+"'].customName==nil);"+
            "assert(ids['"+baby.getUUID()+"'].baby and ids['"+tethered.getUUID()+"'].leashed);assert(ids['"+outside.getUUID()+"']==nil);"+
            "local x,y,z="+g.getX()+","+g.getY()+","+g.getZ()+";local function aim() for _,d in ipairs({{.5,.5},{.1,.5},{.9,.5},{.5,.1},{.5,.9}}) do lookAt(x+d[1],y+.7,z+d[2]);coroutine.yield();if lookingAt(x,y,z) then return end end;error('gate not in actual sight') end;"+
            "aim();local r,why=interactBlock('setGate',x,y,z,{block='oak_fence_gate',open=false});assert(not r and why:find('occupied',1,true));memory.set('occupied_refused',true);"+
            "while not memory.get('fixture_opening_clear') do coroutine.yield() end;"+
            "aim();assert(interactBlock('setGate',x,y,z,{block='oak_fence_gate',open=false}).open==false);"+
            "aim();assert(interactBlock('setGate',x,y,z,{block='oak_fence_gate',open=false}).open==false);"+
            "aim();local blocked,reason=interactBlock('setGate',x,y,z,{block='oak_fence_gate',open=true,closedPeers={{x="+p.getX()+",y="+p.getY()+",z="+p.getZ()+",block='oak_fence_gate'}}});assert(not blocked and reason:find('other airlock barrier',1,true));memory.set('peer_refused',true);"+
            "while not memory.get('fixture_peer_closed') do coroutine.yield() end;"+
            "aim();assert(interactBlock('setGate',x,y,z,{block='oak_fence_gate',open=true,closedPeers={{x="+p.getX()+",y="+p.getY()+",z="+p.getZ()+",block='oak_fence_gate'}}}).open==true);"+
            "aim();assert(interactBlock('setGate',x,y,z,{block='oak_fence_gate',open=true}).open==true);"+
            "aim();assert(interactBlock('setGate',x,y,z,{block='oak_fence_gate',open=true}).open==true);"+
            "aim();local wrong,err=interactBlock('setGate',x,y,z,{block='spruce_fence_gate',open=false});assert(not wrong and err:find('changed',1,true));"+
            "aim();assert(interactBlock('setGate',x,y,z,{block='oak_fence_gate',open=false}).open==false);memory.set('interface_done',true) end)";
        h.runAfterDelay(3,()->WayfolkTests.lua(name,code));
        boolean[] cleared={false},peerClosed={false};
        h.onEachTick(()->{
            if(!cleared[0] && "true".equals(WayfolkTests.lua(name,"memory.get('occupied_refused') or false"))) {
                h.assertTrue(h.getBlockState(gate).getValue(FenceGateBlock.OPEN),"occupied gate was closed");
                h.assertTrue(occupant.isAlive() && occupant.getHealth()==occupant.getMaxHealth(),"occupied animal harmed");
                // Remove only this fresh negative fixture, never claim it was moved/captured.
                occupant.discard();cleared[0]=true;WayfolkTests.lua(name,"memory.set('fixture_opening_clear',true)");
            }
            if(!peerClosed[0] && "true".equals(WayfolkTests.lua(name,"memory.get('peer_refused') or false"))) {
                h.assertTrue(!h.getBlockState(gate).getValue(FenceGateBlock.OPEN),"gate opened despite its already changed open peer");
                h.setBlock(peer,Blocks.OAK_FENCE_GATE.defaultBlockState().setValue(FenceGateBlock.OPEN,false));
                peerClosed[0]=true;WayfolkTests.lua(name,"memory.set('fixture_peer_closed',true)");
            }
        });
        h.succeedWhen(()->{
            h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('interface_done') or false")),"gate/query contract not finished");
            h.assertTrue(!h.getBlockState(gate).getValue(FenceGateBlock.OPEN),"final actual gate not closed");
            h.assertTrue(peerClosed[0] && !h.getBlockState(peer).getValue(FenceGateBlock.OPEN),"actual changed-peer refusal not exercised");
            h.assertTrue(folk.getInventory().getItem(0).is(Items.OAK_PLANKS) && folk.getInventory().getItem(0).getCount()==2 && folk.getInventory().getItem(0).hasCustomHoverName(),"gate operation spent named boards");
            h.assertTrue(named.isAlive() && named.hasCustomName() && tethered.isLeashed() && baby.isBaby(),"livestock read mutated protected animals");
            org.slf4j.LoggerFactory.getLogger("WayfolkPastureInterface").info("actual bounded livestock flags/range; occupied gate refused; requested-state repeated close/open and changed-type refusal; named boards2 retained; fixture entities, no procurement claim");
            for(var entity:new Animal[]{wild,named,baby,tethered,outside,occupant}) entity.discard();
            WayfolkTests.despawn(h,name);
        });
    }
}
