package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Controlled vanilla-range drop trajectories in the owned isolated fixture. */
@GameTestHolder("wayfolk_ledge")
@PrefixGameTestTemplate(false)
public class RoadPostLedgeTests {
    @GameTest(template="empty16",timeoutTicks=12000,batch="road_post_ledge")
    public static void oldTorchOnAdjacentLedgeMustBeRecovered(GameTestHelper h) {
        RoadPostLedgerTests.observeExistingRelocation(h,true);
    }

    @GameTest(template="empty16",timeoutTicks=12000,batch="road_post_eject")
    public static void oldTorchEjectedPastBotRadiusMustBeRecovered(GameTestHelper h) {
        // The torch pops inside the old fence's 1.5-high collision box and
        // ItemEntity.moveTowardsClosestSpace pushes it west at up to 0.3/tick.
        // This is a measured age-2 vanilla state in the same geometry, already
        // clear of the fence; it settles about 4.9 blocks from the working bot.
        RoadPostLedgerTests.observeExistingRelocation(h,new Vec3(4.722473,2.585903,6.458976),
            new Vec3(-0.283003,0.076048,-0.031245),"measured-west-ejection");
    }
}
