package dev.monofuel.wayfolk.test;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.RemoteBots;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.storage.LevelResource;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_remote_model")
@PrefixGameTestTemplate(false)
public final class RemoteModelTests {
    @GameTest(template="empty16", timeoutTicks=10000, batch="remote_model")
    public static void localModelCraftsBenchFromObservedTimber(GameTestHelper helper) throws Exception {
        System.out.println("Model fixture: remote/bench");
        String modelUrl = System.getenv("WAYFOLK_REMOTE_TEST_REAL_MODEL_URL");
        helper.assertTrue(modelUrl != null && !modelUrl.isBlank(), "set WAYFOLK_REMOTE_TEST_REAL_MODEL_URL for real inference");
        String name = RemoteInboxTests.BOT;
        var server = helper.getLevel().getServer();
        helper.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        helper.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        WayfolkTests.floor(helper);
        var inbox = new BlockPos(3, 1, 8);
        helper.setBlock(inbox, Blocks.CHEST);
        NewOwnerWoodTests.label(helper, inbox, "Drop Off");
        var trunk = new BlockPos(11, 1, 7);
        helper.setBlock(trunk.below(), Blocks.GRASS_BLOCK);
        for (int y=0; y<4; y++) helper.setBlock(trunk.above(y), Blocks.OAK_LOG);
        helper.setBlock(trunk.above(4), Blocks.OAK_LEAVES);
        for (BlockPos leaf : new BlockPos[]{trunk.above(3).north(), trunk.above(3).south(), trunk.above(3).east(), trunk.above(3).west()}) {
            helper.setBlock(leaf, Blocks.OAK_LEAVES);
        }
        Path root = server.getWorldPath(LevelResource.ROOT);
        String token = UUID.randomUUID().toString();
        int port;
        try (var socket = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) { port = socket.getLocalPort(); }
        Files.writeString(root.resolve("wayfolk-remote.json"), "{\"port\":" + port + ",\"bots\":{\"" + name + "\":\"" + token + "\"}}");
        RemoteBots.start(server);
        var folk = Folks.get(name);
        helper.assertTrue(folk != null, "dedicated remote actor did not spawn");
        var start = Vec3.atBottomCenterOf(helper.absolutePos(new BlockPos(5, 1, 7)));
        folk.teleportTo(helper.getLevel(), start.x, start.y, start.z, 90, 0);
        folk.getInventory().setItem(2, new ItemStack(Items.OAK_SAPLING));
        var witness = new RemoteInboxTests.Witness();
        var player = RemoteInboxTests.human(server, "ModelWitness", witness);
        Path state = root.resolve("real-model-controller.json").toAbsolutePath();
        Path log = root.resolve("real-model-controller.log").toAbsolutePath();
        String endpoint = "http://" + InetAddress.getLoopbackAddress().getHostName() + ":" + port;
        String greeting = "Hey! It's a nice morning, isn't it?";
        String goal = "Could you make me one crafting bench and leave it in the Drop Off chest?";
        Process controller = RemoteInboxTests.startController(state, log, endpoint, token, modelUrl);
        int[] stage = {0};
        helper.onEachTick(() -> {
            boolean finish = false;
            try {
                helper.assertTrue(controller.isAlive(), "controller exited before the real-model outcome");
                helper.assertTrue(helper.getTick() < 9500, "real-model scenario timed out at stage " + stage[0]);
                Thread.sleep(20);
                JsonObject journal = Files.exists(state) ? JsonParser.parseString(Files.readString(state)).getAsJsonObject() : new JsonObject();
                if (stage[0] == 0 && journal.has("inbox")) {
                    ReloadCoordinator.chat(player.getId(), player.getGameProfile().getName(), "@" + name + " " + greeting, player.getUUID().toString());
                    stage[0]++;
                } else if (stage[0] == 1 && settled(journal, greeting)) {
                    helper.assertTrue(RemoteInboxTests.done(journal) && witness.contains("<" + name + ">"),
                        "natural greeting did not produce a player-visible reply");
                    ReloadCoordinator.chat(player.getId(), player.getGameProfile().getName(), "@" + name + " " + goal, player.getUUID().toString());
                    stage[0]++;
                } else if (stage[0] == 2 && settled(journal, goal)) {
                    helper.assertTrue(RemoteInboxTests.done(journal), journal.getAsJsonObject("job").get("outcome").toString());
                    helper.assertTrue(WayfolkTests.stored(helper, inbox, Items.CRAFTING_TABLE) == 1, "one original bench was not delivered");
                    helper.assertBlockPresent(Blocks.OAK_SAPLING, trunk);
                    for (int y=1; y<4; y++) helper.assertBlockPresent(Blocks.AIR, trunk.above(y));
                    finish = true;
                }
            } catch (Exception e) {
                finish = true;
                throw new IllegalStateException(e);
            } finally {
                if (finish) {
                    try { RemoteInboxTests.stop(controller); }
                    catch (Exception e) { throw new IllegalStateException(e); }
                    finally {
                        RemoteBots.stop();
                        Folks.despawn(server, name);
                        server.getPlayerList().remove(player);
                    }
                }
            }
            if (finish) helper.succeed();
        });
    }

    private static boolean settled(JsonObject state, String text) {
        var job = state.getAsJsonObject("job");
        return job != null && job.has("outcome") && job.getAsJsonObject("message").get("text").getAsString().equals(text);
    }
}
