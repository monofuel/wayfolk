package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_armor_batch_baseline")
@PrefixGameTestTemplate(false)
public class ArmorBatchBaselineTests {
    @GameTest(template="empty16",timeoutTicks=6000,batch="armor_batch_baseline")
    public static void sameNormalPreparationMeasuresOldStorageVisits(GameTestHelper h) throws java.io.IOException {
        WayfolkSurvivalRehearsalTests.armorBatchConservesSuppliesAndVisits(h,false);
    }
}
