package dev.monofuel.wayfolk.test;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;
/** A fresh owner may use a remembered workshop without having a house. */
@GameTestHolder("wayfolk_unhoused_fuel")
@PrefixGameTestTemplate(false)
public class UnhousedFuelTests {
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void privateIronPickUsesOrdinaryWoodFuelWithoutHouseOrCoal(GameTestHelper h) {
        CraftAcquisitionTests.pickaxe(h,false,false,false,false,false,false,false,true);
    }
}
