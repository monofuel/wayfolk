package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_tree_reload_focus")
@PrefixGameTestTemplate(false)
public class TreeReloadFocusTests {
    @GameTest(template="empty16",timeoutTicks=20000,batch="tree_reload_focus")
    public static void retainedTreeReloadLedger(GameTestHelper h) {
        WayfolkTests.nativeReloadOnTreePillar(h);
    }
}
