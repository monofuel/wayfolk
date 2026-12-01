package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** One bounded ranged-threat baseline on the installed R88 production Lua. */
@GameTestHolder("wayfolk_ranged_recovery")
@PrefixGameTestTemplate(false)
public class RangedRecoveryTests {
    @GameTest(template="empty16",timeoutTicks=3000)
    public static void skeletonRetreatUsesRealCoverAndRetainsPrivateCraft(GameTestHelper h) throws java.io.IOException {
        SurvivalRecoveryTests.exercise(h,true);
    }
}
