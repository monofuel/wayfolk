package dev.monofuel.wayfolk.test;
import net.minecraft.gametest.framework.*;
import net.minecraftforge.gametest.*;

@GameTestHolder("wayfolk_smelt_existing_custom")
@PrefixGameTestTemplate(false)
public class ProtectedFurnaceFuelTests {
    @GameTest(template="empty64x16",timeoutTicks=10000)
    public static void namedLoadedFuelBlocksBeforeOreCanConsumeIt(GameTestHelper h) throws Exception {
        ExistingSmeltFuelTests.runFuelCase(h,true);
    }
}
