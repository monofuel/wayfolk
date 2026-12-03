package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_mixed_threat")
@PrefixGameTestTemplate(false)
public final class MixedThreatRecoveryTests {
    @GameTest(template = "empty16", timeoutTicks = 3000)
    public static void creeperRetreatTakesPriorityOverCloserZombie(GameTestHelper h) throws java.io.IOException {
        SurvivalRecoveryTests.exercise(h, false, -1, true);
    }
}
