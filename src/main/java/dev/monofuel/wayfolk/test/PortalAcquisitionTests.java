package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_portal_acquisition")
@PrefixGameTestTemplate(false)
public class PortalAcquisitionTests {
    @GameTest(template="empty16",timeoutTicks=18000)
    public static void samePortalGoalAcquiresItsObsidianThenBuildsAndLights(GameTestHelper h) {
        PortalRequestTests.run(h,false,false,true);
    }
}
