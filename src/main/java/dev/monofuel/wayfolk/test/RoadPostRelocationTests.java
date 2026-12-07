package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import java.util.StringJoiner;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.SlabBlock;
import net.minecraft.world.level.block.state.properties.SlabType;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

import static dev.monofuel.wayfolk.test.WayfolkTests.*;

@GameTestHolder("wayfolk_road_post_action")
@PrefixGameTestTemplate(false)
public final class RoadPostRelocationTests {
    private enum Interruption { NONE, PLACEMENT, REMOVAL }

    @GameTest(template = "empty16", timeoutTicks = 12000, batch = "relocated_torch_lost_reply")
    public static void recoversTheRelocatedTorchAfterAnActualPlacementAndReload(GameTestHelper h) {
        verify(h, true);
    }

    @GameTest(templateNamespace = "wayfolk_road_post_removal", template = "empty16", timeoutTicks = 12000,
        batch = "old_torch_cut_then_reload")
    public static void recoversTheOldTorchAndFenceAfterAnActualCutAndReload(GameTestHelper h) {
        verify(h, Interruption.REMOVAL);
    }

    private static String loseTorchReply() {
        return """
            local actual=interactBlock
            interactBlock=function(action,x,y,z,args)
              local r,why=actual(action,x,y,z,args)
              local j=memory.get('__job')
              local p=j and j.pending
              if r and action=='placeOrdinaryBlock' and p and p.kind=='road post placement'
                  and p.item=='torch' and p.relocation and not memory.get('fixture_post_acted') then
                memory.set('fixture_post_acted',{id=j.id,x=x,y=y,z=z})
                coroutine.yield()
              end
              return r,why
            end
            local actualUpdate=update
            function update()
              if memory.get('fixture_post_acted') and not memory.get('fixture_post_resumed') then return end
              actualUpdate()
            end
            """;
    }

    static void verify(GameTestHelper h, boolean interrupted) {
        verify(h, interrupted ? Interruption.PLACEMENT : Interruption.NONE);
    }

    private static String loseOldTorchReply() {
        return """
            local actual=mineAt
            mineAt=function(x,y,z,timeout,block,...)
              local result,why=actual(x,y,z,timeout,block,...)
              local j=memory.get('__job')
              local p=j and j.pending
              if result and block=='torch' and p and p.kind=='recovering owned torch post'
                  and not memory.get('fixture_post_acted') then
                memory.set('fixture_post_acted',{id=j.id,x=x,y=y,z=z})
                coroutine.yield()
              end
              return result,why
            end
            local actualUpdate=update
            function update()
              if memory.get('fixture_post_acted') and not memory.get('fixture_post_resumed') then return end
              actualUpdate()
            end
            """;
    }

    private static void verify(GameTestHelper h, Interruption interruption) {
        boolean interrupted = interruption != Interruption.NONE;
        boolean atPlacement = interruption == Interruption.PLACEMENT;
        floor(h);
        var slab = Blocks.OAK_SLAB.defaultBlockState().setValue(SlabBlock.TYPE, SlabType.BOTTOM);
        int[][] route = {{4, 5}, {5, 5}, {6, 5}, {7, 5}, {7, 6}, {7, 7}};
        for (var cell : route) h.setBlock(cell[0], 0, cell[1], slab);
        h.setBlock(4, 0, 6, slab);
        h.setBlock(6, 0, 6, slab);
        for (int x = 4; x <= 8; x++) h.setBlock(x, 1, 4, Blocks.BRICKS);
        h.setBlock(4, 1, 7, Blocks.BRICKS);
        h.setBlock(4, 2, 7, Blocks.BRICKS);
        h.setBlock(4, 2, 6, Blocks.WALL_TORCH);
        h.setBlock(5, 1, 6, Blocks.OAK_FENCE);
        h.setBlock(5, 2, 6, Blocks.TORCH);
        var o = h.absolutePos(BlockPos.ZERO);
        var nodes = new StringJoiner(";");
        for (var cell : route) nodes.add("%d,%d,%d,oak_slab".formatted(o.getX()+cell[0], o.getY(), o.getZ()+cell[1]));
        String body = """
            if not memory.get('wide_fixture_ready') then
              memory.set('house',{x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d,wood='oak',door='east'})
              local v=settlement.get()
              v.buildings.workshop={id='workshop',purpose='workshop',state='existing',
                footprint={x0=%d,x1=%d,z0=%d,z1=%d},entrance={x=%d,y=%d,z=%d}}
              v.buildings.north={footprint={x0=%d,x1=%d,z0=%d,z1=%d}}
              v.streetlights={{x=%d,y=%d,z=%d,fence='oak_fence',state='complete'}}
              v.roads.example={id='example',source=v.buildings.home.entrance,target=v.buildings.workshop.entrance,
                destination='workshop',route='%s',block='oak_slab',surface='boardwalk',state='complete',
                progress=6,lit=true,lights={1}}
              memory.set('settlement',v)
              memory.set('wide_fixture_ready',true)
            end
            local ok,reason=settlement.buildRoad('workshop')
            if not ok then memory.set('failure',reason) end
            return ok
            """.formatted(o.getX(), o.getX()+2, o.getZ()+4, o.getZ()+6, o.getY(),
                o.getX()+7, o.getX()+9, o.getZ()+9, o.getZ()+11, o.getX()+7, o.getY()+1, o.getZ()+8,
                o.getX()+4, o.getX()+8, o.getZ()+3, o.getZ()+4, o.getX()+5, o.getY()+1, o.getZ()+6, nodes);
        var policy = jobPolicy("widen", body);
        if (atPlacement) policy += RoadLightingQueueTests.swapAtClick("torch") + loseTorchReply();
        if (interruption == Interruption.REMOVAL) policy += loseOldTorchReply();
        String name = spawn(h, new BlockPos(3, 1, 5), policy);
        var folk = Folks.get(name);
        var inventory = folk.getInventory();
        for (var item : new ItemStack[]{new ItemStack(Items.OAK_SLAB,32), new ItemStack(Items.OAK_FENCE),
            new ItemStack(Items.TORCH,5), new ItemStack(Items.STONE_AXE), new ItemStack(Items.STONE_PICKAXE),
            new ItemStack(Items.STONE_SHOVEL)}) inventory.add(item);
        var named = new ItemStack(Items.TORCH, 2);
        named.setHoverName(Component.literal("Keep these personal lantern supplies"));
        int namedSlot = 8;
        if (interrupted) inventory.setItem(namedSlot, named.copy());
        int[] swappedSlot = {-1};
        boolean[] restored = {false}, requested = {false}, resumed = {false};
        int before = ReloadCoordinator.generation();
        if (interrupted) h.onEachTick(() -> {
            if (requested[0] && !resumed[0]) {
                if (!reloaded(h, folk, before)) return;
                h.assertTrue("true".equals(lua(name, """
                    local j=memory.get('__job')
                    return j and j.pending and j.pending.kind=='%s'
                        and j.id==memory.get('fixture_post_acted').id
                    """.formatted(atPlacement ? "road post placement" : "recovering owned torch post"))),
                    "native reload lost the actual torch edit journal");
                lua(name, "memory.set('fixture_post_resumed',true)");
                resumed[0] = true;
            }
            if (!inventory.items.stream().anyMatch(stack -> ItemStack.matches(stack, named))) {
                despawn(h, name);
                h.fail("relocating the lamp physically spent a carried named torch");
            }
            if (atPlacement && swappedSlot[0] < 0) {
                String requestedSlot = lua(name, "memory.get('fixture_slot') or -1");
                if (!requestedSlot.isEmpty() && !requestedSlot.startsWith("error:")) {
                    int slot = (int)Double.parseDouble(requestedSlot);
                    if (slot >= 0) {
                        var ordinary = inventory.getItem(slot);
                        h.assertTrue(slot != namedSlot && ordinary.is(Items.TORCH) && !ordinary.hasTag(),
                            "relocation did not reach its ordinary torch action");
                        inventory.setItem(slot, named.copy());
                        inventory.setItem(namedSlot, ordinary);
                        swappedSlot[0] = slot;
                        lua(name, "memory.set('fixture_swapped',true)");
                    }
                }
            } else if (atPlacement && !restored[0] && "refused".equals(lua(name, "memory.get('fixture_result')"))) {
                inventory.setItem(swappedSlot[0], inventory.getItem(namedSlot));
                inventory.setItem(namedSlot, named.copy());
                restored[0] = true;
                lua(name, "memory.set('fixture_restored',true)");
            }
            if (!requested[0] && "true".equals(lua(name, "memory.get('fixture_post_acted')~=nil"))) {
                String[] pos = lua(name, "local p=memory.get('fixture_post_acted');return p.x..','..p.y..','..p.z").split(",");
                var target = new BlockPos(Integer.parseInt(pos[0]), Integer.parseInt(pos[1]), Integer.parseInt(pos[2]));
                if (atPlacement) {
                    h.assertTrue(h.getLevel().getBlockState(target).is(Blocks.TORCH) && count(name, Items.TORCH) == 6,
                        "the actual replacement torch and single debit were missing before reload");
                    h.assertBlockPresent(Blocks.TORCH, new BlockPos(5, 2, 6));
                } else {
                    h.assertTrue(h.getLevel().getBlockState(target).isAir()
                        && target.equals(h.absolutePos(new BlockPos(5, 2, 6))), "the exact old torch was not physically removed");
                }
                h.assertBlockPresent(Blocks.OAK_FENCE, new BlockPos(5, 1, 6));
                lua(name, "tasks.cancel()");
                h.getLevel().getServer().saveEverything(true, false, true);
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "torch recovery reload not admitted");
                requested[0] = true;
            }
        });
        h.succeedWhen(() -> {
            String failure = lua(name, "memory.get('failure')");
            if (!failure.equals("nil")) h.fail(failure);
            if (!interrupted && !requested[0] && "true".equals(lua(name,
                "local p=settlement.get().streetlights[1];return p and p.relocation and p.relocation.fencePlaced or false"))) {
                requested[0] = true;
                ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0] && reloaded(h, folk, before), "post relocation reload pending");
            if (interrupted) h.assertTrue((!atPlacement || restored[0]) && resumed[0], "late slot refusal or torch edit resume did not occur");
            h.assertTrue("true".equals(lua(name, "memory.get('done')")), "two-wide road unfinished");
            h.assertTrue("true".equals(lua(name, """
                local v=settlement.get()
                return v.roads.example.width==2 and v.roads.example.state=='complete'
                    and v.streetlights[1].state=='complete' and v.streetlights[1].relocation==nil
                """)), "widening or relocation receipt incomplete");
            int tiles = 0, posts = 0;
            for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) {
                var surface = new BlockPos(x, 0, z);
                if (h.getBlockState(surface).is(Blocks.OAK_SLAB)) {
                    tiles++;
                    h.assertBlockPresent(Blocks.AIR, surface.above());
                    h.assertTrue(h.getBlockState(surface).getValue(SlabBlock.TYPE) == SlabType.BOTTOM, "widening made a top slab");
                }
                if (h.getBlockState(surface.above()).is(Blocks.OAK_FENCE)) {
                    posts++;
                    h.assertBlockPresent(Blocks.TORCH, surface.above(2));
                }
            }
            for (int x = 4; x <= 6; x++) for (int z : new int[]{5, 6}) h.assertBlockPresent(Blocks.OAK_SLAB, new BlockPos(x, 0, z));
            h.assertTrue(tiles + count(name, Items.OAK_SLAB) == 40, "widening duplicated or lost slabs");
            h.assertTrue(posts == 1 && count(name, Items.OAK_FENCE) == 1 && count(name, Items.TORCH) == (interrupted ? 7 : 5),
                "relocation material balance changed");
            h.assertBlockPresent(Blocks.AIR, new BlockPos(5, 1, 6));
            h.assertBlockPresent(Blocks.OAK_FENCE, new BlockPos(5, 1, 7));
            h.assertBlockPresent(Blocks.TORCH, new BlockPos(5, 2, 7));
            h.assertBlockPresent(Blocks.BRICKS, new BlockPos(4, 1, 7));
            h.assertBlockPresent(Blocks.WALL_TORCH, new BlockPos(4, 2, 6));
            despawn(h, name);
        });
    }
}
