package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Reuses the existing observed-obsidian world and exact custody assertions. */
@GameTestHolder("wayfolk_obsidian_discovery")
@PrefixGameTestTemplate(false)
public class ObsidianDiscoveryTests {
    @GameTest(template="empty16",timeoutTicks=7000)
    public static void implicitGoalFindsActualObsidianAndUsesTheCorrectSharedTool(GameTestHelper h) {
        ObsidianMiningTests.run(h,true,true);
    }
    @GameTest(template="empty16",timeoutTicks=2400,batch="missing_obsidian_tool")
    public static void implicitGoalKeepsObsidianAndCustomToolsWhenNoCorrectPlainToolExists(GameTestHelper h) {
        ObsidianMiningTests.run(h,false,true);
    }
}
