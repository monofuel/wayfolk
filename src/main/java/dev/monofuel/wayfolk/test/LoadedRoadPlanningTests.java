package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_road_planning")
@PrefixGameTestTemplate(false)
public final class LoadedRoadPlanningTests {
    @GameTest(template = "empty64x16", timeoutTicks = 6000)
    public static void plansAFullBoardwalkFromLoadedUnlabeledStock(GameTestHelper h) {
        OrdinaryRoadSlabsTests.verifyRoad(h, false, true);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 6000, batch = "road_surface_changed_during_read")
    public static void replacesTheStaleSurveyMaterialBeforePlanning(GameTestHelper h) {
        OrdinaryRoadSlabsTests.verifyChangedSurveyRoad(h);
    }

    @GameTest(templateNamespace = "wayfolk_raised_road_recovery", template = "empty64x16", timeoutTicks = 6000,
        batch = "legacy_raised_road_renovation")
    public static void renovatesTheRecordedRaisedBoardwalk(GameTestHelper h) {
        WayfolkTests.raisedRoadIsReplacedWithBottomSlabsAcrossReload(h);
    }
}
