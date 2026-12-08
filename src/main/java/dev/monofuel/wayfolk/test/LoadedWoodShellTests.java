package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_wood_shell")
@PrefixGameTestTemplate(false)
public final class LoadedWoodShellTests {
    @GameTest(template = "empty64x16", timeoutTicks = 6000)
    public static void buildsWithLogsFromALoadedUnlabeledChest(GameTestHelper h) {
        BuildingShellTests.buildShell(h, BuildingShellTests.Supply.LOADED_TIMBER);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 6000, batch = "loaded_crimson_shell")
    public static void buildsOriginalCrimsonShellWithOrdinaryStems(GameTestHelper h) {
        BuildingShellTests.buildShell(h, BuildingShellTests.Supply.LOADED_CRIMSON);
    }
}
