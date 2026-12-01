package dev.monofuel.wayfolk.test;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;
@GameTestHolder("wayfolk_mine_access_protected")
@PrefixGameTestTemplate(false)
public class ProtectedMineAccessTests {
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void protectedVisibleStoneRemainsIntact(GameTestHelper h) throws Exception {MineAccessTests.runAccess(h,true,false);}
}
