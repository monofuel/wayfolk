package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** The unchanged required sugar-cane request case, selectable in its own namespace. */
@GameTestHolder("wayfolk_cane_budget")
@PrefixGameTestTemplate(false)
public class CaneBudgetFocusTests {
    @GameTest(template = "empty16", timeoutTicks = 4000, batch = "requested_cane_focus")
    public static void requestedSugarCanePlantsSharedSuppliesAcrossReload(GameTestHelper h) {
        WayfolkTests.requestedSugarCanePlantsSharedSuppliesAcrossReload(h);
    }
}
