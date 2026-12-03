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
import java.util.ArrayList;
import java.util.List;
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
    @GameTest(template="empty64x16", timeoutTicks=10000, batch="remote_model")
    public static void localModelCarriesNaturalRequestThroughToDelivery(GameTestHelper helper) throws Exception {
        String modelUrl = System.getenv("WAYFOLK_REMOTE_TEST_REAL_MODEL_URL");
        helper.assertTrue(modelUrl != null && !modelUrl.isBlank(), "set WAYFOLK_REMOTE_TEST_REAL_MODEL_URL for real inference");
        String scenario = System.getenv().getOrDefault("WAYFOLK_REMOTE_TEST_SCENARIO", "bench");
        helper.assertTrue(List.of("bench", "iron").contains(scenario), "unknown remote model scenario");
        boolean iron = scenario.equals("iron");
        System.out.println("Model fixture: remote/" + scenario);
        String name = RemoteInboxTests.BOT;
        var server = helper.getLevel().getServer();
        helper.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        helper.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        WayfolkTests.floor(helper);
        List<BlockPos> ore = new ArrayList<>(), stone = new ArrayList<>();
        if (iron) {
            for (int x = -1; x <= 27; x++) for (int z = -1; z <= 16; z++) {
                boolean edge = x == -1 || x == 27 || z == -1 || z == 16;
                helper.setBlock(x, 0, z, edge ? Blocks.BEDROCK : Blocks.GRASS_BLOCK);
                for (int y = 1; y <= 8; y++) helper.setBlock(x, y, z, edge || y == 8 ? Blocks.BEDROCK : Blocks.AIR);
            }
            // The ore face is exposed to the ordinary quarry approach.
            for (int x=3; x<=16; x++) for (int z=2; z<=3; z++) for (int y=1; y<=2; y++) {
                var cell = new BlockPos(x, y, z);
                if (z==3 && y==2 && x>=8 && x<=10) {
                    helper.setBlock(cell, Blocks.IRON_ORE);
                    ore.add(cell);
                } else {
                    helper.setBlock(cell, Blocks.STONE);
                    stone.add(cell);
                }
            }
        }
        var inbox = iron ? new BlockPos(5, 1, 11) : new BlockPos(3, 1, 8);
        helper.setBlock(inbox, Blocks.CHEST);
        NewOwnerWoodTests.label(helper, inbox, iron ? "Tools" : "Drop Off");
        var trunk = new BlockPos(11, 1, iron ? 9 : 7);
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
        String goal = iron ? "Make one iron pickaxe and put it in shared storage."
            : "Could you make me one crafting bench and leave it in the Drop Off chest?";
        var output = iron ? Items.IRON_PICKAXE : Items.CRAFTING_TABLE;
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
                    helper.assertTrue(WayfolkTests.stored(helper, inbox, output) == 1, "the exact original output was not delivered");
                    helper.assertBlockPresent(Blocks.OAK_SAPLING, trunk);
                    for (int y=1; y<4; y++) helper.assertBlockPresent(Blocks.AIR, trunk.above(y));
                    if (iron) {
                        helper.assertTrue(ore.stream().allMatch(cell -> helper.getBlockState(cell).isAir()),
                            "three newly mined iron ore blocks were required");
                        helper.assertTrue(stone.stream().filter(cell -> helper.getBlockState(cell).isAir()).count() == 11,
                            "the stone pick and furnace must come from eleven quarry cuts");
                    }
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
