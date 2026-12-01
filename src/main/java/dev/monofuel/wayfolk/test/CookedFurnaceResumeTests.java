package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_smelt_cooked_resume")
@PrefixGameTestTemplate(false)
public class CookedFurnaceResumeTests {
    @GameTest(template="empty64x16",timeoutTicks=10000)
    public static void actualCookedLegacyReceiptResumesWithoutRefuelling(GameTestHelper h) throws Exception {
        ExistingSmeltFuelTests.runFuelCase(h,false,true,true);
    }
}
