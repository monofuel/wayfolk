package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_tool_ingredients")
@PrefixGameTestTemplate(false)
public class LoadedToolIngredientTests {
    @GameTest(template = "empty64x16", timeoutTicks = 6000)
    public static void privatePyramidMakesItsToolFromLoadedStock(GameTestHelper h) {
        StructureBootstrapTests.privatePyramid(h, true);
    }
}
