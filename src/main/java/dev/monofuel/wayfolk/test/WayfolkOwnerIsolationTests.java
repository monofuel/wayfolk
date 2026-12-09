package dev.monofuel.wayfolk.test;

import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.LoadedChests;
import dev.monofuel.wayfolk.Wayfolk;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicInteger;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Deterministic Forge integration tests for multi-owner bot authority,
 * cross-player isolation, and permission-free ordinary chest reads.
 */
@GameTestHolder("wayfolk_owners")
@PrefixGameTestTemplate(false)
public final class WayfolkOwnerIsolationTests {
    private WayfolkOwnerIsolationTests() {}

    private static FolkPlayer spawnAt(GameTestHelper helper, String name, BlockPos pos) {
        var server = helper.getLevel().getServer();
        Folks.despawn(server, name);
        if (!Folks.spawn(server, name)) {
            helper.fail("failed to spawn test folk " + name);
            return null;
        }
        FolkPlayer folk = Folks.get(name);
        if (folk == null) {
            helper.fail("spawned folk missing: " + name);
            return null;
        }
        folk.getInventory().clearContent();
        folk.teleportTo(helper.getLevel(), pos.getX() + 0.5, pos.getY(), pos.getZ() + 0.5, 0f, 0f);
        return folk;
    }

    private static void flatFloor(GameTestHelper helper, BlockPos origin, int width, int depth) {
        for (int dx = -1; dx < width + 1; dx++) {
            for (int dz = -1; dz < depth + 1; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.GRASS_BLOCK.defaultBlockState(), 3);
                for (int dy = 0; dy < 5; dy++) {
                    helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
            }
        }
    }

    private static void paceIfBusy() {
        if (dev.monofuel.wayfolk.nim.Wayfolk.pendingWrites() > 0 || !dev.monofuel.wayfolk.nim.Wayfolk.quiescent()) {
            try {
                Thread.sleep(5);
            } catch (InterruptedException ignored) {
                Thread.currentThread().interrupt();
            }
        }
    }

    @GameTest(template = "empty16", batch = "owners_basic", timeoutTicks = 240)
    public static void twoOwnersSeparateBotsAndRejectUnauthorizedOrders(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 8, 8);
        String aliceBot = "AliceFolk";
        String bobBot = "BobFolk";
        FolkPlayer aliceFolk = spawnAt(helper, aliceBot, origin.offset(1, 0, 1));
        FolkPlayer bobFolk = spawnAt(helper, bobBot, origin.offset(5, 0, 1));
        if (aliceFolk == null || bobFolk == null) return;

        String aliceUuid = UUID.nameUUIDFromBytes("test:alice".getBytes()).toString();
        String bobUuid = UUID.nameUUIDFromBytes("test:bob".getBytes()).toString();
        dev.monofuel.wayfolk.nim.Wayfolk.playerIdentity(9001, "Alice", aliceUuid);
        dev.monofuel.wayfolk.nim.Wayfolk.playerIdentity(9002, "Bob", bobUuid);
        dev.monofuel.wayfolk.nim.Wayfolk.assignOwner(aliceBot, aliceFolk.getUUID().toString(), aliceUuid, "Alice");
        dev.monofuel.wayfolk.nim.Wayfolk.assignOwner(bobBot, bobFolk.getUUID().toString(), bobUuid, "Bob");

        List<String> replies = new ArrayList<>();
        Folks.ReplyObserver obs = (speaker, recipient, text, isError) -> {
            if (!isError && speaker.equals(aliceBot)) replies.add(speaker + "|" + recipient + "|" + text);
        };
        Folks.addReplyObserver(obs);

        AtomicInteger stage = new AtomicInteger(0);
        AtomicInteger waitTicks = new AtomicInteger(0);
        helper.onEachTick(() -> {
            int s = stage.get();
            if (s == 0) {
                paceIfBusy();
                if (!"owner".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(aliceBot, aliceUuid))
                        || !"owner".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(bobBot, bobUuid))) {
                    return;
                }
                String bOnA = dev.monofuel.wayfolk.nim.Wayfolk.authority(aliceBot, bobUuid);
                String aOnB = dev.monofuel.wayfolk.nim.Wayfolk.authority(bobBot, aliceUuid);
                if (!"none".equals(bOnA) || !"none".equals(aOnB)) {
                    stage.set(99);
                    cleanup(helper, obs, aliceBot, bobBot);
                    helper.fail("ownership isolation mismatch: bOnA=" + bOnA + " aOnB=" + aOnB);
                    return;
                }
                // Bob sends a private message to Alice's bot — policy must refuse without starting work.
                dev.monofuel.wayfolk.nim.Wayfolk.onPrivateChat(aliceBot, 9002, "Bob", "chop 8 logs", bobUuid);
                stage.set(1);
                waitTicks.set(0);
            } else if (s == 1) {
                if (waitTicks.incrementAndGet() < 15) return;
                String taskJson = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(aliceBot, "return tostring(bot.task().active)");
                boolean refused = replies.stream().anyMatch(r -> r.startsWith(aliceBot + "|") && r.toLowerCase().contains("assigned to"));
                if (!refused && waitTicks.get() < 80) return;
                stage.set(99);
                cleanup(helper, obs, aliceBot, bobBot);
                if ("true".equals(taskJson)) {
                    helper.fail("AliceFolk started a task from unauthorized player Bob");
                    return;
                }
                if (!refused) {
                    helper.fail("expected AliceFolk to decline Bob's order, replies=" + replies);
                    return;
                }
                helper.succeed();
            }
        });
    }

    @GameTest(template = "empty16", batch = "owners_chests", timeoutTicks = 80)
    public static void ordinaryUnlabeledChestsCountWithoutPermissions(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 8, 8);
        BlockPos chestA = origin.offset(2, 0, 2);
        BlockPos chestB = origin.offset(5, 0, 2);
        helper.getLevel().setBlock(chestA, Blocks.CHEST.defaultBlockState(), 3);
        helper.getLevel().setBlock(chestB, Blocks.CHEST.defaultBlockState(), 3);
        if (helper.getLevel().getBlockEntity(chestA) instanceof ChestBlockEntity c) {
            c.setItem(0, new ItemStack(Items.WHEAT, 12));
            c.setChanged();
        }
        if (helper.getLevel().getBlockEntity(chestB) instanceof ChestBlockEntity c) {
            c.setItem(0, new ItemStack(Items.WHEAT, 7));
            c.setItem(1, new ItemStack(Items.CARROT, 5));
            c.setChanged();
        }
        String name = "StockFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 4));
        if (folk == null) return;

        helper.runAfterDelay(10, () -> {
            var root = LoadedChests.counts(folk, "");
            String json = root.toString();
            int wheat = root.getAsJsonObject("items").has("wheat")
                ? root.getAsJsonObject("items").get("wheat").getAsInt() : 0;
            int carrot = root.getAsJsonObject("items").has("carrot")
                ? root.getAsJsonObject("items").get("carrot").getAsInt() : 0;
            int chestAWheat = helper.getLevel().getBlockEntity(chestA) instanceof ChestBlockEntity c
                ? c.getItem(0).getCount() : -1;
            int chestBWheat = helper.getLevel().getBlockEntity(chestB) instanceof ChestBlockEntity c
                ? c.getItem(0).getCount() : -1;
            Folks.despawn(helper.getLevel().getServer(), name);
            if (!root.get("ok").getAsBoolean() || wheat < 19 || carrot < 5) {
                helper.fail("expected at least 19 wheat and 5 carrot from two unlabeled chests, got: " + json);
                return;
            }
            if (chestAWheat != 12 || chestBWheat != 7) {
                helper.fail("read-only count mutated chest contents: A=" + chestAWheat + " B=" + chestBWheat);
                return;
            }
            helper.succeed();
        });
    }

    @GameTest(template = "empty16", batch = "owners_delegate", timeoutTicks = 280)
    public static void ownerDelegationGrantAndRevokeControlsBotAccess(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 8, 8);
        String botName = "DelegateFolk";
        FolkPlayer folk = spawnAt(helper, botName, origin.offset(2, 0, 2));
        if (folk == null) return;

        String carolUuid = UUID.nameUUIDFromBytes("test:delegate-carol".getBytes()).toString();
        String daveUuid = UUID.nameUUIDFromBytes("test:delegate-dave".getBytes()).toString();
        dev.monofuel.wayfolk.nim.Wayfolk.playerIdentity(9101, "Carol", carolUuid);
        dev.monofuel.wayfolk.nim.Wayfolk.playerIdentity(9102, "Dave", daveUuid);
        dev.monofuel.wayfolk.nim.Wayfolk.assignOwner(botName, folk.getUUID().toString(), carolUuid, "Carol");

        List<String> replies = new ArrayList<>();
        Folks.ReplyObserver obs = (speaker, recipient, text, isError) -> {
            if (!isError && speaker.equals(botName)) replies.add(text);
        };
        Folks.addReplyObserver(obs);

        AtomicInteger stage = new AtomicInteger(0);
        helper.onEachTick(() -> {
            int s = stage.get();
            if (s == 0) {
                paceIfBusy();
                if (!"owner".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(botName, carolUuid))) return;
                String hook =
                    "function on_chat(sid, sender, text, key, recip, actor)\n" +
                    "  if text == 'grant_dave' then ownership.change('grant', 'Dave'); return end\n" +
                    "  if text == 'revoke_dave' then ownership.change('revoke', 'Dave'); return end\n" +
                    "  if ownership.authority() == 'none' then say('refused:' .. sender); return end\n" +
                    "  say('accepted:' .. sender .. ':' .. ownership.authority())\n" +
                    "end";
                dev.monofuel.wayfolk.nim.Wayfolk.evalLua(botName, hook);
                dev.monofuel.wayfolk.nim.Wayfolk.onPrivateChat(botName, 9101, "Carol", "grant_dave", carolUuid);
                stage.set(1);
            } else if (s == 1) {
                paceIfBusy();
                if (!"delegate".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(botName, daveUuid))) return;
                dev.monofuel.wayfolk.nim.Wayfolk.onPrivateChat(botName, 9102, "Dave", "check_access", daveUuid);
                stage.set(2);
            } else if (s == 2) {
                if (replies.stream().noneMatch(r -> r.contains("accepted:Dave:delegate"))) return;
                dev.monofuel.wayfolk.nim.Wayfolk.onPrivateChat(botName, 9101, "Carol", "revoke_dave", carolUuid);
                stage.set(3);
            } else if (s == 3) {
                paceIfBusy();
                if (!"none".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(botName, daveUuid))) return;
                dev.monofuel.wayfolk.nim.Wayfolk.onPrivateChat(botName, 9102, "Dave", "check_access", daveUuid);
                stage.set(4);
            } else if (s == 4) {
                if (replies.stream().noneMatch(r -> r.contains("refused:Dave"))) return;
                stage.set(99);
                cleanup(helper, obs, botName);
                helper.succeed();
            }
        });
    }

    @GameTest(template = "empty16", batch = "owners_overlap", timeoutTicks = 200)
    public static void twoOwnersOverlappingTasksAndMemoryStayIsolated(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 10, 10);
        String botA = "OverlapEveFolk";
        String botB = "OverlapFrankFolk";
        FolkPlayer folkA = spawnAt(helper, botA, origin.offset(1, 0, 1));
        FolkPlayer folkB = spawnAt(helper, botB, origin.offset(1, 0, 7));
        if (folkA == null || folkB == null) return;

        folkA.getInventory().add(new ItemStack(Items.OAK_PLANKS, 16));
        folkB.getInventory().add(new ItemStack(Items.COBBLESTONE, 16));

        String eveUuid = UUID.nameUUIDFromBytes("test:overlap-eve".getBytes()).toString();
        String frankUuid = UUID.nameUUIDFromBytes("test:overlap-frank".getBytes()).toString();
        dev.monofuel.wayfolk.nim.Wayfolk.assignOwner(botA, folkA.getUUID().toString(), eveUuid, "Eve");
        dev.monofuel.wayfolk.nim.Wayfolk.assignOwner(botB, folkB.getUUID().toString(), frankUuid, "Frank");

        BlockPos targetA = origin.offset(7, 0, 1);
        BlockPos targetB = origin.offset(7, 0, 7);

        helper.runAfterDelay(15, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(botA,
                String.format("memory.set('secret', 'alice_only'); bot.goto_pos(%d, %d, %d, 1.5)",
                    targetA.getX(), targetA.getY(), targetA.getZ()));
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(botB,
                String.format("memory.set('secret', 'bob_only'); bot.goto_pos(%d, %d, %d, 1.5)",
                    targetB.getX(), targetB.getY(), targetB.getZ()));
        });

        helper.runAfterDelay(160, () -> {
            String memA = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(botA, "return tostring(memory.get('secret'))");
            String memB = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(botB, "return tostring(memory.get('secret'))");
            boolean aReached = folkA.blockPosition().distManhattan(targetA) <= 3;
            boolean bReached = folkB.blockPosition().distManhattan(targetB) <= 3;
            boolean invIsolated = folkA.getInventory().countItem(Items.OAK_PLANKS) == 16
                && folkA.getInventory().countItem(Items.COBBLESTONE) == 0
                && folkB.getInventory().countItem(Items.COBBLESTONE) == 16
                && folkB.getInventory().countItem(Items.OAK_PLANKS) == 0;
            dev.monofuel.wayfolk.nim.Wayfolk.clearOwner(botA);
            dev.monofuel.wayfolk.nim.Wayfolk.clearOwner(botB);
            Folks.despawn(helper.getLevel().getServer(), botA);
            Folks.despawn(helper.getLevel().getServer(), botB);
            if (!"alice_only".equals(memA) || !"bob_only".equals(memB) || !aReached || !bReached || !invIsolated) {
                helper.fail("two-owner isolation failed: memA=" + memA + " memB=" + memB
                    + " aReached=" + aReached + " bReached=" + bReached + " invIsolated=" + invIsolated);
                return;
            }
            helper.succeed();
        });
    }

    private static void cleanup(GameTestHelper helper, Folks.ReplyObserver obs, String... names) {
        Folks.removeReplyObserver(obs);
        for (String name : names) {
            dev.monofuel.wayfolk.nim.Wayfolk.clearOwner(name);
            Folks.despawn(helper.getLevel().getServer(), name);
        }
    }
}
