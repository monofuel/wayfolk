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
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_forestry_debt")
@PrefixGameTestTemplate(false)
public final class ForestryDebtTests {
    @GameTest(template = "empty16", timeoutTicks = 2000, batch = "forestry_replacement_targeted")
    public static void replantABlockedStumpOnObservedGround(GameTestHelper h) {
        ForestryRecoveryTests.blockedStumpGetsObservedSafeReplacement(h);
    }

    @GameTest(template = "empty16", timeoutTicks = 3000, batch = "forestry_named_felling")
    public static void namedSaplingAloneDoesNotEnableFelling(GameTestHelper h) {
        ForestryRecoveryTests.missingSaplingsPreventUnrenewedFelling(h, true);
    }

    @GameTest(template = "empty16", timeoutTicks = 1600, batch = "forestry_payable_stump")
    public static void spendsPlantingAttemptOnTheStumpWithOrdinaryStock(GameTestHelper h) {
        WayfolkTests.floor(h);
        BlockPos oak = new BlockPos(8, 1, 7);
        BlockPos spruce = new BlockPos(8, 1, 10);
        h.setBlock(oak.below(), Blocks.GRASS_BLOCK);
        h.setBlock(spruce.below(), Blocks.GRASS_BLOCK);
        String fixture = """
            jobs.register('one_stump_fixture', function()
              local _,_,planted=forestry.settle('current trip',1)
              memory.set('one_stump_planted',planted)
              return true
            end)
            function update() if tasks.current() then tasks.step() end end
            """;
        String name = WayfolkTests.spawn(h, new BlockPos(6, 1, 9), fixture);
        var folk = Folks.get(name);
        var named = new ItemStack(Items.OAK_SAPLING);
        named.setHoverName(Component.literal("Keep this oak sapling"));
        folk.getInventory().setItem(0, named.copy());
        folk.getInventory().setItem(1, new ItemStack(Items.SPRUCE_SAPLING));
        h.runAfterDelay(3, () -> {
            String records = owed(h.absolutePos(oak)).replace("species='spruce'", "species='oak'")
                + "," + owed(h.absolutePos(spruce));
            String result = WayfolkTests.lua(name, "memory.set('planted_trees',{" + records + "}); jobs.start('one_stump_fixture')");
            h.assertTrue(!result.startsWith("error:"), "could not start the single-attempt planting job");
        });
        h.succeedWhen(() -> {
            String planted = WayfolkTests.lua(name, "memory.get('one_stump_planted')");
            h.assertTrue(!planted.equals("nil"), "single-attempt planting job still pending");
            if (!planted.equals("1")) h.fail("one planting attempt completed with " + planted + " plantings");
            h.assertBlockPresent(Blocks.AIR, oak);
            h.assertBlockPresent(Blocks.SPRUCE_SAPLING, spruce);
            h.assertTrue(ItemStack.matches(folk.getInventory().getItem(0), named)
                    && WayfolkTests.count(name, Items.SPRUCE_SAPLING) == 0,
                "single planting changed named custody or failed to consume exactly one spruce sapling");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local pending,filled
                for _,r in ipairs(forestry.records()) do
                  if r.species=='oak' and r.state=='owed' and r.retryAt==nil then pending=true end
                  if r.species=='spruce' and r.state=='planted' then filled=true end
                end
                return pending and filled and memory.get('forestry_ledger').total.planted==1
                """)), "one real placement did not match both saved stump outcomes");
            WayfolkTests.despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 2500)
    public static void repayOldStumpsWithOrdinarySaplings(GameTestHelper h) throws Exception {
        WayfolkTests.floor(h);
        BlockPos wood = new BlockPos(4, 1, 8);
        BlockPos first = new BlockPos(8, 1, 7);
        BlockPos second = new BlockPos(8, 1, 10);
        h.setBlock(first.below(), Blocks.GRASS_BLOCK);
        h.setBlock(second.below(), Blocks.GRASS_BLOCK);
        h.setBlock(wood, Blocks.CHEST);
        Container stock = (Container) h.getBlockEntity(wood);
        var namedStore = new ItemStack(Items.SPRUCE_SAPLING, 2);
        namedStore.setHoverName(Component.literal("Keep shared display saplings"));
        var namedCarried = new ItemStack(Items.SPRUCE_SAPLING);
        namedCarried.setHoverName(Component.literal("Keep my sapling"));
        stock.setItem(0, namedStore.copy());
        stock.setItem(1, new ItemStack(Items.SPRUCE_SAPLING, 3));
        String policy = Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")) + "\n" + """
            jobs.register('forestry_debt_fixture',function()
              local ok,why=runChore('replant',64)
              memory.set('forestry_debt_result',ok and 'done' or tostring(why))
              return ok,why
            end)
            function update()
              if tasks.current() then tasks.step() end
            end
            """;
        String name = WayfolkTests.spawn(h, new BlockPos(5, 1, 8), policy);
        var folk = Folks.get(name);
        folk.getInventory().setItem(0, namedCarried.copy());
        h.runAfterDelay(3, () -> {
            String setup = WayfolkTests.legacyChestHint(h, "wood", wood)
                + "memory.set('planted_trees',{" + owed(h.absolutePos(first)) + "," + owed(h.absolutePos(second)) + "});"
                + "jobs.start('forestry_debt_fixture')";
            h.assertTrue(!WayfolkTests.lua(name, setup).startsWith("error:"), "forestry fixture could not start");
        });
        int oldGeneration = ReloadCoordinator.generation();
        boolean[] reload = {false};
        h.onEachTick(() -> {
            if ("done".equals(WayfolkTests.lua(name, "memory.get('forestry_debt_result')"))
                    && (!ItemStack.matches(folk.getInventory().getItem(0), namedCarried)
                        || !ItemStack.matches(stock.getItem(0), namedStore))) {
                h.fail("ordinary replant consumed or moved named saplings");
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue("done".equals(WayfolkTests.lua(name, "memory.get('forestry_debt_result')")), "replant still pending");
            h.assertTrue(ItemStack.matches(folk.getInventory().getItem(0), namedCarried)
                    && ItemStack.matches(stock.getItem(0), namedStore),
                "ordinary replant consumed or moved named saplings");
            if (!reload[0]) {
                h.getLevel().getServer().saveEverything(true, false, true);
                ReloadCoordinator.request("native");
                reload[0] = true;
            }
            h.assertTrue(WayfolkTests.reloaded(h, folk, oldGeneration), "native reload still pending");
            h.assertBlockPresent(Blocks.SPRUCE_SAPLING, first);
            h.assertBlockPresent(Blocks.SPRUCE_SAPLING, second);
            h.assertTrue(stock.getItem(1).is(Items.SPRUCE_SAPLING) && stock.getItem(1).getCount() == 1
                    && WayfolkTests.count(name, Items.SPRUCE_SAPLING) == 1,
                "ordinary sapling consumption or carried custody was incorrect");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local records=forestry.records()
                local tally=memory.get('forestry_ledger')
                return #records==2 and records[1].state=='planted' and records[2].state=='planted'
                  and tally.total.planted==2 and tally.total.felled==nil and memory.get('__transfer')==nil
                """)), "old planting debt was not settled exactly once");
            System.out.println("PASS repaid two old stumps with ordinary saplings; shared and carried named stacks retained after save and native reload");
            WayfolkTests.despawn(h, name);
        });
    }

    private static String owed(BlockPos cell) {
        return "{x=%d,y=%d,z=%d,species='spruce',pass='earlier wood trip',state='owed'}"
            .formatted(cell.getX(), cell.getY(), cell.getZ());
    }
}
