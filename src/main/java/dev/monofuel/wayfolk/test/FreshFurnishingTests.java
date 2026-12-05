package dev.monofuel.wayfolk.test;

import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.item.Items;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_fresh_furnishing")
@PrefixGameTestTemplate(false)
public final class FreshFurnishingTests {
    @GameTest(template = "empty16", timeoutTicks = 1800, batch = "ordinary_storage_furnishings")
    public static void craftsAndLabelsFurnitureWithoutRegistration(GameTestHelper h) {
        WayfolkTests.craftAndLabelBuildingStorage(h);
    }

    @GameTest(template = "empty16", timeoutTicks = 1800, batch = "workshop_furnishings")
    public static void plannedWorkshopKeepsTheEntranceClear(GameTestHelper h) {
        WayfolkTests.furnishesWorkshopFromItsLayout(h, Items.AIR);
    }

    @GameTest(template = "empty16", timeoutTicks = 1800, batch = "ordinary_workshop_table")
    public static void workshopCraftsAnOrdinaryTableAndKeepsTheNamedOne(GameTestHelper h) {
        WayfolkTests.furnishesWorkshopFromItsLayout(h, Items.CRAFTING_TABLE);
    }

    @GameTest(template = "empty16", timeoutTicks = 1800, batch = "ordinary_workshop_furnace")
    public static void workshopCraftsAnOrdinaryFurnaceAndKeepsTheNamedOne(GameTestHelper h) {
        WayfolkTests.furnishesWorkshopFromItsLayout(h, Items.FURNACE);
    }

    @GameTest(template = "empty16", timeoutTicks = 1800, batch = "ordinary_workshop_light")
    public static void workshopCraftsOrdinaryLightAndKeepsTheNamedTorch(GameTestHelper h) {
        WayfolkTests.furnishesWorkshopFromItsLayout(h, Items.TORCH);
    }
}
