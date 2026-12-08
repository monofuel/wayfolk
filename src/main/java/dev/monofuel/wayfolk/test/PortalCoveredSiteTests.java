package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_portal_cover")
@PrefixGameTestTemplate(false)
public class PortalCoveredSiteTests {
    @GameTest(template="empty16",timeoutTicks=14000,batch="portal_surveys_near_base")
    public static void privatePortalRequestUsesAReachableSiteNearTheOriginalBase(GameTestHelper h) {
        PortalRequestTests.nearBase(h);
    }

    @GameTest(template="empty16",timeoutTicks=14000)
    public static void ordinaryCoveredSiteBuildsWithoutChangingCropsWaterOrOtherSnow(GameTestHelper h) {
        PortalRequestTests.run(h,false,true);
    }
    @GameTest(template="empty16",timeoutTicks=200)
    public static void oldUnlitCropSetupIsNotViableWithoutAnyBot(GameTestHelper h) {
        WayfolkTests.floor(h);PortalRequestTests.snowCover(h);PortalRequestTests.adjacentCrops(h);
        h.runAfterDelay(3,()->{
            var p=h.absolutePos(new net.minecraft.core.BlockPos(14,1,14));
            int light=h.getLevel().getRawBrightness(p,0);
            boolean sky=h.getLevel().canSeeSky(p);
            boolean survives=net.minecraft.world.level.block.Blocks.WHEAT.defaultBlockState().canSurvive(h.getLevel(),p);
            org.slf4j.LoggerFactory.getLogger("WayfolkPortalCropControl").info("OLD setup without any bot: rawBrightness={} sky={} actualCrop={} canSurvive={}",light,sky,h.getLevel().getBlockState(p),survives);
            h.assertTrue(light<8&&!sky&&!survives,"old crop fixture is not the documented dark invalid setup");
            h.succeed();
        });
    }
}
