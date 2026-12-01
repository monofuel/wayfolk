package dev.monofuel.wayfolk.test;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;
/** Actual survival access/mining preflight, with deliberately incomplete
 * inspection metadata; controlled language, not a claimed live bridge outage. */
@GameTestHolder("wayfolk_mine_drop_facts")
@PrefixGameTestTemplate(false)
public class MiningDropFactsTests {
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void missingDropFactsCannotBecomeNonmatchingOre(GameTestHelper h) throws Exception {
        MineAccessTests.runMissingDropFacts(h);
    }
}
