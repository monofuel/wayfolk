package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_furnace_stock")
@PrefixGameTestTemplate(false)
public class FurnaceStockTests {
    @GameTest(template = "empty64x16", timeoutTicks = 1800, batch = "furnace_stock_ready")
    public static void furnishedWorkshopDoesNotTriggerStoneTrip(GameTestHelper h) throws Exception {
        planUpkeep(h, true, false);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 1800, batch = "furnace_stock_missing")
    public static void missingFurnaceStillChecksSharedStone(GameTestHelper h) throws Exception {
        planUpkeep(h, false, false);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 1800, batch = "furnace_stock_outbound")
    public static void readsNearbySuppliesBeforeLeavingForTimber(GameTestHelper h) throws Exception {
        planUpkeep(h, true, true);
    }

    private static void planUpkeep(GameTestHelper h, boolean hasFurnace, boolean distantWood) throws Exception {
        for (int x = 0; x < 64; x++) for (int z = 0; z < 16; z++) h.setBlock(x, 0, z, Blocks.STONE);
        var near = new BlockPos(4, 1, 8);
        var distant = new BlockPos(44, 1, 8);
        var furnace = new BlockPos(5, 1, 10);
        h.setBlock(near, Blocks.CHEST);
        h.setBlock(distant, Blocks.CHEST);
        if (hasFurnace) h.setBlock(furnace, Blocks.FURNACE);
        var supplies = (ChestBlockEntity) h.getBlockEntity(near);
        var remoteSupplies = (ChestBlockEntity) h.getBlockEntity(distant);
        var wood = distantWood ? remoteSupplies : supplies;
        wood.setItem(0, new ItemStack(Items.OAK_LOG, 64));
        wood.setItem(1, new ItemStack(Items.OAK_PLANKS, 32));
        supplies.setItem(2, new ItemStack(Items.TORCH, 32));
        supplies.setItem(3, new ItemStack(Items.WHEAT_SEEDS, 8));
        supplies.setItem(4, new ItemStack(Items.COAL, 8));
        supplies.setItem(5, new ItemStack(Items.WHEAT, 64));
        supplies.setItem(6, new ItemStack(Items.WHEAT, 64));
        if (!distantWood) remoteSupplies.setItem(0, new ItemStack(Items.COBBLESTONE, 8));

        String policy = Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        String name = WayfolkTests.spawn(h, new BlockPos(4, 1, 7), policy + "\n" + """
            bestTool=function() return {item='iron_axe'} end
            tools.upkeepNeeds=function() return {},'healthy test tools' end
            survival.needsSupplies=function() return false end
            jobs.register('stock_test',function()
              local logs,choice,reason=observeBaseWork()
              memory.set('stock_test_result',tostring(logs)..','..tostring(choice)..','..tostring(reason))
              return true
            end)
            function update() tasks.step() end
            """);
        var bot = Folks.get(name);
        Vec3 start = bot.position();
        double[] furthest = {0};
        boolean[] started = {false};
        h.onEachTick(() -> {
            furthest[0] = Math.max(furthest[0], bot.position().distanceTo(start));
            if (started[0] || WayfolkTests.lua(name, "tick").startsWith("error:")) return;
            var at = h.absolutePos(furnace);
            var shared = h.absolutePos(near);
            var setup = "storage.registerShared({x=" + shared.getX() + ",y=" + shared.getY() + ",z=" + shared.getZ() + "},'authorized supplies');"
                + WayfolkTests.chestRegistration(h, distantWood ? "wood" : "stone", distant)
                + "memory.set('storage_labeled',true);"
                + "memory.set('storage_label_style','wall');memory.set('drop_off',{state='complete'});"
                + "memory.set('settlement',{schema=1,buildings={workshop={state='complete'},storage_shed={state='complete'}},roads={}});"
                + (hasFurnace ? "memory.set('furnace',{x=" + at.getX() + ",y=" + at.getY() + ",z=" + at.getZ() + "});" : "")
                + "jobs.start('stock_test')";
            h.assertTrue(!WayfolkTests.lua(name, setup).startsWith("error:"), "upkeep planning setup failed");
            started[0] = true;
        });
        h.succeedWhen(() -> {
            String result = WayfolkTests.lua(name, "memory.get('stock_test_result')");
            h.assertTrue("64,wait,nil".equals(result), "upkeep plan: " + result);
            if (distantWood) {
                h.assertTrue(bot.onGround() && furthest[0] > 20 && bot.position().distanceTo(start) > 20,
                    "planning retraced the timber route to read supplies that were in range at departure");
            } else {
                h.assertTrue(hasFurnace ? furthest[0] < 0.3 : furthest[0] > 20 && bot.onGround(),
                    "incorrect travel for furnace present=" + hasFurnace + ": " + furthest[0]);
                h.assertTrue(WayfolkTests.stored(h, distant, Items.COBBLESTONE) == 8, "planning moved stone");
            }
            h.assertTrue(WayfolkTests.stored(h, distantWood ? distant : near, Items.OAK_LOG) == 64
                && WayfolkTests.stored(h, near, Items.COAL) == 8, "upkeep planning moved supplies");
            System.out.println("PASS upkeep stock planning: furnace=" + hasFurnace + ", distantWood=" + distantWood
                + ", furthest=" + furthest[0] + ", final=" + bot.position().distanceTo(start));
            WayfolkTests.despawn(h, name);
        });
    }
}
