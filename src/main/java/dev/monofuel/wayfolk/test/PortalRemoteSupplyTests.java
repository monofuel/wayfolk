package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_portal_remote")
@PrefixGameTestTemplate(false)
public class PortalRemoteSupplyTests {
    @GameTest(template="empty16",timeoutTicks=14000)
    public static void actualDistantUnlabeledSuppliesAreReachedBeforePortalConstruction(GameTestHelper h) {
        PortalRequestTests.run(h,true);
    }
}
