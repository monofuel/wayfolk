package dev.monofuel.wayfolk.test;

import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.LoadedChests;
import dev.monofuel.wayfolk.Wayfolk;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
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

    @GameTest(template = "empty16", timeoutTicks = 120)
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

        helper.runAfterDelay(20, () -> {
            String aOnA = dev.monofuel.wayfolk.nim.Wayfolk.authority(aliceBot, aliceUuid);
            String bOnA = dev.monofuel.wayfolk.nim.Wayfolk.authority(aliceBot, bobUuid);
            String bOnB = dev.monofuel.wayfolk.nim.Wayfolk.authority(bobBot, bobUuid);
            String aOnB = dev.monofuel.wayfolk.nim.Wayfolk.authority(bobBot, aliceUuid);
            if (!"owner".equals(aOnA) || !"none".equals(bOnA) || !"owner".equals(bOnB) || !"none".equals(aOnB)) {
                cleanup(helper, obs, aliceBot, bobBot);
                helper.fail("ownership mismatch: aOnA=" + aOnA + " bOnA=" + bOnA + " bOnB=" + bOnB + " aOnB=" + aOnB);
                return;
            }
            // Bob sends a private message to Alice's bot — policy must refuse without starting work.
            dev.monofuel.wayfolk.nim.Wayfolk.onPrivateChat(aliceBot, 9002, "Bob", "chop 8 logs", bobUuid);
        });

        helper.runAfterDelay(60, () -> {
            String taskJson = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(aliceBot, "return tostring(bot.task().active)");
            boolean refused = replies.stream().anyMatch(r -> r.startsWith(aliceBot + "|") && r.toLowerCase().contains("assigned to"));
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
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 80)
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

    private static void cleanup(GameTestHelper helper, Folks.ReplyObserver obs, String... names) {
        Folks.removeReplyObserver(obs);
        for (String name : names) {
            dev.monofuel.wayfolk.nim.Wayfolk.clearOwner(name);
            Folks.despawn(helper.getLevel().getServer(), name);
        }
    }
}
