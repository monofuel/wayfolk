package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Replays a measured vanilla ejection of the old torch away from the working bot. */
@GameTestHolder("wayfolk_post_eject")
@PrefixGameTestTemplate(false)
public class RoadPostEjectTests {
    @GameTest(template="empty16",timeoutTicks=12000,batch="road_post_eject")
    public static void oldTorchEjectedPastBotRadiusMustBeRecovered(GameTestHelper h) {
        // The torch pops inside the old fence's 1.5-high collision box and
        // ItemEntity.moveTowardsClosestSpace pushes it west at up to 0.3/tick.
        // RoadPostDropSampleTests measured this age-2 state, already clear of
        // the fence, in the same geometry; it settled at (1.57,1.0,6.11), 4.94
        // blocks from the bot's standing spot. About one in ten samples land
        // beyond four blocks.
        RoadPostLedgerTests.observeExistingRelocation(h,new Vec3(4.722473,2.585903,6.458976),
            new Vec3(-0.283003,0.076048,-0.031245),"measured-west-ejection");
    }
}
