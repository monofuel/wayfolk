package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_near_fuse")
@PrefixGameTestTemplate(false)
public final class NearFuseRecoveryTests {
    @GameTest(template = "empty16", timeoutTicks = 3000)
    public static void primedCreeperRetreatRetainsPrivateCraft(GameTestHelper h) throws java.io.IOException {
        SurvivalRecoveryTests.exercise(h, false, -1, 2.5);
    }
}
