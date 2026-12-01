package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_pasture_recipe")
@PrefixGameTestTemplate(false)
public class PastureRecipeTests {
    @GameTest(template="empty16",timeoutTicks=18000)
    public static void missingFixturesUseRealRecipesAndRetainNamedInputs(GameTestHelper h) throws java.io.IOException {
        PastureRequestTests.run(h,false,true);
    }
}
