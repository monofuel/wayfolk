package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_villager_priority")
@PrefixGameTestTemplate(false)
public class VillagerPriorityTests {
    @GameTest(template="empty16",timeoutTicks=1400)
    public static void sameTradeContinuesAfterPriorityWork(GameTestHelper h) {VillagerJobTests.priority(h);}
}
