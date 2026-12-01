package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.*;
import net.minecraftforge.gametest.*;

/** Normal owned request dispatch with real recipe-backed craft/delivery and wood custody. */
@GameTestHolder("wayfolk_request_reliability")
@PrefixGameTestTemplate(false)
public class RequestReliabilityTests {
    @GameTest(template="empty64",timeoutTicks=6000,batch="wood_priority_craft")
    public static void busyWoodYieldsToExactCraftAndResumesAcrossReload(GameTestHelper h) {
        NewOwnerWoodTests.run(h,6);
    }
}
