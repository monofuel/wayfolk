package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_maintenance")
@PrefixGameTestTemplate(false)
public final class BuildingMaintenanceFocusTests {
    @GameTest(template = "empty16", timeoutTicks = 3500, batch = "late_door_edit")
    public static void lateDoorEditDuringRepairIsPreserved(GameTestHelper h) {
        HumanEditsMaintenanceTests.lateDoorEditDuringRepairIsPreserved(h);
    }

    @GameTest(template = "empty16", timeoutTicks = 3500, batch = "named_repair_material")
    public static void wallRepairUsesUnlabeledOrdinaryStockAndKeepsNamedPlank(GameTestHelper h) {
        HumanEditsMaintenanceTests.lateDoorEditDuringRepairIsPreserved(h, true);
    }

    @GameTest(template = "empty16", timeoutTicks = 3500, batch = "interrupted_repair_joinery")
    public static void repairedDoorAndWallUseTheOriginalStockAcrossReload(GameTestHelper h) {
        HumanEditsMaintenanceTests.repairJoineryAcrossReload(h);
    }

    @GameTest(template = "empty16", timeoutTicks = 600)
    public static void inspectsLoadedIntactBuildingWithoutWalking(GameTestHelper h) {
        HumanEditsMaintenanceTests.inspectIntactBuildingFromHere(h);
    }

    @GameTest(template = "empty16", timeoutTicks = 12000)
    public static void preservesOpeningsAndRepairsActualDamage(GameTestHelper h) {
        HumanEditsMaintenanceTests.initialOpeningsAndEmptyFixtureSpotsArePreserved(h);
    }

    @GameTest(template = "empty16", timeoutTicks = 3500, batch = "observed_floor")
    public static void drainingWaterDoesNotCreateAnInventedFloorRepair(GameTestHelper h) {
        HumanEditsMaintenanceTests.preservesDrainedFloorOpening(h);
    }

    @GameTest(template = "empty16", timeoutTicks = 1000, batch = "nearby_maintenance")
    public static void batchesLoadedIntactBuildingsAndLeavesRepairDue(GameTestHelper h) {
        HumanEditsMaintenanceTests.batchesLoadedIntactBuildingsAndLeavesRepairDue(h);
    }
}
