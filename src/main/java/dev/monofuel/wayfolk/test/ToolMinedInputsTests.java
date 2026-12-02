package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Same private portal goal acquires its tool inputs through normal world work. */
@GameTestHolder("wayfolk_tool_mined_inputs")
@PrefixGameTestTemplate(false)
public class ToolMinedInputsTests {
    @GameTest(template="empty16",timeoutTicks=18000)
    public static void portalFindsDiamondsForRequiredToolBeforeObsidian(GameTestHelper h) {
        PortalRequestTests.mineToolMaterials(h);
    }
}
