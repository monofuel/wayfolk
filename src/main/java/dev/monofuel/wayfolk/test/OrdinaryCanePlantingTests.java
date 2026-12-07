package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.Container;
import net.minecraft.world.entity.player.Inventory;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_ordinary_cane_planting")
@PrefixGameTestTemplate(false)
public final class OrdinaryCanePlantingTests {
    private enum Shore { NEAR, DRAINED, FAR, PAGED }

    @GameTest(template = "empty64x16", timeoutTicks = 6000)
    public static void plantsTwoFromLoadedUnlabeledStock(GameTestHelper h) {
        exercisePlanting(h, Shore.NEAR);
    }

    @GameTest(templateNamespace = "wayfolk_cane_support_change", template = "empty64x16", timeoutTicks = 6000)
    public static void losingWaterKeepsTheOriginalCaneRequestAndReportsTheCause(GameTestHelper h) {
        exercisePlanting(h, Shore.DRAINED);
    }

    @GameTest(templateNamespace = "wayfolk_loaded_cane_shore", template = "empty64x16", timeoutTicks = 6000)
    public static void plantsTheOriginalTwoAtAGenuinelyLoadedFarShore(GameTestHelper h) {
        exercisePlanting(h, Shore.FAR);
    }

    @GameTest(templateNamespace = "wayfolk_cane_shore_pages", template = "empty64x16", timeoutTicks = 6000)
    public static void plantsBeyondTheNearerStoneLinedPond(GameTestHelper h) {
        exercisePlanting(h, Shore.PAGED);
    }

    private static void exercisePlanting(GameTestHelper h, Shore shore) {
        boolean removeWater = shore == Shore.DRAINED;
        boolean farWater = shore == Shore.FAR || shore == Shore.PAGED;
        boolean realModel = !removeWater && !farWater && "1".equals(System.getenv("WAYFOLK_TEST_REAL_CANE"));
        boolean swapCane = !realModel && !removeWater;
        if (realModel) h.onEachTick(() -> java.util.concurrent.locks.LockSupport.parkNanos(50_000_000L));
        WayfolkTests.floor(h);
        for (int x = 16; x <= (farWater ? 49 : 34); x++) for (int z = 3; z <= 9; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            h.setBlock(x, 9, z, Blocks.BEDROCK);
            for (int y = 1; y <= 8; y++) h.setBlock(x, y, z, Blocks.AIR);
        }
        var water = new BlockPos(farWater ? 40 : 9, 0, 6);
        h.setBlock(water.below(), Blocks.STONE);
        h.setBlock(water, Blocks.WATER);
        h.setBlock(water.east().below(), Blocks.STONE);
        h.setBlock(water.east(), Blocks.SAND);
        h.setBlock(water.south(), Blocks.GRASS_BLOCK);
        h.setBlock(water.north(), Blocks.DIRT);
        h.setBlock(water.west(), Blocks.STONE);
        if (shore == Shore.PAGED) {
            for (int x = 4; x <= 16; x++) for (int z = 0; z <= 7; z++) {
                boolean bank = x == 4 || x == 16 || z == 0 || z == 7;
                h.setBlock(x, -1, z, Blocks.STONE);
                h.setBlock(x, 0, z, bank ? Blocks.STONE : Blocks.WATER);
            }
        }
        var source = new BlockPos(32, 1, 6);
        h.setBlock(source, Blocks.CHEST);
        var supplies = (Container) h.getBlockEntity(source);
        var namedCane = new ItemStack(Items.SUGAR_CANE, 2);
        namedCane.setHoverName(Component.literal("Keep this named cane"));
        supplies.setItem(0, namedCane.copy());
        supplies.setItem(1, new ItemStack(Items.SUGAR_CANE, 3));
        var dry = water.south().south();
        h.setBlock(dry, Blocks.SAND);
        h.setBlock(dry.below(), Blocks.STONE);
        String policy = WayfolkTests.normalPolicy("wait");
        if (!realModel) policy += """
            local normalUpdate=update
            local pending
            agentTurn=function(key,_,_,actions)
              assert(actions.plant_sugar_cane)
              pending=key
              return true
            end
            function update()
              if pending then
                local key=pending;pending=nil
                on_agent_action(key,'plant_sugar_cane',{items={{item='sugar_cane',count=2}}})
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            """;
        if (swapCane) policy += """
            local previousUse=use
            use=function()
              local request=(memory.get('requests') or {})[1]
              if request and request.canePlan and not memory.get('fixture_cane_window') then
                for _,cell in ipairs(request.canePlan.cells) do
                  if cell.before then
                    memory.set('fixture_cane_window',true)
                    waitTicks(2)
                    break
                  end
                end
              end
              return previousUse()
            end
            local previousInteract=interactBlock
            interactBlock=function(action,x,y,z,args)
              if action=='placeOrdinaryBlock' and args.placement.item=='sugar_cane' and
                  not memory.get('fixture_cane_window') then
                memory.set('fixture_cane_window',true)
                waitTicks(2)
              end
              return previousInteract(action,x,y,z,args)
            end
            """;
        if (removeWater) policy += """
            local placeFromOrdinarySlot=placeOrdinaryAt
            placeOrdinaryAt=function(site,x,y,z,item,...)
              if item=='sugar_cane' and not memory.get('fixture_water_removed') then
                memory.set('fixture_cane_support_window',true)
                while not memory.get('fixture_water_removed') do coroutine.yield() end
              end
              return placeFromOrdinarySlot(site,x,y,z,item,...)
            end
            """;
        String name = WayfolkTests.spawn(h, new BlockPos(3, 1, 6), policy);
        var folk = Folks.get(name);
        var carried = folk.getInventory();
        boolean[] changedWater = {false};
        if (removeWater) h.onEachTick(() -> {
            if (changedWater[0] || !"true".equals(WayfolkTests.lua(name, "return memory.get('fixture_cane_support_window')"))) return;
            h.assertBlockPresent(Blocks.WATER, water);
            h.assertTrue(WayfolkTests.count(name, Items.SUGAR_CANE) == 2, "the original ordinary cane was not fetched");
            h.setBlock(water, Blocks.STONE);
            WayfolkTests.lua(name, "memory.set('fixture_water_removed',true)");
            changedWater[0] = true;
        });
        var namedCarried = new ItemStack(Items.SUGAR_CANE, 2);
        namedCarried.setHoverName(Component.literal("Keep the cane in my hotbar"));
        int reserveSlot = Inventory.getSelectionSize() - 1;
        if (swapCane) carried.setItem(reserveSlot, namedCarried.copy());
        int[] switched = {-1};
        if (swapCane) h.onEachTick(() -> {
            if (switched[0] < 0 && "true".equals(WayfolkTests.lua(name, "memory.get('fixture_cane_window')==true"))) {
                int slot = carried.selected;
                var ordinary = carried.getItem(slot);
                h.assertTrue(slot != reserveSlot && ordinary.is(Items.SUGAR_CANE) && ordinary.getCount() == 2
                    && !ordinary.hasTag() && ItemStack.matches(carried.getItem(reserveSlot), namedCarried),
                    "fixture never reached the selected two ordinary cane");
                carried.setItem(slot, namedCarried.copy());
                carried.setItem(reserveSlot, ordinary);
                switched[0] = slot;
            }
            if (switched[0] >= 0) h.assertTrue(ItemStack.matches(carried.getItem(switched[0]), namedCarried),
                "planting consumed a named cane from the selected slot");
        });
        var server = h.getLevel().getServer();
        var owner = new ServerPlayer(server, h.getLevel(), new GameProfile(UUID.randomUUID(), "CanePlanting"));
        server.getPlayerList().placeNewPlayer(new FolkConnection(), owner);
        var position = h.absoluteVec(new Vec3(5.5, 1, 3.5));
        owner.teleportTo(h.getLevel(), position.x, position.y, position.z, 0, 0);
        var road = h.absolutePos(water.north());
        h.runAfterDelay(3, () -> {
            WayfolkTests.lua(name, "local v=settlement.get(); v.roads.fixture={id='fixture',route='"
                + road.getX() + "," + road.getY() + "," + road.getZ() + ",dirt_path',block='dirt_path',state='planned'};"
                + "memory.set('settlement',v)");
            server.getCommands().performPrefixedCommand(owner.createCommandSourceStack(),
                "tell " + name + " Please plant two sugar cane beside the water using the cane already in storage.");
        });
        int generation = ReloadCoordinator.generation();
        boolean[] reloaded = {false};
        h.onEachTick(() -> {
            if (reloaded[0] || !h.getBlockState(water.east().above()).is(Blocks.SUGAR_CANE)) return;
            server.saveEverything(true, false, true);
            h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "native reload did not start");
            reloaded[0] = true;
        });
        h.succeedWhen(() -> {
            String state = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[1];return r and r.status");
            if (removeWater) {
                h.assertTrue(changedWater[0] && state.equals("blocked"), "expected a blocker after the observed water changed");
                String reason = WayfolkTests.lua(name, "return memory.get('requests')[1].error");
                h.assertTrue(reason.contains("no longer supports sugar cane"), "the request reported the wrong condition: " + reason);
                h.assertBlockPresent(Blocks.STONE, water);
                h.assertBlockPresent(Blocks.AIR, water.east().above());
                h.assertBlockPresent(Blocks.AIR, water.south().above());
                h.assertTrue(WayfolkTests.count(name, Items.SUGAR_CANE) == 2 && supplies.getItem(1).getCount() == 1
                    && ItemStack.matches(supplies.getItem(0), namedCane), "failed placement spent or moved extra cane");
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local rows=memory.get('requests')
                    local r=rows[1]
                    return #rows==1 and r.actor=='%s' and r.recipient=='%s' and r.count==2
                      and not r.canePlan.cells[1].planted and not r.canePlan.cells[2].planted
                      and not memory.get('__transfer')
                    """.formatted(owner.getUUID(), owner.getUUID()))), "the saved request or selected cells changed");
                server.getPlayerList().remove(owner);
                WayfolkTests.despawn(h, name);
                return;
            }
            if (state.equals("blocked")) {
                String error = WayfolkTests.lua(name, "return memory.get('requests')[1].error");
                throw new IllegalStateException("accepted planting request blocked: " + error);
            }
            h.assertTrue(state.equals("done"), "planting request is still working");
            h.assertTrue(reloaded[0] && WayfolkTests.reloaded(h, folk, generation), "planting reload did not finish");
            h.assertBlockPresent(Blocks.SUGAR_CANE, water.east().above());
            h.assertBlockPresent(Blocks.SUGAR_CANE, water.south().above());
            h.assertBlockPresent(Blocks.WATER, water);
            h.assertBlockPresent(Blocks.DIRT, water.north());
            h.assertBlockPresent(Blocks.AIR, water.north().above());
            h.assertBlockPresent(Blocks.AIR, dry.above());
            if (shore == Shore.PAGED) {
                for (int x = 5; x <= 15; x++) for (int z = 1; z <= 6; z++) {
                    h.assertBlockPresent(Blocks.WATER, new BlockPos(x, 0, z));
                    h.assertBlockPresent(Blocks.AIR, new BlockPos(x, 1, z));
                }
            }
            h.assertTrue(ItemStack.matches(supplies.getItem(0), namedCane)
                && supplies.getItem(1).is(Items.SUGAR_CANE) && supplies.getItem(1).getCount() == 1
                && WayfolkTests.count(name, Items.SUGAR_CANE) == (swapCane ? 2 : 0)
                && (!swapCane || switched[0] >= 0), "planting did not conserve the two exact physical debits");
            h.assertTrue("true".equals(WayfolkTests.lua(name, "local r=memory.get('requests');return #r==1 and r[1].actor=='"
                + owner.getUUID() + "' and r[1].recipient=='" + owner.getUUID()
                + "' and r[1].count==2 and r[1].planted==2 and memory.get('__transfer')==nil")),
                "the accepted count, requester or receipt changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkCanePlanting").info(
                "actual cane roots=2, ordinary debits=2, named stock conserved after reload; realModel={}", realModel);
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
        });
    }
}
