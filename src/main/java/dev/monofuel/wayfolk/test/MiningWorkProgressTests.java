package dev.monofuel.wayfolk.test;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;
/** Actual new access break, then checkpoint reload before the same request
 * finishes its bounded segment. Controlled language, no main-world claim. */
@GameTestHolder("wayfolk_mine_work_progress")
@PrefixGameTestTemplate(false)
public class MiningWorkProgressTests {
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void verifiedAccessKeepsProductiveSchedulingAcrossReload(GameTestHelper h) throws Exception {
        MineAccessTests.runProductiveAccess(h);
    }
}
