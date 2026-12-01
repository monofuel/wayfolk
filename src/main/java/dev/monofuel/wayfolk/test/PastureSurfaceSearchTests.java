package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Physical owner-route construction beyond the unsuitable base survey. */
@GameTestHolder("wayfolk_pasture_surface")
@PrefixGameTestTemplate(false)
public class PastureSurfaceSearchTests {
    @GameTest(template="empty16",timeoutTicks=16000)
    public static void pastureOutsideCrowdedBase(GameTestHelper h) throws java.io.IOException {
        PastureRequestTests.run(h,false,false,true);
    }
}
