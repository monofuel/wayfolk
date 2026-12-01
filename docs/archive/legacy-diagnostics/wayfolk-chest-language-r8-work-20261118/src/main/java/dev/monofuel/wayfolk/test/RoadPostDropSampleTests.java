package dev.monofuel.wayfolk.test;

import java.util.ArrayList;
import java.util.Collection;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTestGenerator;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.TestFunction;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.SlabBlock;
import net.minecraft.world.level.block.state.properties.SlabType;
import net.minecraft.world.phys.AABB;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;

/**
 * Physics-only sample of where vanilla drops the old road torch post's items in
 * the wide_post geometry. No bot acts here: each sample breaks the torch, then
 * the fence 24 ticks later (the bot's observed order and spacing), and records
 * where the torch actually settles relative to the bot's observed standing spot.
 */
@GameTestHolder("wayfolk_post_eject")
public class RoadPostDropSampleTests {
    private static final int Tests=24;
    private static final int SamplesPerTest=10;
    private static final int FenceDelay=24;
    private static final int SettleLimit=100;
    private static final Vec3 Bot=new Vec3(6.4997308736578,0.5,6.438242176524882);

    @GameTestGenerator
    public static Collection<TestFunction> oldTorchDropSamples() {
        var tests=new ArrayList<TestFunction>();
        for(int i=0;i<Tests;i++) {
            int index=i;
            tests.add(new TestFunction("road_post_drop_sample","roadpostdropsample"+i,"wayfolk_post_eject:empty16",
                SamplesPerTest*(FenceDelay+SettleLimit+4)+200,0,true,h->sample(h,index)));
        }
        return tests;
    }

    private static void sample(GameTestHelper h,int index) {
        WayfolkTests.floor(h);
        var slab=Blocks.OAK_SLAB.defaultBlockState().setValue(SlabBlock.TYPE,SlabType.BOTTOM);
        for(int[] p:new int[][]{{4,5},{5,5},{6,5},{7,5},{7,6},{7,7},{4,6},{6,6}}) h.setBlock(p[0],0,p[1],slab);
        for(int x=4;x<=8;x++) h.setBlock(x,1,4,Blocks.BRICKS);
        h.setBlock(4,1,7,Blocks.BRICKS); h.setBlock(4,2,7,Blocks.BRICKS); h.setBlock(4,2,6,Blocks.WALL_TORCH);
        var origin=h.absolutePos(BlockPos.ZERO);
        var area=new AABB(origin.offset(-1,-1,-1),origin.offset(17,10,17));
        int[] phase={0},count={0},started={0};
        String[] launch={""};
        h.onEachTick(()->{
            var level=h.getLevel();
            if(phase[0]==0) {
                for(var item:level.getEntitiesOfClass(ItemEntity.class,area)) item.discard();
                BlockPos post=h.absolutePos(new BlockPos(5,1,6)),next=h.absolutePos(new BlockPos(5,1,7));
                level.setBlock(next,Blocks.OAK_FENCE.defaultBlockState(),3);
                level.setBlock(post,Blocks.OAK_FENCE.defaultBlockState(),3);
                level.setBlock(next,Block.updateFromNeighbourShapes(level.getBlockState(next),level,next),3);
                level.setBlock(post,Block.updateFromNeighbourShapes(level.getBlockState(post),level,post),3);
                h.setBlock(5,2,7,Blocks.TORCH); h.setBlock(5,2,6,Blocks.TORCH);
                level.destroyBlock(h.absolutePos(new BlockPos(5,2,6)),true);
                started[0]=(int)h.getTick(); phase[0]=1; launch[0]="";
                return;
            }
            int age=(int)h.getTick()-started[0];
            if(age<=3) for(var item:level.getEntitiesOfClass(ItemEntity.class,area,ItemEntity::isAlive)) if(item.getItem().is(Items.TORCH))
                launch[0]+=String.format("[age=%d pos=%.6f,%.6f,%.6f motion=%.6f,%.6f,%.6f]",item.getAge(),
                    h.relativeVec(item.position()).x,h.relativeVec(item.position()).y,h.relativeVec(item.position()).z,
                    item.getDeltaMovement().x,item.getDeltaMovement().y,item.getDeltaMovement().z);
            if(phase[0]==1 && age>=FenceDelay) {
                level.destroyBlock(h.absolutePos(new BlockPos(5,1,6)),true);
                phase[0]=2;
            }
            if(phase[0]!=2) return;
            ItemEntity torch=null;
            boolean moving=false;
            for(var item:level.getEntitiesOfClass(ItemEntity.class,area,ItemEntity::isAlive)) {
                if(item.getItem().is(Items.TORCH)) torch=item;
                if(!item.onGround() || item.getDeltaMovement().horizontalDistanceSqr()>1.0E-6) moving=true;
            }
            if(moving && age<FenceDelay+SettleLimit) return;
            String where="missing",kind="missing";
            if(torch!=null) {
                Vec3 at=h.relativeVec(torch.position());
                var reach=new AABB(Bot.x-0.3,Bot.y,Bot.z-0.3,Bot.x+0.3,Bot.y+1.8,Bot.z+0.3).inflate(1.0,0.5,1.0);
                double distance=Math.hypot(at.x-Bot.x,at.z-Bot.z);
                kind=reach.intersects(torch.getBoundingBox().move(-origin.getX(),-origin.getY(),-origin.getZ()))?"standing-reach":
                    distance<=4.0?"radius4":"beyond4";
                where=String.format("%.3f,%.3f,%.3f d=%.3f ground=%s",at.x,at.y,at.z,distance,torch.onGround());
            }
            org.slf4j.LoggerFactory.getLogger("WayfolkRoadPostDropSample").info("test={} sample={} torch={} class={} early={}",index,count[0],where,kind,launch[0]);
            count[0]++;
            phase[0]=0;
            if(count[0]>=SamplesPerTest) {
                for(var item:level.getEntitiesOfClass(ItemEntity.class,area)) item.discard();
                h.succeed();
            }
        });
    }
}
