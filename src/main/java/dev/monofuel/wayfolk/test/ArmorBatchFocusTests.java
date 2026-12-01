package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_armor_batch")
@PrefixGameTestTemplate(false)
public class ArmorBatchFocusTests {
    @GameTest(template="empty16",timeoutTicks=6000,batch="armor_batch_full")
    public static void normalPreparationVisitsArmorStorageOnce(GameTestHelper h) throws java.io.IOException {
        WayfolkSurvivalRehearsalTests.armorBatchConservesSuppliesAndVisits(h,false);
    }
    @GameTest(template="empty16",timeoutTicks=6000,batch="armor_batch_tight_reload")
    public static void normalPreparationConservesTightCapacityAcrossReload(GameTestHelper h) throws java.io.IOException {
        WayfolkSurvivalRehearsalTests.armorBatchConservesSuppliesAndVisits(h,true);
    }
    @GameTest(template="empty16",timeoutTicks=6000,batch="armor_batch_split_reload")
    public static void normalPreparationUsesSplitArmorWithoutFillingOutItsNextPiece(GameTestHelper h) throws java.io.IOException {
        WayfolkSurvivalRehearsalTests.armorBatchConservesSuppliesAndVisits(h,true,true);
    }
}
