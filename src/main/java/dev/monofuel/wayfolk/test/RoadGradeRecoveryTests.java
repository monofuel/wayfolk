package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import java.util.StringJoiner;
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

@GameTestHolder("wayfolk_road_grade_recovery")
@PrefixGameTestTemplate(false)
public final class RoadGradeRecoveryTests {
    private enum Interruption { RELOAD, REPLACEMENT, SUPPORT_REMOVED }

    @GameTest(template = "empty64x16", timeoutTicks = 6000, batch = "lower_road_cut_then_reload")
    public static void resumesTheOriginalGradeAfterActuallyCuttingTheOldSlab(GameTestHelper h) {
        verify(h, false, Interruption.RELOAD);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 6000, batch = "lower_road_replaced_before_refill")
    public static void preservesAChangedLowerGradeWithoutSpendingDirt(GameTestHelper h) {
        verify(h, false, Interruption.REPLACEMENT);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 6000, batch = "retired_road_loaded_dirt")
    public static void restoresTheOldSpurWithOrdinaryDirtFromALoadedChest(GameTestHelper h) {
        verify(h, true, Interruption.RELOAD);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 6000, batch = "lower_road_support_removed")
    public static void keepsTheLiveLowerCutWhenItsSupportDisappears(GameTestHelper h) {
        verify(h, false, Interruption.SUPPORT_REMOVED);
    }

    private static void verify(GameTestHelper h, boolean spur, Interruption interruption) {
        boolean replaced = interruption == Interruption.REPLACEMENT;
        boolean unsupported = interruption == Interruption.SUPPORT_REMOVED;
        boolean blocked = replaced || unsupported;
        WayfolkTests.floor(h);
        var lower = new BlockPos(4, -1, spur ? 4 : 6);
        var surface = lower.above();
        for (int x = 2; x <= 8; x++) for (int z = 3; z <= 9; z++) {
            h.setBlock(x, -2, z, Blocks.STONE);
            h.setBlock(x, -1, z, Blocks.STONE);
            h.setBlock(x, 0, z, Blocks.DIRT);
        }
        for (int x = 3; x <= 7; x++) for (int z = 6; z <= 7; z++) {
            h.setBlock(x, 0, z, Blocks.OAK_SLAB);
        }
        h.setBlock(lower, Blocks.OAK_SLAB);
        h.setBlock(surface, Blocks.AIR);
        h.setBlock(7, 0, 6, Blocks.OAK_SLAB.defaultBlockState().setValue(SlabBlock.TYPE, SlabType.DOUBLE));
        var route = new StringJoiner(";");
        var shoulder = new StringJoiner(";");
        for (int x = 3; x <= 6; x++) route.add(tile(h, new BlockPos(x, x == 4 && !spur ? -1 : 0, 6)));
        for (int x = 3; x <= 7; x++) shoulder.add(tile(h, new BlockPos(x, 0, 7)));
        shoulder.add(tile(h, new BlockPos(7, 0, 6)));
        var endpoint = h.absolutePos(new BlockPos(7, 0, 6));
        String policy = WayfolkTests.normalPolicy("wait") + """
            local originalUpdate=update
            local turn
            agentTurn=function(key,_,_,actions) assert(actions.build_road);turn=key;return true end
            function update()
              if memory.get('fixture_cut') and not memory.get('fixture_resume') then return end
              if turn then
                local key=turn;turn=nil
                on_agent_action(key,'build_road',{name='workshop'})
                on_agent_reply(key,{text=''})
              end
              return originalUpdate()
            end
            local originalMine=mineAt
            mineAt=function(x,y,z,...)
              local ok,why=originalMine(x,y,z,...)
              local j=memory.get('__job')
              local p=j and j.pending
              if ok and p and (p.kind=='replace road ground' or p.kind=='restore lower road floor')
                  and x==%d and y==%d and z==%d and not memory.get('fixture_cut') then
                memory.set('fixture_cut',j.id)
                coroutine.yield()
              end
              return ok,why
            end
            """.formatted(h.absolutePos(lower).getX(), h.absolutePos(lower).getY(), h.absolutePos(lower).getZ());
        String name = WayfolkTests.spawn(h, new BlockPos(2, 1, 6), policy);
        var folk = Folks.get(name);
        var inventory = folk.getInventory();
        var namedDirt = new ItemStack(Items.DIRT, 5);
        namedDirt.setHoverName(Component.literal("Keep the garden samples"));
        inventory.setItem(0, namedDirt.copy());
        inventory.setItem(1, new ItemStack(Items.DIRT, spur ? 2 : 3));
        inventory.setItem(2, new ItemStack(Items.OAK_SLAB, 16));
        inventory.setItem(3, new ItemStack(Items.STONE_SHOVEL));
        inventory.setItem(4, new ItemStack(Items.STONE_AXE));
        Container dirtChest = null;
        if (spur) {
            var chest = new BlockPos(10, 1, 4);
            h.setBlock(chest, Blocks.CHEST);
            dirtChest = (Container) h.getBlockEntity(chest);
            dirtChest.setItem(0, namedDirt.copy());
            dirtChest.setItem(1, new ItemStack(Items.DIRT));
        }
        final Container loadedDirt = dirtChest;
        var server = h.getLevel().getServer();
        var owner = new ServerPlayer(server, h.getLevel(), new GameProfile(UUID.randomUUID(), "RoadGradeOwner"));
        server.getPlayerList().placeNewPlayer(new FolkConnection(), owner);
        var at = h.absoluteVec(new Vec3(3.5, 1, 4.5));
        owner.teleportTo(h.getLevel(), at.x, at.y, at.z, 0, 0);
        h.runAfterDelay(3, () -> {
            WayfolkTests.lua(name, """
                local v=settlement.get()
                v.buildings.home={id='home',purpose='home',state='existing',entrance=%s,footprint=%s}
                v.buildings.workshop={id='workshop',purpose='Workshop',state='existing',entrance=%s,footprint=%s}
                v.roads.fixture={id='fixture',destination='workshop',source=%s,target=%s,block='oak_slab',
                  surface='boardwalk',route='%s',shoulder='%s',retained='',offset={x=1,z=1},recessed=true,
                  widthPlan=2,stepsPlanned=true,steps={['%d,%d,%d']=true},endpointPaved=true,
                  levelled=%s,previousRoute=%s,networkRouting=2}
                memory.set('settlement',v)
                local wall=wallClock()+4500
                local due=tick+90000
                memory.set('fixture_other_wall',wall)
                memory.set('requests',{{id=1,kind='craft',sender='Other',actor='other',recipient='other',status='blocked',
                    blockedAt=tick,retryAt=due,retryClockTick=due,retryClock=wall,outputs={{item='dirt',count=2,delivered=0}}}})
                memory.set('request_sequence',1)
                """.formatted(point(h, 2, 1, 6), footprint(h, 0, 1), point(h, 7, 1, 6), footprint(h, 8, 9),
                    point(h, 2, 1, 6), point(h, 7, 1, 6), route, shoulder, endpoint.getX(), endpoint.getY(), endpoint.getZ(),
                    spur, spur ? "'" + tile(h, lower) + "'" : "nil"));
            server.getCommands().performPrefixedCommand(owner.createCommandSourceStack(), "tell " + name + " Please finish the road to the Workshop.");
        });
        int generation = ReloadCoordinator.generation();
        boolean[] saved = {false}, released = {false};
        h.onEachTick(() -> {
            if (released[0]) return;
            if (saved[0]) {
                if (!WayfolkTests.reloaded(h, folk, generation)) return;
                h.assertTrue("true".equals(WayfolkTests.lua(name, "local j=memory.get('__job');return j and j.pending and j.id==memory.get('fixture_cut')")),
                    "the original pending cut did not survive reload");
                if (replaced) h.setBlock(lower, Blocks.POLISHED_ANDESITE);
                WayfolkTests.lua(name, "memory.set('fixture_resume',true)");
                released[0] = true;
            } else if ("true".equals(WayfolkTests.lua(name, "memory.get('fixture_cut')~=nil"))) {
                h.assertBlockPresent(Blocks.AIR, lower);
                h.assertBlockPresent(Blocks.STONE, lower.below());
                h.assertTrue(inventory.getItem(4).getDamageValue() == 1, "one real lower-slab cut was expected");
                h.assertTrue(plainDirt(inventory.items) == 3,
                    "expected two held and one ordinary refill dirt before the cut; observed " + plainDirt(inventory.items));
                if (unsupported) {
                    h.setBlock(lower.below(), Blocks.AIR);
                    WayfolkTests.lua(name, "memory.set('fixture_resume',true)");
                    released[0] = true;
                    return;
                }
                WayfolkTests.lua(name, "tasks.cancel()");
                server.saveEverything(true, false, true);
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "native reload not admitted");
                saved[0] = true;
            }
        });
        h.succeedWhen(() -> {
            String status = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status");
            if (!blocked && status.equals("blocked")) h.fail(WayfolkTests.lua(name, "return memory.get('requests')[2].error"));
            if (unsupported && status.equals("done")) h.fail("the road filled an opening whose support disappeared");
            h.assertTrue(released[0] && status.equals(blocked ? "blocked" : "done"), "original road still working");
            h.assertTrue(inventory.getItem(4).getDamageValue() == 1, "the same lower slab was cut twice");
            h.assertTrue(plainDirt(inventory.items) == (blocked ? 3 : 2)
                && inventory.items.stream().anyMatch(stack -> ItemStack.matches(stack, namedDirt)), "dirt debit or named stock changed");
            h.assertBlockPresent(replaced ? Blocks.POLISHED_ANDESITE : unsupported ? Blocks.AIR : Blocks.DIRT, lower);
            h.assertBlockPresent(unsupported ? Blocks.AIR : Blocks.STONE, lower.below());
            if (replaced) h.assertTrue(WayfolkTests.lua(name, "return memory.get('requests')[2].error")
                .contains("the road floor changed; preserving the new block"), "the retained grade lost its concrete blocker");
            if (unsupported) h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[2]
                local j=memory.get('__job')
                local p=j and j.pending
                return r.error:find('the road opening no longer has safe dry support',1,true)~=nil
                  and j and j.id==memory.get('fixture_cut') and p and p.kind=='restore lower road floor'
                  and p.original=='oak_slab' and p.material=='dirt' and p.slabType=='bottom' and not p.spur
                  and next(j.excavations)==nil
                """)), "the unsupported opening lost its cut receipt or was recorded as ready to refill");
            if (loadedDirt != null) h.assertTrue(loadedDirt.getItem(1).isEmpty() && ItemStack.matches(loadedDirt.getItem(0), namedDirt),
                "the spur did not use exactly the one ordinary dirt from the loaded chest");
            if (!blocked) {
                for (int x = 3; x <= 7; x++) for (int z = 6; z <= 7; z++) {
                    h.assertBlockPresent(Blocks.OAK_SLAB, new BlockPos(x, 0, z));
                }
                int slabs = WayfolkTests.count(name, Items.OAK_SLAB);
                h.assertTrue(slabs == (spur ? 17 : 16),
                    "wrong slab balance after reclaiming the original slab and building: " + slabs);
            }
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')
                return #r==2 and r[1].outputs[1].count==2 and r[1].outputs[1].delivered==0
                  and r[1].retryClock==memory.get('fixture_other_wall')
                  and r[2].actor=='%s' and r[2].recipient=='%s' and r[2].destination=='workshop'
                """.formatted(owner.getUUID(), owner.getUUID()))), "the request or separate dirt reservation changed");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
        });
    }

    private static int plainDirt(Iterable<ItemStack> stacks) {
        int count = 0;
        for (var stack : stacks) if (stack.is(Items.DIRT) && !stack.hasTag()) count += stack.getCount();
        return count;
    }

    private static String tile(GameTestHelper h, BlockPos rel) {
        var p = h.absolutePos(rel);
        return "%d,%d,%d,oak_slab".formatted(p.getX(), p.getY(), p.getZ());
    }

    private static String point(GameTestHelper h, int x, int y, int z) {
        var p = h.absolutePos(new BlockPos(x, y, z));
        return "{x=%d,y=%d,z=%d}".formatted(p.getX(), p.getY(), p.getZ());
    }

    private static String footprint(GameTestHelper h, int first, int last) {
        var a = h.absolutePos(new BlockPos(first, 0, 5));
        var b = h.absolutePos(new BlockPos(last, 0, 8));
        return "{x0=%d,x1=%d,z0=%d,z1=%d}".formatted(a.getX(), b.getX(), a.getZ(), b.getZ());
    }
}
