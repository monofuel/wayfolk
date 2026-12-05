package dev.monofuel.wayfolk.test;

import java.io.IOException;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Qualifies the physical doorway and stop behavior with controlled tool decisions. */
@GameTestHolder("wayfolk_travel_action")
@PrefixGameTestTemplate(false)
public final class DoorActionTraversalTests {
    @GameTest(template = "empty16", timeoutTicks = 12000, batch = "fractional_doorway_actions")
    public static void followAndComeActionsCrossTheDoorAndHonorStop(GameTestHelper helper) throws IOException {
        DoorTraversalTests.run(helper, true);
    }
}
