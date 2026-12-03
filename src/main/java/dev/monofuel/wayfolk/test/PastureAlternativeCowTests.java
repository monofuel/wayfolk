package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_pasture_alternative_cow")
@PrefixGameTestTemplate(false)
public final class PastureAlternativeCowTests {
    @GameTest(template="empty16", timeoutTicks=16000)
    public static void unreachableCowDoesNotHideAnotherVisibleCow(GameTestHelper h) throws java.io.IOException {
        PastureRequestTests.alternativeCow(h);
    }
}
