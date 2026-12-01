package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.DevLog;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import java.util.HashSet;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.AABB;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Opt-in observation of the existing conservation fixture; no changed supplies or assertions. */
@GameTestHolder("wayfolk_materials")
@PrefixGameTestTemplate(false)
public class RoadPostLedgerTests {
    private static final int TraceLimit=400;
    private static final int TraceQuietTicks=60;

    @GameTest(template="empty16",timeoutTicks=12000,batch="road_post_ledger")
    public static void existingRelocationConservesItsOriginalMaterials(GameTestHelper h) {
        observeExistingRelocation(h,false);
    }

    static void observeExistingRelocation(GameTestHelper h,boolean ledgeLaunch) {
        // Ledge: a possible vanilla launch towards the adjacent two-high brick.
        // Block.popResource offsets are +/-0.25 around center, minus half item
        // height in Y; ItemEntity horizontal velocity is in [-0.1,0.1).
        if(ledgeLaunch) observeExistingRelocation(h,new Vec3(5.5,2.6249,6.5),new Vec3(-0.095,0.2,0.095),"ledge");
        else observeExistingRelocation(h,null,null,"");
    }

    static void observeExistingRelocation(GameTestHelper h,Vec3 launchAt,Vec3 launchMotion,String launchKind) {
        boolean controlledLaunch=launchAt!=null;
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("ledger rehearsal requires its isolated GameTest server");
        var before=new HashSet<>(Folks.names());
        WayfolkTests.widenRoadAndRelocateOwnedLightAcrossReload(h);
        var created=new HashSet<>(Folks.names()); created.removeAll(before);
        if(created.size()!=1) throw new IllegalStateException("expected the existing fixture's one owned bot");
        String name=created.iterator().next();
        var folk=Folks.get(name);
        var origin=h.absolutePos(BlockPos.ZERO);
        var area=new AABB(origin.offset(-8,-4,-8),origin.offset(24,10,24));
        String[] previous={null}; long[] cursor={0}; boolean[] done={false},launchSet={false};
        int[] traced={0},quiet={0};
        h.onEachTick(()->{
            // Passive bounded trajectory trace from the old torch's removal:
            // actual item/bot motion and what the bot's Lua snapshot sees.
            if(traced[0]<TraceLimit && quiet[0]<TraceQuietTicks && h.getBlockState(new BlockPos(5,2,6)).isAir()) {
                var items=h.getLevel().getEntitiesOfClass(ItemEntity.class,area,
                    e->e.isAlive() && (e.getItem().is(Items.TORCH)||e.getItem().is(Items.OAK_FENCE)));
                quiet[0]=items.isEmpty()?quiet[0]+1:0;
                StringBuilder trace=new StringBuilder();
                for(var item:items) trace.append(item.getItem().getItem()).append(" pos=").append(h.relativeVec(item.position()))
                    .append(" motion=").append(item.getDeltaMovement()).append(" ground=").append(item.onGround())
                    .append(" delay=").append(item.hasPickUpDelay()).append(" age=").append(item.getAge()).append(';');
                String seen;
                try { seen=WayfolkTests.lua(name,"local s={} for _,d in ipairs(drops) do if d.item=='torch' or d.item=='oak_fence' then "+
                    "s[#s+1]=d.item..'@'..string.format('%.2f,%.2f,%.2f',d.x,d.y,d.z) end end return table.concat(s,' ')"); }
                catch(RuntimeException e) { seen="unavailable: "+e.getMessage(); }
                org.slf4j.LoggerFactory.getLogger("WayfolkRoadPostTrace").info(
                    "fixture={} tick={} gen={} bot={} botGround={} torches={} fences={} items={} luaDrops={}",
                    name,h.getTick(),ReloadCoordinator.generation(),h.relativeVec(folk.position()),folk.onGround(),
                    WayfolkTests.count(name,Items.TORCH),WayfolkTests.count(name,Items.OAK_FENCE),trace,seen);
                traced[0]++;
            }
            for(var entry:DevLog.since(cursor[0])) {
                cursor[0]=Math.max(cursor[0],entry.seq());
                if(entry.line().equals("lua: "+name+": task done: widen")) done[0]=true;
            }
            var drops=h.getLevel().getEntitiesOfClass(ItemEntity.class,area,ItemEntity::isAlive);
            if(controlledLaunch && !launchSet[0] && h.getBlockState(new BlockPos(5,2,6)).isAir()) {
                for(var item:drops) if(item.getItem().is(Items.TORCH)) {
                    if(item.getItem().getCount()!=1) throw new IllegalStateException("expected the one naturally mined torch");
                    // Owned isolated RNG fixture only: reuse the actual mined
                    // item/count and choose one possible vanilla trajectory.
                    // No actor movement, extra items or altered assertions.
                    item.setPos(origin.getX()+launchAt.x,origin.getY()+launchAt.y,origin.getZ()+launchAt.z);
                    item.setDeltaMovement(launchMotion);
                    launchSet[0]=true;
                    org.slf4j.LoggerFactory.getLogger("WayfolkRoadPostLedger").info(
                        "controlled vanilla-range old-torch {} launch fixture={} tick={} item={} position={} motion={}",
                        launchKind,name,h.getTick(),item.getUUID(),item.position(),item.getDeltaMovement());
                    break;
                }
            }
            int torchDrops=0,fenceDrops=0;
            StringBuilder dropNbt=new StringBuilder();
            for(var item:drops) {
                if(item.getItem().is(Items.TORCH)) torchDrops+=item.getItem().getCount();
                if(item.getItem().is(Items.OAK_FENCE)) fenceDrops+=item.getItem().getCount();
                var nbt=new CompoundTag(); item.saveWithoutId(nbt); dropNbt.append(nbt).append(';');
            }
            StringBuilder lights=new StringBuilder();
            for(int x=2;x<=8;x++) for(int z=3;z<=9;z++) for(int y=1;y<=3;y++) {
                var state=h.getBlockState(new BlockPos(x,y,z));
                if(state.is(Blocks.TORCH)||state.is(Blocks.WALL_TORCH)||state.is(Blocks.OAK_FENCE))
                    lights.append(x).append(',').append(y).append(',').append(z).append('=').append(state).append(';');
            }
            int torches=WayfolkTests.count(name,Items.TORCH),fences=WayfolkTests.count(name,Items.OAK_FENCE);
            String state=torches+"|"+fences+"|"+torchDrops+"|"+fenceDrops+"|"+drops.size()+"|"+lights+"|"+ReloadCoordinator.generation()+"|"+done[0];
            if(!state.equals(previous[0])) {
                previous[0]=state;
                var inventory=new CompoundTag(); folk.saveWithoutId(inventory);
                org.slf4j.LoggerFactory.getLogger("WayfolkRoadPostLedger").info(
                    "fixture={} tick={} gen={} done={} position={} inventory={} torchDrops={} fenceDrops={} allDropCount={} drops={} lights={}",
                    name,h.getTick(),ReloadCoordinator.generation(),done[0],h.relativeVec(folk.position()),
                    inventory.getList("Inventory",10),torchDrops,fenceDrops,drops.size(),dropNbt,lights);
            }
        });
    }
}
