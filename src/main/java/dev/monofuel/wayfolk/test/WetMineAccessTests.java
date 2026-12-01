package dev.monofuel.wayfolk.test;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.PrefixGameTestTemplate;
import net.minecraftforge.gametest.GameTestHolder;
@GameTestHolder("wayfolk_mine_access_wet")
@PrefixGameTestTemplate(false)
public class WetMineAccessTests {
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void wetVisibleStoneRemainsIntact(GameTestHelper h) throws Exception {MineAccessTests.runAccess(h,false,true);}
}
