package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** The sugar-cane request with neighboring crops and snow, selectable independently. */
@GameTestHolder("wayfolk_cane_budget")
@PrefixGameTestTemplate(false)
public class CaneBudgetFocusTests {
    @GameTest(template = "empty16", timeoutTicks = 4000, batch = "requested_cane_focus")
    public static void requestedSugarCanePlantsLoadedSuppliesAcrossReload(GameTestHelper h) {
        WayfolkTests.requestedSugarCanePlantsLoadedSuppliesAcrossReload(h);
    }
}
