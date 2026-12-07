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
        verifyRoad(h, "logs".equals(System.getenv("WAYFOLK_TEST_ROAD_STOCK")), false);
    }

    @GameTest(templateNamespace = "wayfolk_road_half_step", template = "empty64x16", timeoutTicks = 6000,
        batch = "road_half_step")
    public static void finishesTheRoadHalfStepWithAnOrdinarySlab(GameTestHelper h) {
        verifyRoad(h, false, false, true);
    }

    @GameTest(templateNamespace = "wayfolk_road_half_step", template = "empty64x16", timeoutTicks = 6000,
        batch = "road_interrupted_half_step")
    public static void resumesAfterTheLastHalfStepAlreadyChangedInTheWorld(GameTestHelper h) {
        verifyRoad(h, false, false, true, true);
    }

    static void verifyRoad(GameTestHelper h, boolean craft, boolean fresh) {
        verifyRoad(h, craft, fresh, false);
    }

    private static void verifyRoad(GameTestHelper h, boolean craft, boolean fresh, boolean halfStep) {
        verifyRoad(h, craft, fresh, halfStep, false);
    }

    private static void verifyRoad(GameTestHelper h, boolean craft, boolean fresh, boolean halfStep, boolean lostStep) {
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
        if (!fresh) h.setBlock(7, 0, 6, Blocks.OAK_SLAB.defaultBlockState()
            .setValue(SlabBlock.TYPE, halfStep ? SlabType.BOTTOM : SlabType.DOUBLE));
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
        boolean losesWithdrawalReply = !craft && !fresh && !halfStep
            && "1".equals(System.getenv("WAYFOLK_TEST_ROAD_LOST_WITHDRAWAL"));
        if (losesWithdrawalReply) policy += """
            local transfer=interactBlock
            interactBlock=function(action,x,y,z,details)
              local result,why=transfer(action,x,y,z,details)
              if action=='transfer' and details.direction=='withdraw' and details.item=='oak_slab'
                  and result and result.moved>0 and not memory.get('fixture_lost_road_withdrawal') then
                memory.set('fixture_lost_road_withdrawal',result.moved)
                return nil,'world request timed out after the actual ordinary slab withdrawal'
              end
              return result,why
            end
            """;
        boolean swapSlabs = !fresh;
        if (swapSlabs) policy += """
            local window='%s'
            local function atWindow()
              local job=memory.get('__job')
              return job and job.pending and job.pending.kind==window and not memory.get('fixture_slab_window')
            end
            local function swapWindow()
              memory.set('fixture_slab_window',true)
              waitTicks(2)
            end
            local useBlock=use
            use=function()
              if atWindow() then swapWindow() end
              return useBlock()
            end
            local interact=interactBlock
            interactBlock=function(action,x,y,z,details)
              if action=='placeOrdinaryBlock' and details.placement.item=='oak_slab'
                  and atWindow() then swapWindow() end
              return interact(action,x,y,z,details)
            end
            """.formatted(halfStep ? "complete road half-step" : "restore excavated surface");
        if (lostStep) policy += """
            local actual=interactBlock
            interactBlock=function(action,x,y,z,details)
              local result,why=actual(action,x,y,z,details)
              local job=memory.get('__job')
              if action=='placeOrdinaryBlock' and result and job and job.pending
                  and job.pending.kind=='complete road half-step' and not memory.get('fixture_lost_step') then
                memory.set('fixture_lost_step',job.id)
                coroutine.yield()
              end
              return result,why
            end
            local actualUpdate=update
            function update()
              if memory.get('fixture_lost_step') and not memory.get('fixture_resume_step') then return end
              return actualUpdate()
            end
            """;
        String name = WayfolkTests.spawn(h, new BlockPos(2, 1, 6), policy);
        var folk = Folks.get(name);
        var namedCarried = new ItemStack(Items.OAK_SLAB, 2);
        namedCarried.setHoverName(Component.literal("Keep these carried samples"));
        folk.getInventory().setItem(0, namedCarried.copy());
        folk.getInventory().setItem(1, new ItemStack(Items.OAK_SLAB, 2));
        folk.getInventory().setItem(2, new ItemStack(Items.STONE_SHOVEL));
        int[] swappedSlot = {-1};
        if (swapSlabs) h.onEachTick(() -> {
            var inventory = folk.getInventory();
            if (swappedSlot[0] < 0 && "true".equals(WayfolkTests.lua(name, "memory.get('fixture_slab_window')==true"))) {
                int slot = inventory.selected;
                var slabs = inventory.getItem(slot);
                h.assertTrue(slot != 0 && slabs.is(Items.OAK_SLAB) && !slabs.hasTag()
                    && ItemStack.matches(inventory.getItem(0), namedCarried),
                    "fixture did not reach the selected ordinary road slabs");
                inventory.setItem(slot, namedCarried.copy());
                inventory.setItem(0, slabs);
                swappedSlot[0] = slot;
            }
            if (swappedSlot[0] >= 0) h.assertTrue(ItemStack.matches(inventory.getItem(swappedSlot[0]), namedCarried),
                "road placement consumed a named slab in the selected slot");
        });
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
                if not %s then v.roads.fixture={id='fixture',destination='workshop',source=%s,target=%s,block='oak_slab',
                  surface='boardwalk',route='%s',shoulder='%s',retained='',offset={x=1,z=1},recessed=true,
                  widthPlan=2,stepsPlanned=true,steps={['%d,%d,%d']=true},endpointPaved=true,levelled=true,networkRouting=2} end
                memory.set('settlement',v)
                memory.set('requests',{{id=1,kind='craft',actor='other',recipient='other',status='blocked',
                  retryAt=tick+90000,outputs={{item='oak_slab',count=6,delivered=0}}}})
                memory.set('request_sequence',1)
                """.formatted(point(h, 2, 1, 6), fixtureFootprint(h, 0, 1), point(h, 7, 1, 6), fixtureFootprint(h, 8, 12),
                    fresh, point(h, 2, 1, 6), point(h, 7, 1, 6), road, shoulder, endpoint.getX(), endpoint.getY(), endpoint.getZ()));
            server.getCommands().performPrefixedCommand(owner.createCommandSourceStack(), "tell " + name + " Please finish the road to the Workshop.");
        });
        int previous = ReloadCoordinator.generation();
        boolean[] reloaded = {false};
        boolean[] released = {false};
        h.onEachTick(() -> {
            if (lostStep) {
                if (reloaded[0] && !released[0]) {
                    if (!WayfolkTests.reloaded(h, folk, previous)) return;
                    h.assertTrue("true".equals(WayfolkTests.lua(name, """
                        local j=memory.get('__job')
                        return j and j.id==memory.get('fixture_lost_step') and j.pending.kind=='complete road half-step'
                        """)), "the actual pending half-step job did not survive native reload");
                    WayfolkTests.lua(name, "memory.set('fixture_resume_step',true)");
                    released[0]=true;
                } else if (!reloaded[0] && "true".equals(WayfolkTests.lua(name,"memory.get('fixture_lost_step')~=nil"))) {
                    var actual=h.getBlockState(new BlockPos(7,0,6));
                    h.assertTrue(actual.is(Blocks.OAK_SLAB) && actual.getValue(SlabBlock.TYPE)==SlabType.DOUBLE,
                        "the original world edit was not applied before the interrupted reply");
                    h.assertTrue(supplied.getItem(1).getCount() + WayfolkTests.count(name,Items.OAK_SLAB)==12,
                        "the original half-step did not consume exactly one slab");
                    WayfolkTests.lua(name,"tasks.cancel()");
                    server.saveEverything(true,false,true);
                    h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"),"half-step reload not admitted");
                    reloaded[0]=true;
                }
                return;
            }
            if (reloaded[0] || (!fresh && !h.getBlockState(new BlockPos(3, 0, 6)).is(Blocks.OAK_SLAB))) return;
            if (fresh && freshSlabs(h) == 0) return;
            server.saveEverything(true, false, true);
            h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "native reload did not start");
            reloaded[0] = true;
        });
        h.succeedWhen(() -> {
            String state = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status");
            if (state.equals("blocked")) throw new IllegalStateException("accepted road blocked: "
                + WayfolkTests.lua(name, "return memory.get('requests')[2].error")
                + "; actual lost-reply slab count="
                + WayfolkTests.lua(name, "memory.get('fixture_lost_road_withdrawal')"));
            if (fresh) {
                String surface = WayfolkTests.lua(name, "for _,r in pairs(settlement.get().roads) do return r.surface end");
                if (surface.equals("dirt_path")) h.fail("new road ignored ordinary loaded oak slabs and planned a dirt path");
            }
            h.assertTrue(state.equals("done"), "the road is still working");
            if (losesWithdrawalReply) h.assertTrue("9".equals(WayfolkTests.lua(name,
                "memory.get('fixture_lost_road_withdrawal')"))
                && "true".equals(WayfolkTests.lua(name, "memory.get('__transfer')==nil")),
                "the nine-slab lost-response case did not settle its original transfer");
            h.assertTrue(reloaded[0] && WayfolkTests.reloaded(h, folk, previous), "road reload did not commit");
            if (lostStep) h.assertTrue(released[0], "the actual interrupted half-step was never resumed");
            if (fresh) {
                h.assertBlockPresent(Blocks.OAK_SLAB, new BlockPos(7, 0, 6));
                int blocks = freshSlabs(h);
                int remaining = supplied.getItem(1).getCount() + WayfolkTests.count(name, Items.OAK_SLAB);
                h.assertTrue(blocks >= 8 && remaining >= 10 && blocks + remaining == 22,
                    "fresh road slab placement did not conserve stock or protect the six ordinary reserved slabs");
                h.assertTrue(ItemStack.matches(supplied.getItem(0), namedSource)
                    && ItemStack.matches(folk.getInventory().getItem(0), namedCarried), "fresh road spent named slabs");
                h.assertTrue("true".equals(WayfolkTests.lua(name, "return memory.get('house')==nil")),
                    "fresh boardwalk required making a house record");
            } else for (int x = 3; x <= 7; x++) for (int z = 6; z <= 7; z++) {
                var tile = h.getBlockState(new BlockPos(x, 0, z));
                h.assertTrue(tile.is(Blocks.OAK_SLAB) && tile.getValue(SlabBlock.TYPE) ==
                    (x == 7 && z == 6 ? SlabType.DOUBLE : SlabType.BOTTOM), "wrong physical road at " + x + ", " + z);
            }
            if (!fresh) h.assertTrue(ItemStack.matches(supplied.getItem(0), namedSource)
                && swappedSlot[0] >= 0
                && ItemStack.matches(folk.getInventory().getItem(swappedSlot[0]), namedCarried)
                && (halfStep
                    ? supplied.getItem(1).getCount() + WayfolkTests.count(name, Items.OAK_SLAB) == 12
                    : supplied.getItem(1).getCount() == (craft ? 1 : 9) && WayfolkTests.count(name, Items.OAK_SLAB) == (craft ? 7 : 4)),
                "road used named or reserved stock or had the wrong debit: source count="
                    + supplied.getItem(1).getCount() + ", carried slabs=" + WayfolkTests.count(name, Items.OAK_SLAB)
                    + ", swapped slot=" + swappedSlot[0]
                    + ", named source retained=" + ItemStack.matches(supplied.getItem(0), namedSource));
            if (craft) h.assertTrue(ItemStack.matches(supplied.getItem(2), namedLogs)
                && WayfolkTests.count(name, Items.OAK_PLANKS) == 2,
                "the physical log-to-plank-and-slab conversion lost its material remainder");
            h.assertTrue("true".equals(WayfolkTests.lua(name, "local r=memory.get('requests');local _,p=next(settlement.get().roads);"
                + "return #r==2 and r[1].outputs[1].count==6 and r[1].outputs[1].delivered==0 and r[2].actor=='"
                + owner.getUUID() + "' and r[2].recipient=='" + owner.getUUID()
                + "' and r[2].destination=='workshop' and p.state=='complete' and p.width==2 and #((memory.get('storage') or {}).wood or {})==0")),
                "road or separate reservation lost its original identity");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
        });
    }

    private static int freshSlabs(GameTestHelper h) {
        int total = 0;
        for (int x = 0; x <= 14; x++) for (int z = 1; z <= 12; z++) {
            var state = h.getBlockState(new BlockPos(x, 0, z));
            if (state.is(Blocks.OAK_SLAB)) total += state.getValue(SlabBlock.TYPE) == SlabType.DOUBLE ? 2 : 1;
        }
        return total;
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
