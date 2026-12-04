package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_furnishing_stock")
@PrefixGameTestTemplate(false)
public final class LoadedFurnishingStockTests {
    @GameTest(template = "empty16", timeoutTicks = 8000)
    public static void reusesPlainFurnitureFromAnUnlabeledChest(GameTestHelper h) {
        FurnishingReceiptBoundaryTests.reservedFurnitureCase(h, false);
    }
}
