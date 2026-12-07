package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_delayed_wood_pickup")
@PrefixGameTestTemplate(false)
public final class DelayedWoodPickupTests {
    @GameTest(template = "empty64x16", timeoutTicks = 3500, batch = "delayed_wood_pickup")
    public static void finishesTheSameHarvestAfterAPhysicalPickupDelay(GameTestHelper helper) {
        UnevenCrownTests.completeDistantCrownWithDelayedPickup(helper);
    }
}
