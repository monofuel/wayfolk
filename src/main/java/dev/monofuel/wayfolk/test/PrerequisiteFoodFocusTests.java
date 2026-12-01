package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** One ordinary order must protect final inputs while making intermediates. */
@GameTestHolder("wayfolk_survival_inputs")
@PrefixGameTestTemplate(false)
public final class PrerequisiteFoodFocusTests {
    @GameTest(template="empty16",timeoutTicks=6000,batch="survival_future_recipe_inputs")
    public static void ordinaryGoldenCarrotFromIngotKeepsItsCarrotThroughPrerequisites(GameTestHelper h) throws java.io.IOException {
        WayfolkSurvivalRehearsalTests.futureRecipeInputSurvivesIntermediateCraftAndReload(h);
    }
}
