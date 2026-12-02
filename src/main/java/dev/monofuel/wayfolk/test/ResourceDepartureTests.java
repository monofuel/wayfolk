package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** A goal starts inside a real protected house, without manual resource aiming. */
@GameTestHolder("wayfolk_resource_departure")
@PrefixGameTestTemplate(false)
public class ResourceDepartureTests {
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void privateCraftGoalLeavesThroughKnownDoorBeforeResourceDiscovery(GameTestHelper h) {
        DiamondCraftAcquisitionTests.run(h,true);
    }
}
