package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Controlled access refusal; actual passage walking, survival ore and custody. */
@GameTestHolder("wayfolk_uncut_resource_access")
@PrefixGameTestTemplate(false)
public class UncutResourceAccessTests {
    @GameTest(template="empty16",timeoutTicks=12000)
    public static void unissuedRefusedAccessYieldsToRealPassageAndRetainsWork(GameTestHelper h) {
        ResourceWorkSegmentTests.exercise(h,true);
    }
}
