package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.CropBlock;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_existing_farm_upkeep")
@PrefixGameTestTemplate(false)
public class ExistingFarmUpkeepTests {
    @GameTest(template = "empty16", timeoutTicks = 2400)
    public static void tendsAnExistingFarmWithoutAHouseOrRegisteredStorage(GameTestHelper h) {
        tendFarm(h, false);
    }

    @GameTest(template = "empty16", timeoutTicks = 2400, batch = "farm_seed_slot")
    public static void leavesNamedSeedInTheChangedPlacementSlot(GameTestHelper h) {
        tendFarm(h, true);
    }

    private static void tendFarm(GameTestHelper h, boolean swapSeeds) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated world");
        WayfolkTests.floor(h);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        var water = new BlockPos(8, 0, 6);
        var gap = new BlockPos(8, 1, 7);
        var chest = new BlockPos(3, 1, 7);
        var ripe = Blocks.WHEAT.defaultBlockState().setValue(CropBlock.AGE, 7);
        h.setBlock(water, Blocks.WATER);
        h.setBlock(8, 1, 8, Blocks.TORCH);
        h.setBlock(chest, Blocks.CHEST);
        for (int x = 7; x <= 9; x++) h.setBlock(x, 0, 7, Blocks.FARMLAND);
        var stock = (Container) h.getBlockEntity(chest);
        stock.setItem(0, new ItemStack(Items.WHEAT, 64));
        stock.setItem(1, new ItemStack(Items.WHEAT, 64));
        var owner = NewOwnerWoodTests.player(h, "TendFarm", new BlockPos(5, 1, 10));
        var start = new BlockPos(5, 1, 7);
        var position = h.absolutePos(new BlockPos(7, 1, 7));
        var actor = owner.getUUID().toString();
        var policy = OrdinaryCraftSupplyTests.requestPolicy("maintain_base", "{}") + """
            chooseHomesteadChore=function(options)
              if options.farm then return 'farm' end
              return nativeRoutineChore(options)
            end
            """;
        if (swapSeeds) {
            policy += """
                local previousUse=use
                use=function()
                  if me.look and me.look.block=='farmland' and not memory.get('fixture_seed_window') then
                    memory.set('fixture_seed_window',true)
                    waitTicks(2)
                  end
                  return previousUse()
                end
                local interact=interactBlock
                interactBlock=function(action,x,y,z,details)
                  if action=='placeOrdinaryBlock' and details.placement.item=='wheat_seeds' and
                      not memory.get('fixture_seed_window') then
                    memory.set('fixture_seed_window',true)
                    waitTicks(2)
                  end
                  return interact(action,x,y,z,details)
                end
                """;
        }
        var name = WayfolkTests.spawn(h, start, policy);
        var inventory = Folks.get(name).getInventory();
        inventory.setItem(0, new ItemStack(Items.WHEAT_SEEDS, 8));
        var namedSeeds = new ItemStack(Items.WHEAT_SEEDS, 2);
        namedSeeds.setHoverName(Component.literal("Keep the named wheat seeds"));
        if (swapSeeds) inventory.setItem(7, namedSeeds.copy());
        boolean[] swapped = {false};
        h.runAfterDelay(5, () -> {
            h.setBlock(7, 1, 7, ripe);
            h.setBlock(9, 1, 7, ripe);
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                memory.set('farm',{x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d})
                return true
                """.formatted(position.getX(), position.getX() + 2, position.getZ(), position.getZ(), position.getY() - 1))),
                "the existing farm footprint was not recorded");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(),
                "Please tend the existing farm and keep the base supplied.", actor);
        });
        if (swapSeeds) {
            h.onEachTick(() -> {
                if (!swapped[0] && "true".equals(WayfolkTests.lua(name,"memory.get('fixture_seed_window')==true"))) {
                    var ordinary = inventory.getItem(0);
                    h.assertTrue(ordinary.is(Items.WHEAT_SEEDS) && ordinary.getCount()==8 && !ordinary.hasTag()
                        && ItemStack.matches(inventory.getItem(7),namedSeeds), "fixture did not reach the selected ordinary seed");
                    inventory.setItem(0,namedSeeds.copy());
                    inventory.setItem(7,ordinary);
                    swapped[0] = true;
                }
                if (swapped[0]) h.assertTrue(ItemStack.matches(inventory.getItem(0),namedSeeds),
                    "planting consumed or replaced the named stack in the selected slot");
            });
        }
        h.succeedWhen(() -> {
            var status = WayfolkTests.lua(name, "memory.get('homestead_status')");
            if (status.contains("need a house") || status.contains("designated wood chest")) {
                h.fail("the accepted farm chore was blocked by storage setup: " + status);
            }
            h.assertBlockPresent(Blocks.WHEAT, gap);
            int ordinarySeeds = inventory.items.stream().filter(stack -> stack.is(Items.WHEAT_SEEDS) && !stack.hasTag())
                .mapToInt(ItemStack::getCount).sum();
            h.assertTrue(ordinarySeeds == 7 && (!swapSeeds || swapped[0])
                && WayfolkTests.stored(h, chest, Items.WHEAT) == 128
                && h.getBlockState(new BlockPos(7, 1, 7)).equals(ripe)
                && h.getBlockState(new BlockPos(9, 1, 7)).equals(ripe),
                "routine upkeep did not replant exactly one gap and preserve the stocked farm");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                return memory.get('job')=='homestead' and not memory.get('house')
                  and #((memory.get('storage') or {}).wood or {})==0 and #((memory.get('storage') or {}).food or {})==0
                  and #(memory.get('shared_storage') or {})==0
                """)), "routine upkeep depended on a house or chest registration");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
        });
    }
}
