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
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.FurnaceBlock;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_smelt_unknown_sources")
@PrefixGameTestTemplate(false)
public class UnknownSmeltSupplyTests {
    @GameTest(template = "empty64x16", timeoutTicks = 4000, batch = "requested_smelt_delivery")
    public static void processesOnlyTheRequestedIronAndDeliversToItsLabel(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires a disposable test world");
        WayfolkTests.floor(h);
        for (int x = 2; x <= 36; x++) for (int z = 3; z <= 9; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            h.setBlock(x, 9, z, Blocks.BEDROCK);
            for (int y = 1; y < 9; y++) h.setBlock(x, y, z, Blocks.AIR);
        }
        var ore = new BlockPos(33, 1, 7);
        var furnace = new BlockPos(7, 1, 6);
        var target = new BlockPos(8, 1, 8);
        var other = new BlockPos(5, 1, 8);
        h.setBlock(ore, Blocks.CHEST);
        h.setBlock(furnace, Blocks.FURNACE);
        h.setBlock(target, Blocks.CHEST);
        h.setBlock(other, Blocks.CHEST);
        NewOwnerWoodTests.label(h, target, "Iron Order");
        NewOwnerWoodTests.label(h, other, "Metals & Fuel");
        var supplies = (Container) h.getBlockEntity(ore);
        var namedOre = new ItemStack(Items.RAW_IRON, 2);
        namedOre.setHoverName(Component.literal("Keep this raw iron"));
        supplies.setItem(0, namedOre.copy());
        supplies.setItem(1, new ItemStack(Items.RAW_IRON, 7));
        var namedIngot = new ItemStack(Items.IRON_INGOT, 2);
        namedIngot.setHoverName(Component.literal("Keep these ingots"));
        ((Container) h.getBlockEntity(other)).setItem(0, namedIngot.copy());

        var owner = NewOwnerWoodTests.player(h, "SmeltOrder", new BlockPos(3, 1, 4));
        var recipient = owner.getUUID().toString();
        var name = WayfolkTests.spawn(h, new BlockPos(3, 1, 6), OrdinaryCraftSupplyTests.requestPolicy(
            "smelt_iron", "{items={{item='iron_ingot',count=3}},name='Iron Order'}"));
        var actor = Folks.get(name);
        actor.getInventory().setItem(0, new ItemStack(Items.RAW_IRON, 4));
        actor.getInventory().setItem(1, new ItemStack(Items.COAL));
        var position = h.absolutePos(furnace);
        String message = "Smelt three iron ingots from the raw iron and put them in Iron Order.";
        h.runAfterDelay(5, () -> {
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                memory.set('furnace',{x=%d,y=%d,z=%d})
                local due=tick+90000
                memory.set('requests',{{id=900,kind='mine_ore',status='blocked',retryAt=due,retryClockTick=due,
                    retryClock=wallClock()+5000,blockedAt=tick,recipient='00000000-0000-0000-0000-000000000043',
                    item='raw_iron',family='iron',count=4,minedBlocks=4,yield={raw_iron=4},stored={},original={}}})
                return true
                """.formatted(position.getX(), position.getY(), position.getZ()))), "failed to establish the existing furnace and retained ore");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), message, recipient);
        });

        int generation = ReloadCoordinator.generation();
        boolean[] reloaded = {false};
        h.onEachTick(() -> {
            if (reloaded[0] || !h.getBlockState(furnace).getValue(FurnaceBlock.LIT)
                || WayfolkTests.stored(h, furnace, Items.RAW_IRON) == 0) return;
            server.saveEverything(true, false, true);
            h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "native reload was refused");
            reloaded[0] = true;
        });

        h.succeedWhen(() -> {
            String state = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status");
            if (state.equals("blocked")) h.fail("accepted smelt blocked: "
                + WayfolkTests.lua(name, "return memory.get('requests')[2].error")
                + "; raw=" + supplies.getItem(1).getCount() + "; delivered=" + WayfolkTests.stored(h, target, Items.IRON_INGOT));
            h.assertTrue(state.equals("done"), "the requested batch is still underway");
            h.assertTrue(reloaded[0] && WayfolkTests.reloaded(h, actor, generation), "reload did not commit during the batch");
            h.assertTrue(ItemStack.matches(supplies.getItem(0), namedOre) && supplies.getItem(1).getCount() == 4
                && WayfolkTests.stored(h, target, Items.IRON_INGOT) == 3 && WayfolkTests.stored(h, other, Items.IRON_INGOT) == 2
                && ItemStack.matches(((Container) h.getBlockEntity(other)).getItem(0), namedIngot)
                && WayfolkTests.count(name, Items.RAW_IRON) == 4 && WayfolkTests.count(name, Items.IRON_INGOT) == 0
                && WayfolkTests.count(name, Items.COAL) == 0 && WayfolkTests.stored(h, furnace, Items.IRON_INGOT) == 0
                && WayfolkTests.stored(h, furnace, Items.RAW_IRON) == 0,
                "the named destination, ore debit, fuel or protected stacks changed");
            var delivery = h.absolutePos(target);
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local other,r=table.unpack(memory.get('requests'))
                local d=r.destination
                return r.actor=='%s' and r.recipient=='%s' and r.source.text=='%s'
                  and r.requestedCount==3 and r.requestedDestination=='Iron Order'
                  and r.delivered==3 and d.x==%d and d.y==%d and d.z==%d
                  and other.id==900 and other.status=='blocked' and other.yield.raw_iron==4
                  and other.retryClock>wallClock() and #((memory.get('storage') or {}).metals or {})==0
                  and memory.get('metal_batch')==nil and memory.get('__transfer')==nil
                """.formatted(recipient, recipient, message, delivery.getX(), delivery.getY(), delivery.getZ()))),
                "the original request or unrelated mining custody changed");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
        });
    }

    @GameTest(template = "empty64x16", timeoutTicks = 1200, batch = "requested_smelt_missing_target")
    public static void doesNotStartSmeltingForAMissingNamedChest(GameTestHelper h) {
        WayfolkTests.floor(h);
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires a disposable test world");
        var furnace = new BlockPos(6, 1, 5);
        var other = new BlockPos(7, 1, 7);
        h.setBlock(furnace, Blocks.FURNACE);
        h.setBlock(other, Blocks.CHEST);
        NewOwnerWoodTests.label(h, other, "Metals & Fuel");
        var owner = NewOwnerWoodTests.player(h, "MissingChest", new BlockPos(5, 1, 7));
        var actor = owner.getUUID().toString();
        String name = WayfolkTests.spawn(h, new BlockPos(5, 1, 5), OrdinaryCraftSupplyTests.requestPolicy(
            "smelt_iron", "{items={{item='iron_ingot',count=2}},name='Absent Ore Chest'}"));
        Folks.get(name).getInventory().setItem(0, new ItemStack(Items.RAW_IRON, 2));
        Folks.get(name).getInventory().setItem(1, new ItemStack(Items.COAL));
        var point = h.absolutePos(furnace);
        h.runAfterDelay(5, () -> {
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                memory.set('furnace',{x=%d,y=%d,z=%d})
                return true
                """.formatted(point.getX(), point.getY(), point.getZ()))), "fixture furnace setup failed");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(),
                "Smelt two iron ingots and put them in Absent Ore Chest.", actor);
        });
        h.succeedWhen(() -> {
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=(memory.get('requests') or {})[1]
                return r and r.status=='blocked' and r.requestedCount==2 and r.delivered==0
                  and r.requestedDestination=='Absent Ore Chest' and r.error:find('Absent Ore Chest',1,true)~=nil
                  and memory.get('metal_batch')==nil and memory.get('__transfer')==nil
                """)), "the request did not retain the real missing destination");
            h.assertTrue(WayfolkTests.count(name, Items.RAW_IRON) == 2 && WayfolkTests.count(name, Items.COAL) == 1
                && !h.getBlockState(furnace).getValue(FurnaceBlock.LIT)
                && ((Container) h.getBlockEntity(furnace)).isEmpty()
                && ((Container) h.getBlockEntity(other)).isEmpty(), "an absent named target caused a debit or deposit");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
        });
    }
}
