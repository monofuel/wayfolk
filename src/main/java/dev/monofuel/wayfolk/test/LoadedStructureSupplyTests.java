package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_structure_supply")
@PrefixGameTestTemplate(false)
public class LoadedStructureSupplyTests {
    @GameTest(template = "empty16", timeoutTicks = 4200)
    public static void privatePyramidUsesLoadedUnlabeledStock(GameTestHelper h) {
        StructureSupplyTests.privatePyramid(h, true, false);
    }
}
