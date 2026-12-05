package dev.monofuel.wayfolk.test;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;
/** Select the exact existing failing test; no changed geometry/assertions. */
@GameTestHolder("wayfolk_storage_road_control")
@PrefixGameTestTemplate(false)
public class StorageRoadControlTests {
    @GameTest(template="empty16",timeoutTicks=6000,batch="streetlights")
    public static void exactExistingRoadLightingControl(GameTestHelper helper) {
        WayfolkTests.fenceTorchPostsKeepRoadClearAcrossReload(helper);
    }

    @GameTest(template="empty16",timeoutTicks=6000,batch="streetlights_different_level")
    public static void higherTorchDoesNotLightTheLowerRoad(GameTestHelper helper) {
        RoadLightingQueueTests.lightRoadBesideHigherPost(helper);
    }
}
