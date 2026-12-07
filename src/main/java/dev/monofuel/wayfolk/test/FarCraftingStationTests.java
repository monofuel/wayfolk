package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_far_crafting_table")
@PrefixGameTestTemplate(false)
public final class FarCraftingStationTests {
    @GameTest(template = "empty64x16", timeoutTicks = 3400)
    public static void craftsAtTheFarLoadedTableAndDeliversTheOriginalPick(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        WayfolkTests.floor(h);
        for (int x = 16; x <= 44; x++) {
            for (int z = 3; z <= 11; z++) {
                h.setBlock(x, 0, z, Blocks.STONE);
                for (int y = 1; y <= 3; y++) h.setBlock(x, y, z, Blocks.AIR);
            }
        }

        var workstationCell = new BlockPos(40, 1, 6);
        var chestCell = new BlockPos(7, 1, 10);
        h.setBlock(workstationCell, Blocks.CRAFTING_TABLE);
        h.setBlock(chestCell, Blocks.CHEST);
        NewOwnerWoodTests.label(h, chestCell, "Tool Order");
        var chest = (Container) h.getBlockEntity(chestCell);
        var keepsake = new ItemStack(Items.STONE_PICKAXE);
        keepsake.setHoverName(Component.literal("Keep this pick"));
        chest.setItem(0, keepsake.copy());

        var workstation = h.absolutePos(workstationCell);
        var owner = NewOwnerWoodTests.player(h, "FarTableOwner", new BlockPos(4, 1, 8));
        var actor = owner.getUUID().toString();
        var policy = OrdinaryCraftSupplyTests.requestPolicy("craft_items",
            "{items={{item='iron_pickaxe',count=1}},name='Tool Order'}") + """
            local craft=craftRecipe
            craftRecipe=function(recipe,item,use)
              if item=='iron_pickaxe' then
                local station=memory.get('crafting_table')
                if station and station.x==%d and station.y==%d and station.z==%d
                    and distanceTo(station.x+.5,station.z+.5)<=3 and math.abs(me.y-station.y)<1 then
                  memory.set('fixture_reached_far_station',true)
                end
              end
              return craft(recipe,item,use)
            end
            """.formatted(workstation.getX(), workstation.getY(), workstation.getZ());
        var name = WayfolkTests.spawn(h, new BlockPos(7, 1, 6), policy);
        var folk = Folks.get(name);
        folk.getInventory().setItem(0, new ItemStack(Items.IRON_INGOT, 3));
        folk.getInventory().setItem(1, new ItemStack(Items.STICK, 2));
        var named = new ItemStack(Items.IRON_INGOT);
        named.setHoverName(Component.literal("Reserved iron"));
        folk.getInventory().setItem(2, named.copy());

        h.runAfterDelay(8, () -> {
            h.assertTrue(folk.blockPosition().distSqr(workstation) > 24 * 24, "table was inside the old discovery range");
            h.assertTrue(h.getLevel().getChunkSource().getChunkNow(workstation.getX() >> 4, workstation.getZ() >> 4) != null,
                "far table is not resident");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(),
                "Make one iron pickaxe and put it in the Tool Order chest.", actor);
        });
        h.succeedWhen(() -> {
            var status = WayfolkTests.lua(name, """
                local r=(memory.get('requests') or {})[1]
                return r and (r.status..':'..tostring(r.error)) or 'not admitted'
                """);
            h.assertTrue("true".equals(WayfolkTests.lua(name, "return memory.get('fixture_reached_far_station') or false")),
                "the accepted craft did not reach the observed far table: " + status);
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=(memory.get('requests') or {})[1]
                return r and r.status=='done' and r.recipient=='%s' and r.outputs[1].item=='iron_pickaxe'
                  and r.outputs[1].count==1 and r.outputs[1].delivered==1
                """.formatted(actor))), "original private pickaxe goal or receipt changed");
            int delivered = 0;
            for (int slot = 0; slot < chest.getContainerSize(); slot++) {
                var stack = chest.getItem(slot);
                if (stack.is(Items.IRON_PICKAXE)) delivered += stack.getCount();
            }
            h.assertTrue(delivered == 1 && ItemStack.matches(keepsake, chest.getItem(0)), "wrong physical delivery at Tool Order");
            h.assertTrue(WayfolkTests.count(name, Items.IRON_INGOT) == 1 && WayfolkTests.count(name, Items.STICK) == 0
                && ItemStack.matches(named, folk.getInventory().getItem(2)), "ordinary recipe did not preserve the named ingot");
            h.assertTrue(h.getBlockState(workstationCell).is(Blocks.CRAFTING_TABLE), "existing far table was changed");
            WayfolkTests.despawn(h, name);
        });
    }
}
