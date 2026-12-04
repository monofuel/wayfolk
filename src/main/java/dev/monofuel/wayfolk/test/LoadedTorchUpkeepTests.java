package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_torch_upkeep")
@PrefixGameTestTemplate(false)
public class LoadedTorchUpkeepTests {
    @GameTest(template = "empty64x16", timeoutTicks = 3600)
    public static void stocksTorchesFromDistantUnlabeledFuelAfterNativeReload(GameTestHelper h) {
        TorchUpkeepTests.torchUpkeep(h, true);
    }
}
