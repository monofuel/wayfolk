package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * The unchanged required dropped-sapling case, selectable in its own
 * namespace. Three separate batches sample its pickup timing.
 */
@GameTestHolder("wayfolk_forestry_focus")
@PrefixGameTestTemplate(false)
public class ForestryFocusTests {
    @GameTest(template = "empty16", timeoutTicks = 2000, batch = "forestry_drop_focus_1")
    public static void droppedSaplingIsGatheredForOwedStump1(GameTestHelper h) {
        ForestryRecoveryTests.droppedSaplingIsGatheredForOwedStump(h);
    }

    @GameTest(template = "empty16", timeoutTicks = 2000, batch = "forestry_drop_focus_2")
    public static void droppedSaplingIsGatheredForOwedStump2(GameTestHelper h) {
        ForestryRecoveryTests.droppedSaplingIsGatheredForOwedStump(h);
    }

    @GameTest(template = "empty16", timeoutTicks = 2000, batch = "forestry_drop_focus_3")
    public static void droppedSaplingIsGatheredForOwedStump3(GameTestHelper h) {
        ForestryRecoveryTests.droppedSaplingIsGatheredForOwedStump(h);
    }
}
