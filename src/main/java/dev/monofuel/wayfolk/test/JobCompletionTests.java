package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_completion")
@PrefixGameTestTemplate(false)
public final class JobCompletionTests {
    @GameTest(template = "empty16", timeoutTicks = 8000, batch = "late_farm_cleanup")
    public static void completedFarmSurvivesCleanupReload(GameTestHelper h) {
        FarmExpansionTests.runExpansion(h, true);
    }
}
