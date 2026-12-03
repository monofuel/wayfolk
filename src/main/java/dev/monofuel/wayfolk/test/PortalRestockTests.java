package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_portal_restock")
@PrefixGameTestTemplate(false)
public class PortalRestockTests {
    @GameTest(template="empty16", timeoutTicks=14000)
    public static void ordinarySharedSuppliesCanFinishAnExhaustedPortalRequest(GameTestHelper h) {
        PortalRequestTests.restockAfterSearch(h);
    }
}
