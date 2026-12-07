package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_villager_funds")
@PrefixGameTestTemplate(false)
public final class LoadedVillagerFundsTests {
    @GameTest(template = "empty16", timeoutTicks = 1800, batch = "loaded_buy")
    public static void buysWithUnlabeledLoadedCurrencyAcrossReload(GameTestHelper h) {
        VillagerJobTests.currency(h, false, true);
    }

    @GameTest(template = "empty16", timeoutTicks = 1800, batch = "loaded_refund")
    public static void refundsOnlyToTheOriginalUnlabeledChest(GameTestHelper h) {
        VillagerJobTests.currency(h, true, true);
    }

    @GameTest(template = "empty16", timeoutTicks = 1800, batch = "loaded_replaced_currency_source")
    public static void holdsRefundWhenTheSourceChestIsReplaced(GameTestHelper h) {
        VillagerJobTests.currency(h, true, true, VillagerJobTests.SourceEdit.REPLACE);
    }

    @GameTest(template = "empty16", timeoutTicks = 1800, batch = "loaded_joined_currency_source")
    public static void holdsRefundWhenTheSourceJoinsAnotherChest(GameTestHelper h) {
        VillagerJobTests.currency(h, true, true, VillagerJobTests.SourceEdit.JOIN);
    }
}
