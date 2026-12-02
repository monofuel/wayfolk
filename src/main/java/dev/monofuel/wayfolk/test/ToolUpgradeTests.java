package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Same private goal fetches its basic tool before upgrading and acquiring iron. */
@GameTestHolder("wayfolk_tool_upgrade")
@PrefixGameTestTemplate(false)
public class ToolUpgradeTests {
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void ironGoalFetchesBasicToolAndUpgradesFromLegitimateStone(GameTestHelper h) {
        CraftAcquisitionTests.pickaxe(h,true,false,false,true,true);
    }
}
