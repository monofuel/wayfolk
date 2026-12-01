package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Existing production path, actual survival actions in an isolated fixture.
 * Controlled interpretation; no claim of main ore discovery or human acceptance. */
@GameTestHolder("wayfolk_diamond_mining")
@PrefixGameTestTemplate(false)
public class DiamondMiningTests {
    @GameTest(template="empty16",timeoutTicks=7000)
    public static void fetchesAppropriateToolMinesAndStoresOnlyFreshDiamonds(GameTestHelper h) throws java.io.IOException {
        MiningAimTests.runMining(h,true);
    }
}
