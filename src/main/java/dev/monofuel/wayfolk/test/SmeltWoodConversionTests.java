package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Separate namespace/world: a global native restart must not disturb another fixture. */
@GameTestHolder("wayfolk_smelt_wood_convert")
@PrefixGameTestTemplate(false)
public class SmeltWoodConversionTests {
    @GameTest(template="empty64x16",timeoutTicks=10000)
    public static void convertOnlyPlainLogsAndKeepNamedCarriedWood(GameTestHelper h) throws Exception {
        SmeltWoodFuelTests.runFuelCase(h,true);
    }
}
