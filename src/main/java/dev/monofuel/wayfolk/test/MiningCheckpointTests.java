package dev.monofuel.wayfolk.test;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;
@GameTestHolder("wayfolk_mine_checkpoint")
@PrefixGameTestTemplate(false)
public class MiningCheckpointTests {
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void checkpointNativeWalkOntoOrePreservesItsNewFloor(GameTestHelper h) throws Exception {
        MineAccessTests.runAccess(h,false,false,false,true);
    }
}
