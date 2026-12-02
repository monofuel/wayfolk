package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Normal private request, actual survival construction and natural dimension
 * traversal, with staged shared supplies; no production travel stub or model. */
@GameTestHolder("wayfolk_portal_travel")
@PrefixGameTestTemplate(false)
public class PortalTravelTests {
    @GameTest(template="empty16",timeoutTicks=14000)
    public static void sameVisitGoalBuildsEntersAndReturnsAcrossReload(GameTestHelper h) {
        PortalRequestTests.run(h,false,false,false,true);
    }
}
