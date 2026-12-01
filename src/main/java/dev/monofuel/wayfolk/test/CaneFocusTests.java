package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** The unchanged required crop-edge cane case, selectable in its own namespace. */
@GameTestHolder("wayfolk_cane_focus")
@PrefixGameTestTemplate(false)
public class CaneFocusTests {
    @GameTest(template = "empty16", timeoutTicks = 7000, batch = "cane_crop_edge_pickup_focus")
    public static void normalCaneUpkeepCollectsBesideProtectedCrops(GameTestHelper h) {
        CaneUpkeepTests.normalCaneUpkeepCollectsBesideProtectedCrops(h);
    }
}
