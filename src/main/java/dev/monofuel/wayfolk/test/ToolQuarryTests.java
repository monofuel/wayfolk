package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Real ordinary tool upgrade and iron acquisition; named carried stone is not usable supply. */
@GameTestHolder("wayfolk_tool_quarry")
@PrefixGameTestTemplate(false)
public class ToolQuarryTests {
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void ironGoalMakesStoneToolFromFreshRestoredSurfaceQuarry(GameTestHelper h) {
        CraftAcquisitionTests.pickaxe(h,true,false,false,true);
    }
}
