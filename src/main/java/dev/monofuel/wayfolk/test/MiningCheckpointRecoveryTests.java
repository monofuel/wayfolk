package dev.monofuel.wayfolk.test;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;
@GameTestHolder("wayfolk_mine_checkpoint_recovery")
@PrefixGameTestTemplate(false)
public class MiningCheckpointRecoveryTests {
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void oneCheckpointDisplacementResumesSameOreRequest(GameTestHelper h) throws Exception {
        MineAccessTests.runCheckpointRecovery(h);
    }
}
