package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_pasture_shared_search")
@PrefixGameTestTemplate(false)
public class PastureSharedSearchTests {
    @GameTest(template="empty16",timeoutTicks=20000)
    public static void actuallyWalksEmptySearchOnceForAllSpeciesWithConstructionCustody(GameTestHelper h) throws java.io.IOException {
        PastureRequestTests.run(h,false,false,false,false,false,true);
    }
}
