package dev.monofuel.wayfolk.test;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;
/** Real survival mining with one deliberately unavailable pre-swing observation;
 * controlled language/fault injection, not evidence of a live transport outage. */
@GameTestHolder("wayfolk_mine_observation")
@PrefixGameTestTemplate(false)
public class MiningObservationTests {
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void transientObservationRechecksBeforeActualSwing(GameTestHelper h) throws Exception {
        MineAccessTests.runObservationRecheck(h);
    }
}
