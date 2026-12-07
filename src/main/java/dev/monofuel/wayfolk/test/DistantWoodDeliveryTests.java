package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_distant_wood_delivery")
@PrefixGameTestTemplate(false)
public class DistantWoodDeliveryTests {
    @GameTest(template = "empty64x16", timeoutTicks = 3500)
    public static void harvestsAndDeliversSixteenLogsToTheDistantNamedChest(GameTestHelper h) {
        UnevenCrownTests.completeCrown(h, false, true);
    }

    @GameTest(templateNamespace = "wayfolk_distant_wood_source", template = "empty64x16", timeoutTicks = 3500)
    public static void harvestsTheLoadedTreeBeyondTheLocalSearch(GameTestHelper h) {
        UnevenCrownTests.completeDistantCrown(h);
    }

    @GameTest(templateNamespace = "wayfolk_loose_timber_pickup", template = "empty64x16", timeoutTicks = 3500)
    public static void recoversTheActualFarGroundDropBeforeDelivery(GameTestHelper h) {
        UnevenCrownTests.completeDistantCrown(h, true);
    }
}
