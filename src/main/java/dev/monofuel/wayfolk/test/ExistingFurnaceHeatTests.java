package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_smelt_existing_heat")
@PrefixGameTestTemplate(false)
public class ExistingFurnaceHeatTests {
    @GameTest(template="empty64x16",timeoutTicks=10000)
    public static void actualExistingHeatKeepsBucketAndSpareFuel(GameTestHelper h) throws Exception {
        ExistingSmeltFuelTests.runFuelCase(h,false,true);
    }
}
