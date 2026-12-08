package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** The new labeled chest must not become a destination for other fixtures. */
@GameTestHolder("wayfolk_capacity_replan")
@PrefixGameTestTemplate(false)
public class StorageCapacityReplanTests {
    @GameTest(template = "empty16", timeoutTicks = 8000, batch = "storage_capacity_alternate_site")
    public static void obstructionAfterStockAllocationReplans(GameTestHelper h) {
        StorageOverflowTests.obstructedSiteRetainsPressureAndUsesAnotherCell(h);
    }
}
