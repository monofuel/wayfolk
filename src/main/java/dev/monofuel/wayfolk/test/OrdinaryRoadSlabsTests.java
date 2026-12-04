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
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.SlabBlock;
import net.minecraft.world.level.block.state.properties.SlabType;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_ordinary_road_slabs")
@PrefixGameTestTemplate(false)
public final class OrdinaryRoadSlabsTests {
    @GameTest(template = "empty64x16", timeoutTicks = 6000)
    public static void finishesTheRetainedRoadFromLoadedOrdinarySlabs(GameTestHelper h) {
        boolean craft = "logs".equals(System.getenv("WAYFOLK_TEST_ROAD_STOCK"));
        WayfolkTests.floor(h);
        for (int x = 2; x <= 12; x++) for (int z = 4; z <= 9; z++) {
            h.setBlock(x, -1, z, Blocks.STONE);
            h.setBlock(x, 0, z, Blocks.DIRT);
        }
        for (int x = 16; x <= 35; x++) for (int z = 3; z <= 9; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            h.setBlock(x, 9, z, Blocks.BEDROCK);
            for (int y = 1; y <= 8; y++) h.setBlock(x, y, z, Blocks.AIR);
        }
        h.setBlock(7, 0, 6, Blocks.OAK_SLAB.defaultBlockState().setValue(SlabBlock.TYPE, SlabType.DOUBLE));
        var source = new BlockPos(32, 1, 6);
        h.setBlock(source, Blocks.CHEST);
        var supplied = (Container) h.getBlockEntity(source);
        var namedSource = new ItemStack(Items.OAK_SLAB, 4);
        namedSource.setHoverName(Component.literal("Keep the named finish samples"));
        supplied.setItem(0, namedSource.copy());
        supplied.setItem(1, new ItemStack(craft ? Items.OAK_LOG : Items.OAK_SLAB, craft ? 3 : 18));
        var namedLogs = new ItemStack(Items.OAK_LOG, 2);
        namedLogs.setHoverName(Component.literal("Keep these stored named logs"));
        if (craft) {
            supplied.setItem(2, namedLogs.copy());
            h.setBlock(4, 1, 3, Blocks.CRAFTING_TABLE);
        }
        var road = new java.util.StringJoiner(";");
        var shoulder = new java.util.StringJoiner(";");
        for (int x = 3; x <= 6; x++) road.add(cell(h, x, 0, 6));
        for (int x = 3; x <= 7; x++) shoulder.add(cell(h, x, 0, 7));
        shoulder.add(cell(h, 7, 0, 6));
        var endpoint = h.absolutePos(new BlockPos(7, 0, 6));
        var policy = WayfolkTests.normalPolicy("wait") + """
            local normalUpdate=update
            local pending
            agentTurn=function(key,_,_,actions)
              assert(actions.build_road)
              pending=key
              return true
            end
            function update()
              if pending then
                local key=pending;pending=nil
                on_agent_action(key,'build_road',{name='workshop'})
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            """;
        String name = WayfolkTests.spawn(h, new BlockPos(2, 1, 6), policy);
        var folk = Folks.get(name);
        var namedCarried = new ItemStack(Items.OAK_SLAB, 2);
        namedCarried.setHoverName(Component.literal("Keep these carried samples"));
        folk.getInventory().setItem(0, namedCarried.copy());
        folk.getInventory().setItem(1, new ItemStack(Items.OAK_SLAB, 2));
        folk.getInventory().setItem(2, new ItemStack(Items.STONE_SHOVEL));
        var server = h.getLevel().getServer();
        var owner = new ServerPlayer(server, h.getLevel(), new GameProfile(UUID.randomUUID(), "RoadSupply"));
        server.getPlayerList().placeNewPlayer(new FolkConnection(), owner);
        var position = h.absoluteVec(new Vec3(4.5, 1, 4.5));
        owner.teleportTo(h.getLevel(), position.x, position.y, position.z, 0, 0);
        h.runAfterDelay(3, () -> {
            WayfolkTests.lua(name, """
                local v=settlement.get()
                v.buildings.home={id='home',purpose='home',state='existing',entrance=%s,footprint=%s}
                v.buildings.workshop={id='workshop',purpose='Workshop',state='existing',entrance=%s,footprint=%s}
                v.roads.fixture={id='fixture',destination='workshop',source=%s,target=%s,block='oak_slab',
                  surface='boardwalk',route='%s',shoulder='%s',retained='',offset={x=1,z=1},recessed=true,
                  widthPlan=2,stepsPlanned=true,steps={['%d,%d,%d']=true},endpointPaved=true,levelled=true,networkRouting=2}
                memory.set('settlement',v)
                memory.set('requests',{{id=1,kind='craft',actor='other',recipient='other',status='blocked',
                  retryAt=tick+90000,outputs={{item='oak_slab',count=6,delivered=0}}}})
                memory.set('request_sequence',1)
                """.formatted(point(h, 2, 1, 6), fixtureFootprint(h, 0, 1), point(h, 7, 1, 6), fixtureFootprint(h, 8, 12),
                    point(h, 2, 1, 6), point(h, 7, 1, 6), road, shoulder, endpoint.getX(), endpoint.getY(), endpoint.getZ()));
            server.getCommands().performPrefixedCommand(owner.createCommandSourceStack(), "tell " + name + " Please finish the road to the Workshop.");
        });
        int previous = ReloadCoordinator.generation();
        boolean[] reloaded = {false};
        h.onEachTick(() -> {
            if (reloaded[0] || !h.getBlockState(new BlockPos(3, 0, 6)).is(Blocks.OAK_SLAB)) return;
            server.saveEverything(true, false, true);
            h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "native reload did not start");
            reloaded[0] = true;
        });
        h.succeedWhen(() -> {
            String state = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status");
            if (state.equals("blocked")) throw new IllegalStateException("accepted road blocked: "
                + WayfolkTests.lua(name, "return memory.get('requests')[2].error"));
            h.assertTrue(state.equals("done"), "the road is still working");
            h.assertTrue(reloaded[0] && WayfolkTests.reloaded(h, folk, previous), "road reload did not commit");
            for (int x = 3; x <= 7; x++) for (int z = 6; z <= 7; z++) {
                var tile = h.getBlockState(new BlockPos(x, 0, z));
                h.assertTrue(tile.is(Blocks.OAK_SLAB) && tile.getValue(SlabBlock.TYPE) ==
                    (x == 7 && z == 6 ? SlabType.DOUBLE : SlabType.BOTTOM), "wrong physical road at " + x + ", " + z);
            }
            h.assertTrue(ItemStack.matches(supplied.getItem(0), namedSource)
                && supplied.getItem(1).getCount() == (craft ? 1 : 9) && ItemStack.matches(folk.getInventory().getItem(0), namedCarried)
                && WayfolkTests.count(name, Items.OAK_SLAB) == (craft ? 7 : 4), "road used named or reserved stock or had the wrong debit");
            if (craft) h.assertTrue(ItemStack.matches(supplied.getItem(2), namedLogs)
                && WayfolkTests.count(name, Items.OAK_PLANKS) == 2,
                "the physical log-to-plank-and-slab conversion lost its material remainder");
            h.assertTrue("true".equals(WayfolkTests.lua(name, "local r=memory.get('requests');local p=settlement.get().roads.fixture;"
                + "return #r==2 and r[1].outputs[1].count==6 and r[1].outputs[1].delivered==0 and r[2].actor=='"
                + owner.getUUID() + "' and r[2].recipient=='" + owner.getUUID()
                + "' and r[2].destination=='workshop' and p.state=='complete' and p.width==2")),
                "road or separate reservation lost its original identity");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
        });
    }

    private static String cell(GameTestHelper h, int x, int y, int z) {
        var p = h.absolutePos(new BlockPos(x, y, z));
        return p.getX() + "," + p.getY() + "," + p.getZ() + ",oak_slab";
    }

    private static String point(GameTestHelper h, int x, int y, int z) {
        var p = h.absolutePos(new BlockPos(x, y, z));
        return "{x=" + p.getX() + ", y=" + p.getY() + ", z=" + p.getZ() + "}";
    }

    private static String fixtureFootprint(GameTestHelper h, int first, int last) {
        var p = h.absolutePos(new BlockPos(first, 0, 5));
        var q = h.absolutePos(new BlockPos(last, 4, 8));
        return "{x0=" + p.getX() + ",x1=" + q.getX() + ",z0=" + p.getZ() + ",z1=" + q.getZ() + "}";
    }
}
