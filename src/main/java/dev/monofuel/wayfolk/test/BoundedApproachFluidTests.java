package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Owned isolated scenario: external fluid must not invalidate the dry-path fixture. */
@GameTestHolder("wayfolk_nav_fluid")
@PrefixGameTestTemplate(false)
public final class BoundedApproachFluidTests {
    @GameTest(template="empty16",timeoutTicks=3000,batch="bounded_approach_fluid")
    public static void externalLavaStaysOutsideTheBoundedApproachArena(GameTestHelper h) {
        for(int x=17;x<=68;x++) {
            for(int z=16;z<=18;z++) {
                h.setBlock(x,0,z,Blocks.STONE);
                for(int y=1;y<=8;y++) h.setBlock(x,y,z,Blocks.AIR);
            }
            h.setBlock(x,1,18,Blocks.LAVA);
            h.setBlock(x,9,11,Blocks.AIR);
            h.setBlock(x,10,11,Blocks.LAVA);
        }
        h.onEachTick(()->{
            if(h.getBlockState(new net.minecraft.core.BlockPos(34,8,11)).getFluidState()
                    .is(net.minecraft.tags.FluidTags.LAVA)) h.fail("external lava entered the dry arena through its roof");
            if(h.getBlockState(new net.minecraft.core.BlockPos(34,1,15)).getFluidState()
                    .is(net.minecraft.tags.FluidTags.LAVA)) h.fail("external lava entered the dry arena through its side");
        });
        WayfolkTests.ordinaryComeUsesMultipleBoundedMinecraftPaths(h);
    }
}
