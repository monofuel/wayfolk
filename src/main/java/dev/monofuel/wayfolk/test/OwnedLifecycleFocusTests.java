package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** The unchanged required owned-bot lifecycle cases, selectable in their own namespace. */
@GameTestHolder("wayfolk_owned_focus")
@PrefixGameTestTemplate(false)
public class OwnedLifecycleFocusTests {
    @GameTest(template = "empty16", timeoutTicks = 1200, batch = "owned_bot_cold_restore_focus")
    public static void ownedBotsRestoreOnceAcrossColdStartupRenameAndRespawn(GameTestHelper h) {
        OwnedLifecycleTests.ownedBotsRestoreOnceAcrossColdStartupRenameAndRespawn(h);
    }

    @GameTest(template = "empty16", timeoutTicks = 8000, batch = "owned_revoked_craft_receipts_focus")
    public static void revokedBusyCraftKeepsReceiptsWhileOwnerWorkProceedsAcrossReload(GameTestHelper h) {
        OwnedLifecycleTests.revokedBusyCraftKeepsReceiptsWhileOwnerWorkProceedsAcrossReload(h);
    }
}
