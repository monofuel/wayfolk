package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_furnace_setup")
@PrefixGameTestTemplate(false)
public class FurnaceSetupTests {
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void privatePickaxeBuildsOrdinaryFurnaceAndKeepsPersonalMaterials(GameTestHelper h) {
        CraftAcquisitionTests.pickaxe(h,false,true);
    }
}
