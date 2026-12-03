package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_pasture_unreachable")
@PrefixGameTestTemplate(false)
public final class PastureUnreachableCowTests {
    @GameTest(template="empty16", timeoutTicks=20000)
    public static void unreachableCowDoesNotPreventUsefulSpeciesWork(GameTestHelper h) throws java.io.IOException {
        PastureRequestTests.unreachableCow(h);
    }
}
