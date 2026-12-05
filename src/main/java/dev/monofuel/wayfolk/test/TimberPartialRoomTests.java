package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_timber_partial_room")
@PrefixGameTestTemplate(false)
public final class TimberPartialRoomTests {
    @GameTest(template = "empty64x16", timeoutTicks = 4800)
    public static void stagesOnlyTheRoomInACompatiblePartialStack(GameTestHelper h) throws Exception {
        TimberStagingTests.stageIntoPartialStack(h);
    }
}
