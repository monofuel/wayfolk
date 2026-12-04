package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Run separately so loaded supply chests cannot fund another test's recipe. */
@GameTestHolder("wayfolk_natural_iron_stock")
@PrefixGameTestTemplate(false)
public class NaturalIronStockTests {
    @GameTest(template = "empty64x16", timeoutTicks = 5200)
    public static void privateIronPickUsesUnlabeledStoneAndMinesTheRemainder(GameTestHelper h) {
        NaturalIronGoalTests.privateIronPick(h, true, true);
    }
}
