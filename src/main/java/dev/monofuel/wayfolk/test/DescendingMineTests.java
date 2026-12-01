package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Owned isolated world: ordinary request, tight descending stair, real paths. */
@GameTestHolder("wayfolk_mine_descent")
@PrefixGameTestTemplate(false)
public class DescendingMineTests {
    @GameTest(template="empty16",timeoutTicks=12000)
    public static void tightDescendingPassageProducesStoredOreAcrossReload(GameTestHelper h) throws java.io.IOException {
        MiningRehearsalTests.runPassageMining(h,true);
    }
}
