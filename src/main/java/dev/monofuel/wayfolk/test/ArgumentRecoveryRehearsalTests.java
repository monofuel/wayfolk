package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Isolated real-client/model recovery followed by actual survival mining. */
@GameTestHolder("wayfolk_argument_recovery")
@PrefixGameTestTemplate(false)
public class ArgumentRecoveryRehearsalTests {
    @GameTest(template="empty16",timeoutTicks=9000,batch="argument_repair_survival")
    public static void emptyMiningArgumentsRepairBeforeRealHarvestAndDelivery(GameTestHelper h) throws java.io.IOException {
        MiningRehearsalTests.runMining(h,false,true);
    }
}
