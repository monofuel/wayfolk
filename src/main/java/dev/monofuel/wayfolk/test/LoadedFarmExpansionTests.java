package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_farm_expansion")
@PrefixGameTestTemplate(false)
public class LoadedFarmExpansionTests {
    @GameTest(template = "empty16", timeoutTicks = 8000)
    public static void enlargesAnExistingFarmWithOrdinaryUnlabeledSeeds(GameTestHelper h) {
        FarmExpansionTests.runExpansion(h, false, true);
    }

    @GameTest(template = "empty16", timeoutTicks = 8000, batch = "farm_expansion_player_edit")
    public static void keepsAnOverheadPlayerEditDuringExpansion(GameTestHelper h) {
        FarmExpansionTests.runExpansion(h, false, true, true);
    }
}
