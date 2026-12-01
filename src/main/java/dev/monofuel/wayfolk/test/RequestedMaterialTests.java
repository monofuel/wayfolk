package dev.monofuel.wayfolk.test;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;
@GameTestHolder("wayfolk_material")
@PrefixGameTestTemplate(false)
public final class RequestedMaterialTests {
    @GameTest(template="empty16",timeoutTicks=20000,batch="normal_cobble_storage")
    public static void normalCobblestoneStorageRetainsMaterialAndRoad(GameTestHelper h) {
        h.onEachTick(()->java.util.concurrent.locks.LockSupport.parkNanos(50_000_000L));
        WayfolkTests.requestedConstruction(h,"storage",true,"cobblestone");
    }
}
