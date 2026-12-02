package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Same iron goal starts without a usable tool and makes its wooden prerequisite. */
@GameTestHolder("wayfolk_basic_pick")
@PrefixGameTestTemplate(false)
public class BasicPickTests {
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void ironGoalBootstrapsWoodenToolFromOrdinaryLogAndKeepsItsGoal(GameTestHelper h) {
        CraftAcquisitionTests.pickaxe(h,true,false,false,true,false,true);
    }
}
