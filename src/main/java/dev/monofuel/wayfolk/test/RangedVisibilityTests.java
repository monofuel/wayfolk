package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Actual bow threat and farther cover, preserving the interrupted request. */
@GameTestHolder("wayfolk_ranged_visibility")
@PrefixGameTestTemplate(false)
public class RangedVisibilityTests {
    @GameTest(template="empty16",timeoutTicks=3000)
    public static void visibleArcherNeedsMoreThanMeleeSeparation(GameTestHelper h) throws java.io.IOException {
        SurvivalRecoveryTests.exercise(h,true,-9);
    }
}
