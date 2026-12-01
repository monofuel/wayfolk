package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Missing cow must not prevent genuine sheep/chicken collection and retention. */
@GameTestHolder("wayfolk_pasture_partial")
@PrefixGameTestTemplate(false)
public class PasturePartialSpeciesTests {
    @GameTest(template="empty16",timeoutTicks=20000)
    public static void missingCowKeepsOtherUsefulSpeciesWork(GameTestHelper h) throws java.io.IOException {
        PastureRequestTests.run(h,true,false,false,false,true);
    }
}
