package dev.monofuel.wayfolk.test;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;
/** Real natural-tree prerequisite, same protected private iron request. */
@GameTestHolder("wayfolk_tool_timber")
@PrefixGameTestTemplate(false)
public class ToolTimberTests {
    @GameTest(template="empty16",timeoutTicks=10000)
    public static void missingBasicToolUsesNaturalTimberAndReplantsAcrossReload(GameTestHelper h) {
        CraftAcquisitionTests.pickaxe(h,true,false,false,true,false,true,true);
    }

    @GameTest(templateNamespace="wayfolk_timber_hand_resume",template="empty16",timeoutTicks=10000)
    public static void fullHotbarDoesNotStopAnInterruptedHandCut(GameTestHelper h) {
        CraftAcquisitionTests.handTimberPickaxe(h);
    }
}
