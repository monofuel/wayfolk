package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.FurnaceBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_furnace_input_custody")
@PrefixGameTestTemplate(false)
public final class FurnaceInputCustodyTests {
    @GameTest(template = "empty16", timeoutTicks = 2500, batch = "cold_protected_ore")
    public static void protectedInputCannotStartAnOrdinaryBatch(GameTestHelper h) throws Exception {
        runCase(h, false);
    }

    @GameTest(template = "empty16", timeoutTicks = 2500, batch = "resumed_protected_ore")
    public static void protectedInputCannotRestartFueling(GameTestHelper h) throws Exception {
        runCase(h, true);
    }

    private static void runCase(GameTestHelper h, boolean resume) throws Exception {
        WayfolkTests.floor(h);
        var furnacePos = new BlockPos(6, 1, 5);
        var metalsPos = new BlockPos(5, 1, 7);
        var ownerPos = new BlockPos(8, 1, 7);
        h.setBlock(furnacePos, Blocks.FURNACE);
        h.setBlock(metalsPos, Blocks.CHEST);
        h.setBlock(ownerPos, Blocks.CHEST);
        var furnace = (FurnaceBlockEntity) h.getBlockEntity(furnacePos);
        var ownerStock = (Container) h.getBlockEntity(ownerPos);
        var named = new ItemStack(Items.RAW_IRON, 2);
        named.setHoverName(Component.literal("Keep this ore"));
        furnace.setItem(0, named.copy());
        ownerStock.setItem(0, new ItemStack(Items.RAW_IRON, 2));
        String policy = Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")) + "\n" + """
            jobs.register('furnace_input_fixture',function()
              local ok,why=runChore('smelt_metals',64)
              memory.set('furnace_input_result',ok and 'done' or tostring(why))
              return ok,why
            end)
            function update()
              if tasks.current() then tasks.step() end
            end
            """;
        String name = WayfolkTests.spawn(h, new BlockPos(5, 1, 5), policy);
        var folk = Folks.get(name);
        folk.getInventory().setItem(0, new ItemStack(Items.COAL, 2));
        BlockPos at = h.absolutePos(furnacePos);
        String location = "{x=%d,y=%d,z=%d}".formatted(at.getX(), at.getY(), at.getZ());
        String blockedBatch = "local b=memory.get('metal_batch');return b and b.remaining==2 and b.inputRemaining==0"
            + " and b.fuelRemaining==1 and b.collected==0 and memory.get('__transfer')==nil";
        String setup = WayfolkTests.chestRegistration(h, "metals", metalsPos)
            + "memory.set('furnace'," + location + ");"
            + (resume ? "memory.set('metal_batch',{furnace=" + location
                + ",input='raw_iron',output='iron_ingot',remaining=2,inputRemaining=0,fuel='coal',fuelRemaining=1,collected=0});" : "")
            + "jobs.start('furnace_input_fixture')";
        h.runAfterDelay(3, () -> h.assertTrue(!WayfolkTests.lua(name, setup).startsWith("error:"), "furnace fixture could not start"));
        boolean[] reload = {false}, restoredOrdinaryInput = {false};
        int oldGeneration = ReloadCoordinator.generation();
        h.onEachTick(() -> {
            if (restoredOrdinaryInput[0]) return;
            if (!ItemStack.matches(furnace.getItem(0), named)) {
                h.fail("ordinary upkeep smelted protected furnace input");
            }
            String result = WayfolkTests.lua(name, "memory.get('furnace_input_result')");
            if (!result.contains("custom or unverified input")) return;
            h.assertTrue(furnace.getItem(1).isEmpty() && furnace.getItem(2).isEmpty()
                    && WayfolkTests.count(name, Items.COAL) == 2,
                "the refusal spent fuel or collected protected output");
            String receipt = resume ? blockedBatch : "return memory.get('metal_batch')==nil and memory.get('__transfer')==nil";
            h.assertTrue("true".equals(WayfolkTests.lua(name, receipt)), "blocked furnace custody changed");
            if (!reload[0]) {
                h.getLevel().getServer().saveEverything(true, false, true);
                ReloadCoordinator.request("native");
                reload[0] = true;
                return;
            }
            if (ReloadCoordinator.generation() <= oldGeneration) return;
            // An isolated owner's legitimate removal and replacement, after verifying refusal.
            ownerStock.setItem(1, furnace.removeItemNoUpdate(0));
            furnace.setItem(0, ownerStock.removeItemNoUpdate(0));
            restoredOrdinaryInput[0] = true;
            WayfolkTests.lua(name, "memory.set('furnace_input_result',nil);jobs.start('furnace_input_fixture')");
        });
        h.succeedWhen(() -> {
            h.assertTrue(restoredOrdinaryInput[0] && WayfolkTests.reloaded(h, folk, oldGeneration), "protected input recovery pending");
            h.assertTrue("done".equals(WayfolkTests.lua(name, "memory.get('furnace_input_result')")), "ordinary smelting pending");
            h.assertTrue(ItemStack.matches(ownerStock.getItem(1), named) && furnace.getItem(0).isEmpty()
                    && furnace.getItem(2).isEmpty() && WayfolkTests.stored(h, metalsPos, Items.IRON_INGOT) == 2
                    && WayfolkTests.count(name, Items.COAL) == 1 && WayfolkTests.count(name, Items.IRON_INGOT) == 0,
                "ordinary smelting did not conserve iron, fuel and named input");
            h.assertTrue("true".equals(WayfolkTests.lua(name, "return memory.get('metal_batch')==nil and memory.get('__transfer')==nil")),
                "finished furnace custody remained pending");
            System.out.println("PASS protected furnace input survived refusal and reload; two ordinary ingots stored after legitimate replacement; resume=" + resume);
            WayfolkTests.despawn(h, name);
        });
    }
}
