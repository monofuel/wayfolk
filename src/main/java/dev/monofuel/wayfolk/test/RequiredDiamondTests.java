package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Ordinary portal goal makes its genuinely required tool from unreserved supplies. */
@GameTestHolder("wayfolk_required_diamond")
@PrefixGameTestTemplate(false)
public class RequiredDiamondTests {
    @GameTest(template="empty16",timeoutTicks=18000)
    public static void portalGoalMakesRequiredPickThenMinesBuildsAndLights(GameTestHelper h) {
        PortalRequestTests.run(h,false,false,true,false,true);
    }
}
