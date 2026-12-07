package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import java.util.ArrayList;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.LeavesBlock;
import net.minecraft.world.phys.AABB;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Private order over an uneven 2x2 natural trunk, with independent cuts and delivery. */
@GameTestHolder("wayfolk_uneven_crown")
@PrefixGameTestTemplate(false)
public class UnevenCrownTests {
    private enum DropSetup { NONE, CANOPY, GROUND, CROWDED_CANOPY, DELAYED_GROUND }

    @GameTest(template = "empty64x16", timeoutTicks = 3500)
    public static void completesAllColumnsBeforeDeliveringTheHarvest(GameTestHelper h) {
        completeCrown(h, false, false);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 3500, batch = "crown_drop")
    public static void collectsALogCaughtInTheSelectedCrown(GameTestHelper h) {
        completeCrown(h, false, false, false, DropSetup.CANOPY);
    }

    @GameTest(templateNamespace = "wayfolk_crowded_crown", template = "empty64x16",
        timeoutTicks = 3500, batch = "crowded_crown")
    public static void collectsCrownAndGroundLogsAmongUnrelatedDrops(GameTestHelper h) {
        completeCrown(h, false, false, false, DropSetup.CROWDED_CANOPY);
    }

    @GameTest(templateNamespace = "wayfolk_loaded_wood_saplings", template = "empty64x16", timeoutTicks = 3500)
    public static void gathersTheSelectedTreesSaplingFromAnUnlabeledChest(GameTestHelper h) {
        completeCrown(h, true, false);
    }

    static void completeCrown(GameTestHelper h, boolean fetchSapling, boolean distantDelivery) {
        completeCrown(h, fetchSapling, distantDelivery, false, DropSetup.NONE);
    }

    static void completeDistantCrown(GameTestHelper h) {
        completeDistantCrown(h, false);
    }

    static void completeDistantCrown(GameTestHelper h, boolean looseGroundDrop) {
        completeCrown(h, false, false, true, looseGroundDrop ? DropSetup.GROUND : DropSetup.NONE);
    }

    static void completeDistantCrownWithDelayedPickup(GameTestHelper h) {
        completeCrown(h, false, false, true, DropSetup.DELAYED_GROUND);
    }

    private static void completeCrown(GameTestHelper h, boolean fetchSapling, boolean distantDelivery,
            boolean distantTree, DropSetup drops) {
        boolean catchDrop = drops == DropSetup.CANOPY || drops == DropSetup.CROWDED_CANOPY;
        boolean delayedPickup = drops == DropSetup.DELAYED_GROUND;
        boolean looseGroundDrop = drops == DropSetup.GROUND || delayedPickup;
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        if (fetchSapling || distantDelivery || distantTree) {
            int eastWall = distantTree ? 43 : 38;
            for (int x = 1; x <= eastWall; x++) for (int z = 2; z < 14; z++) {
                h.setBlock(x, 0, z, Blocks.STONE);
                for (int y = 1; y <= 8; y++) {
                    boolean edge = x == 1 || x == eastWall || z == 2 || z == 13 || y == 8;
                    h.setBlock(x, y, z, edge ? Blocks.GLASS : Blocks.AIR);
                }
            }
        } else WayfolkTests.floor(h);
        var stump = new BlockPos(distantTree ? 38 : distantDelivery ? 22 : 12, 1, 7);
        var destination = new BlockPos(distantDelivery ? 36 : 5, 1, 10);
        var otherChest = new BlockPos(4, 1, 8);
        h.setBlock(destination, Blocks.CHEST);
        NewOwnerWoodTests.label(h, destination, "Log Order");
        h.setBlock(otherChest, Blocks.CHEST);
        var supply = new BlockPos(36, 1, 8);
        var namedSupply = new ItemStack(Items.SPRUCE_SAPLING, 2);
        namedSupply.setHoverName(Component.literal("Display saplings"));
        if (fetchSapling) {
            h.setBlock(supply, Blocks.CHEST);
            var inventory = (Container) h.getBlockEntity(supply);
            inventory.setItem(0, namedSupply.copy());
            inventory.setItem(1, new ItemStack(Items.SPRUCE_SAPLING, 3));
        }
        var leaves = Blocks.SPRUCE_LEAVES.defaultBlockState().setValue(LeavesBlock.PERSISTENT, true);
        var logs = new ArrayList<BlockPos>();
        for (int dx = 0; dx <= 1; dx++) for (int dz = 0; dz <= 1; dz++) {
            var root = stump.offset(dx, 0, dz);
            h.setBlock(root.below(), Blocks.GRASS_BLOCK);
            int height = 3 + dx + (1 - dz);
            for (int y = 0; y < height; y++) {
                var at = root.above(y);
                h.setBlock(at, Blocks.SPRUCE_LOG);
                logs.add(at);
            }
        }
        for (int dx = -1; dx <= 2; dx++) for (int dz = -1; dz <= 2; dz++)
            h.setBlock(stump.offset(dx, 5, dz), leaves);
        var shelf = stump.offset(-1, 3, 0);
        if (catchDrop) h.setBlock(shelf, leaves);
        var litter = drops == DropSetup.CROWDED_CANOPY ? MiningApproachTests.putPickupClutter(h, 10.5, 6.5)
            : java.util.List.<ItemEntity>of();
        var owner = NewOwnerWoodTests.player(h, catchDrop ? "CrownDropOwner" : "CrownOwner", new BlockPos(6, 1, 12));
        String ownerId = owner.getUUID().toString();
        var policy = OrdinaryCraftSupplyTests.requestPolicy("gather_wood",
            "{name='Log Order',items={{item='spruce_log',count=16}}}");
        if (looseGroundDrop) policy += """
            local actualPickup=collectDrops
            function collectDrops(radius,timeout,wanted,source)
              local started=tick
              local before=countItem('^spruce_log$')
              local ok=actualPickup(radius,timeout,wanted,source)
              local observed={}
              for _,drop in ipairs(drops) do
                if drop.item=='spruce_log' then
                  observed[#observed+1]=string.format('%.3f,%.3f,%.3f x%d',drop.x,drop.y,drop.z,drop.count)
                end
              end
              log(string.format('fixture pickup: %s ticks=%d gained=%d feet=%.3f,%.3f,%.3f complete=%s drops=%s',
                tostring(ok),tick-started,countItem('^spruce_log$')-before,me.x,me.y,me.z,tostring(dropsComplete),
                table.concat(observed,';')))
              return ok
            end
            """;
        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), policy);
        if (distantDelivery) {
            var target = h.absolutePos(destination);
            h.assertTrue(h.getLevel().hasChunkAt(target) && Folks.get(name).blockPosition().distSqr(target) > 24 * 24,
                "the exact named destination must be loaded beyond the old observation radius");
        }
        if (distantTree) {
            var target = h.absolutePos(stump);
            var bot = Folks.get(name);
            var from = h.absolutePos(destination);
            h.assertTrue(h.getLevel().getChunkSource().getChunkNow(target.getX() >> 4, target.getZ() >> 4) != null
                && bot.blockPosition().distSqr(target) > 24 * 24 && from.distSqr(target) > 24 * 24,
                "the source tree must be loaded beyond the local search from both the bot and the destination");
        }
        var inventory = Folks.get(name).getInventory();
        var named = new ItemStack(Items.SPRUCE_LOG, 2);
        named.setHoverName(Component.literal("Keep these named logs"));
        inventory.setItem(0, new ItemStack(Items.IRON_AXE));
        var sapling = new ItemStack(Items.SPRUCE_SAPLING);
        if (fetchSapling) sapling.setHoverName(Component.literal("Keepsake sapling"));
        inventory.setItem(1, sapling.copy());
        inventory.setItem(2, named.copy());
        h.runAfterDelay(3, () -> {
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(),
                "Harvest sixteen spruce logs and put them in Log Order.", ownerId);
        });
        int[] reload = {-1};
        boolean[] finished = {false};
        boolean[] retainedPickup = {false};
        ItemEntity[] caught = {null};
        h.onEachTick(() -> {
            if (finished[0]) return;
            int standing = 0;
            for (var at : logs) if (h.getBlockState(at).is(Blocks.SPRUCE_LOG)) standing++;
            if (catchDrop && caught[0] == null && standing < logs.size()) {
                // Put an actual vanilla drop on a leaf to reproduce the landing
                // deterministically, without adding a log to the world or inventory.
                var actual = h.absolutePos(stump);
                var loose = h.getLevel().getEntitiesOfClass(ItemEntity.class, new AABB(actual).inflate(5),
                    item -> item.getItem().is(Items.SPRUCE_LOG) && item.getItem().getCount() == 1);
                if (!loose.isEmpty()) {
                    caught[0] = loose.get(0);
                    var landing = h.absolutePos(shelf).above();
                    caught[0].setPos(landing.getX() + .5, landing.getY() + .01, landing.getZ() + .5);
                    caught[0].setDeltaMovement(Vec3.ZERO);
                }
            }
            if (looseGroundDrop && caught[0] == null && standing == 0) {
                var root = h.absolutePos(stump);
                var loose = h.getLevel().getEntitiesOfClass(ItemEntity.class, new AABB(root).inflate(6),
                    item -> item.getItem().is(Items.SPRUCE_LOG) && item.getItem().getCount() == 1);
                if (!loose.isEmpty()) {
                    // Re-create the saved landing with an item the actual tree dropped.
                    caught[0] = loose.get(0);
                    caught[0].setPos(root.getX() + 2.653774417448325, root.getY(), root.getZ() + 2.947964696276163);
                    caught[0].setDeltaMovement(Vec3.ZERO);
                    if (delayedPickup) {
                        // Pause this one vanilla drop without merging other harvested logs into it.
                        var delayed = caught[0];
                        delayed.setNeverPickUp();
                        h.runAfterDelay(600, delayed::setNoPickUpDelay);
                    }
                }
            }
            String status = WayfolkTests.lua(name,
                "local r=(memory.get('requests') or {})[1];return r and r.status");
            if (reload[0] < 0 && standing > 0 && standing < logs.size() && status.equals("working")) {
                reload[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "mid-trunk reload did not start");
                return;
            }
            int stored = WayfolkTests.stored(h, destination, Items.SPRUCE_LOG);
            if (status.equals("blocked")) {
                String reason = WayfolkTests.lua(name, "memory.get('requests')[1].error");
                if (delayedPickup && !retainedPickup[0]) {
                    h.assertTrue(standing == 0 && caught[0] != null && caught[0].isAlive() && stored == 15,
                        "the real delayed drop and fifteen delivered logs were not observed");
                    h.assertTrue("true".equals(WayfolkTests.lua(name,
                        "local cut=forestry.pendingCut();return cut and cut.phase=='collecting' and cut.pickupProblem~=nil")),
                        "the unfinished pickup was forgotten after felling the tree: " + reason);
                    retainedPickup[0] = true;
                }
                if (delayedPickup && retainedPickup[0]) return;
                var loose = h.getLevel().getEntitiesOfClass(ItemEntity.class, new AABB(h.absolutePos(stump)).inflate(6),
                    item -> item.getItem().is(Items.SPRUCE_LOG));
                var remainingDrops = loose.stream()
                    .map(item -> item.getItem().getCount() + " at " + item.position()).toList();
                h.fail("uneven tree blocked with " + standing + " logs still standing and " + stored + " delivered: "
                    + reason + "; loose spruce logs=" + remainingDrops
                    + (catchDrop ? "; caught drop=" + (caught[0] != null && caught[0].isAlive()) : ""));
            }
            if (!status.equals("done")) return;
            h.assertTrue(reload[0] >= 0 && ReloadCoordinator.generation() > reload[0],
                "tree completion did not cross the actual native reload");
            h.assertTrue(standing == 0 && stored == 16 && WayfolkTests.stored(h, otherChest, Items.SPRUCE_LOG) == 0,
                "the original crown or named destination was incomplete");
            if (catchDrop) {
                h.assertTrue(caught[0] != null && !caught[0].isAlive(), "the actual caught log was not recovered");
                h.assertBlockPresent(Blocks.AIR, shelf);
                h.assertBlockPresent(Blocks.SPRUCE_LEAVES, stump.offset(2, 5, 2));
            }
            if (looseGroundDrop) h.assertTrue(caught[0] != null && !caught[0].isAlive(),
                "the actual settled ground log was not collected");
            if (delayedPickup) h.assertTrue(retainedPickup[0], "the case did not cross a retained pickup");
            h.assertTrue(litter.stream().allMatch(ItemEntity::isAlive)
                && WayfolkTests.count(name, Items.STICK) == 0, "harvest moved unrelated items");
            h.assertBlockPresent(Blocks.SPRUCE_SAPLING, stump);
            if (fetchSapling) {
                var source = (Container) h.getBlockEntity(supply);
                h.assertTrue(ItemStack.matches(source.getItem(0), namedSupply)
                        && source.getItem(1).is(Items.SPRUCE_SAPLING) && source.getItem(1).getCount() == 2
                        && ItemStack.matches(inventory.getItem(1), sapling),
                    "exactly one ordinary sapling should leave the original chest; named copies stay");
            }
            h.assertTrue(ItemStack.matches(inventory.getItem(2), named) && inventory.getItem(0).getDamageValue() >= 16,
                "harvest spent named stock or credited cuts without tool wear");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1]
                return r.actor=='%s' and r.recipient=='%s' and r.exactWood.count==16
                  and r.wood.stored.spruce_log==16 and not memory.get('forestry_cut') and not memory.get('__transfer')
                """.formatted(ownerId, ownerId))), "the accepted private goal or its receipts changed");
            if (distantDelivery) h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1]
                return r.requestedDestination=='Log Order' and #((memory.get('storage') or {}).wood or {})==0
                  and #(memory.get('shared_storage') or {})==0
                """)), "the requested destination or absence of chest registration changed");
            finished[0] = true;
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }
}
