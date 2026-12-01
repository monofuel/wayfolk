package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Ordinary accepted pasture, actual path/material/feed/reload conservation. */
@GameTestHolder("wayfolk_pasture_outer")
@PrefixGameTestTemplate(false)
public class PastureOuterSearchTests {
    @GameTest(template="empty16",timeoutTicks=16000)
    public static void fullPastureBeyondCrowdedLocalSurveys(GameTestHelper h) throws java.io.IOException {
        PastureRequestTests.run(h,false,false,true,true);
    }
}
