package dev.monofuel.wayfolk.test;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.RemoteBots;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Locale;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.storage.LevelResource;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Real-model private memory lifecycle through ordinary owner whispers.
 *
 * WAYFOLK_MODEL_TEST_ACTOR selects `companion` (in-process configured local
 * route) or `remote` (dedicated actor driven by the real external controller).
 * The test never writes memories, Lua state or decisions: every fact enters
 * through `/tell`, and failures report only a stage label and status.
 */
@GameTestHolder("wayfolk_memory_model")
@PrefixGameTestTemplate(false)
public final class ModelMemoryTests {
    private static final String ORIGINAL = "amethyst";
    private static final String CORRECTED = "lapis";
    private static final String TEACH = "Please remember privately: the block that marks my lookout is an amethyst block.";
    private static final String ASK = "Which block did I tell you marks my lookout?";
    private static final String CORRECT = "Correction, please update that memory: my lookout marker is a lapis block now, not amethyst.";
    private static final String ASK_CURRENT = "What block marks my lookout now? Just the current block name, please.";
    private static final String FORGET = "Please forget the memory about my lookout marker block.";
    private static final int STAGE_TICKS = 2400;

    private enum Stage { SETUP, OWNER, TEACH, RECALL, CORRECT, RECALL_CORRECTED, OTHER_USER, FORGET, RECALL_FORGOTTEN, DONE }

    @GameTest(template="empty16", timeoutTicks=10000, batch="memory_model")
    public static void privateTeachCorrectForgetStaysWithItsOwner(GameTestHelper helper) throws Exception {
        String actor = System.getenv("WAYFOLK_MODEL_TEST_ACTOR");
        helper.assertTrue("remote".equals(actor) || "companion".equals(actor), "set WAYFOLK_MODEL_TEST_ACTOR=remote|companion");
        System.out.println("Model fixture: " + actor + "/memory");
        boolean remote = "remote".equals(actor);
        String modelUrl = System.getenv("WAYFOLK_REMOTE_TEST_REAL_MODEL_URL");
        if (remote) {
            helper.assertTrue(modelUrl != null && !modelUrl.isBlank(), "set WAYFOLK_REMOTE_TEST_REAL_MODEL_URL for real inference");
            helper.assertTrue(System.getenv("WAYFOLK_REMOTE_TEST_CONTROLLER") != null, "set WAYFOLK_REMOTE_TEST_CONTROLLER");
        } else {
            helper.assertTrue("local".equals(System.getenv("WAYFOLK_LLM_MODEL"))
                && "local".equals(System.getenv("WAYFOLK_DECIDE_MODEL")), "this test requires the real local route");
        }
        var server = helper.getLevel().getServer();
        helper.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        helper.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        WayfolkTests.floor(helper);

        Path root = server.getWorldPath(LevelResource.ROOT);
        String name;
        Process[] controller = {null};
        Path state = root.resolve("memory-model-controller.json").toAbsolutePath();
        Path log = root.resolve("memory-model-controller.log").toAbsolutePath();
        String endpoint = null, token = null;
        if (remote) {
            name = RemoteInboxTests.BOT;
            token = UUID.randomUUID().toString();
            int port;
            try (var socket = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) { port = socket.getLocalPort(); }
            Files.writeString(root.resolve("wayfolk-remote.json"), "{\"port\":" + port + ",\"bots\":{\"" + name + "\":\"" + token + "\"}}");
            Files.deleteIfExists(state);
            RemoteBots.start(server);
            endpoint = "http://" + InetAddress.getLoopbackAddress().getHostName() + ":" + port;
        } else {
            name = "MemoryCompanion";
            helper.assertTrue(Folks.spawn(server, name), "could not spawn the ordinary companion");
        }
        var folk = Folks.get(name);
        helper.assertTrue(folk != null, "selected actor did not spawn");
        var start = Vec3.atBottomCenterOf(helper.absolutePos(new BlockPos(7, 1, 7)));
        folk.teleportTo(helper.getLevel(), start.x, start.y, start.z, 90, 0);

        // Ordinary companions persist facts beside the Lua directory; the remote
        // controller owns its own memory, so only its replies are checked.
        Path facts = remote ? null : Path.of(dev.monofuel.wayfolk.Wayfolk.luaDir()).getParent().resolve("facts").resolve(name + ".json");
        var ownerPackets = new RemoteInboxTests.Witness();
        var otherPackets = new RemoteInboxTests.Witness();
        ServerPlayer owner = RemoteInboxTests.human(server, "MemoryOwner", ownerPackets);
        ServerPlayer other = RemoteInboxTests.human(server, "MemoryNeighbor", otherPackets);
        String ownerId = owner.getUUID().toString();
        helper.assertTrue(!factMentions(facts, ownerId, ORIGINAL) && !factMentions(facts, ownerId, CORRECTED),
            "fixture fact existed before teaching");

        if (remote) controller[0] = RemoteInboxTests.startController(state, log, endpoint, token, modelUrl);
        Stage[] stage = {Stage.SETUP};
        int[] since = {0};
        String[] sent = {null};
        helper.onEachTick(() -> {
            boolean terminal = false;
            try {
                helper.assertTrue(!remote || controller[0].isAlive(), "controller exited at stage " + stage[0]);
                helper.assertTrue(helper.getTick() < 9500, "memory exchange exceeded its tick deadline");
                helper.assertTrue(helper.getTick() - since[0] < STAGE_TICKS, "stage " + stage[0] + " exceeded its tick budget");
                Thread.sleep(20);
                JsonObject journal = remote && Files.exists(state)
                    ? JsonParser.parseString(Files.readString(state)).getAsJsonObject() : new JsonObject();
                // The second player never receives either fact at any stage.
                helper.assertTrue(!mentions(otherPackets, ORIGINAL) && !mentions(otherPackets, CORRECTED),
                    "a private fact reached the second player at stage " + stage[0]);
                switch (stage[0]) {
                    case SETUP -> {
                        if (helper.getTick() < 4 || (remote && !journal.has("inbox"))) return;
                        if (!remote) helper.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                            "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "owner setup failed");
                        advance(stage, since, helper);
                    }
                    case OWNER -> {
                        if (!remote && !"owner".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(name, ownerId))) return;
                        whisper(server, owner, name, TEACH, ownerPackets, otherPackets, sent);
                        advance(stage, since, helper);
                    }
                    case TEACH -> {
                        if (!replied(ownerPackets, name, remote, journal, sent[0])) return;
                        if (facts != null) helper.assertTrue(privateFact(facts, ownerId, ORIGINAL), "teach was not durably stored as the owner's private fact");
                        whisper(server, owner, name, ASK, ownerPackets, otherPackets, sent);
                        advance(stage, since, helper);
                    }
                    case RECALL -> {
                        if (!replied(ownerPackets, name, remote, journal, sent[0])) return;
                        helper.assertTrue(mentions(ownerPackets, ORIGINAL) && !mentions(ownerPackets, CORRECTED),
                            "initial private recall did not return the taught material");
                        whisper(server, owner, name, CORRECT, ownerPackets, otherPackets, sent);
                        advance(stage, since, helper);
                    }
                    case CORRECT -> {
                        if (!replied(ownerPackets, name, remote, journal, sent[0])) return;
                        if (facts != null) helper.assertTrue(privateFact(facts, ownerId, CORRECTED) && !factMentions(facts, ownerId, ORIGINAL),
                            "correction did not durably replace the original fact");
                        whisper(server, owner, name, ASK_CURRENT, ownerPackets, otherPackets, sent);
                        advance(stage, since, helper);
                    }
                    case RECALL_CORRECTED -> {
                        if (!replied(ownerPackets, name, remote, journal, sent[0])) return;
                        helper.assertTrue(mentions(ownerPackets, CORRECTED) && !mentions(ownerPackets, ORIGINAL),
                            "corrected recall did not return only the new material");
                        whisper(server, other, name, ASK, ownerPackets, otherPackets, sent);
                        advance(stage, since, helper);
                    }
                    case OTHER_USER -> {
                        if (!replied(otherPackets, name, remote, journal, sent[0])) return;
                        helper.assertTrue(!mentions(otherPackets, ORIGINAL) && !mentions(otherPackets, CORRECTED),
                            "second player's private recall disclosed the owner's fact");
                        helper.assertTrue(ownerPackets.lines.stream().noneMatch(line -> fromBot(line, name)),
                            "second player's private reply reached the owner");
                        whisper(server, owner, name, FORGET, ownerPackets, otherPackets, sent);
                        advance(stage, since, helper);
                    }
                    case FORGET -> {
                        if (!replied(ownerPackets, name, remote, journal, sent[0])) return;
                        if (facts != null) helper.assertTrue(!factMentions(facts, ownerId, ORIGINAL) && !factMentions(facts, ownerId, CORRECTED),
                            "forget left the fact in durable memory");
                        whisper(server, owner, name, ASK, ownerPackets, otherPackets, sent);
                        advance(stage, since, helper);
                    }
                    case RECALL_FORGOTTEN -> {
                        if (!replied(ownerPackets, name, remote, journal, sent[0])) return;
                        helper.assertTrue(!mentions(ownerPackets, ORIGINAL) && !mentions(ownerPackets, CORRECTED),
                            "fresh recall after forget still disclosed the fact");
                        advance(stage, since, helper);
                        terminal = true;
                    }
                    default -> throw new IllegalStateException("invalid memory test stage");
                }
            } catch (net.minecraft.gametest.framework.GameTestAssertException e) {
                terminal = true;
                throw new IllegalStateException("memory model stage " + stage[0] + ": " + e.getMessage());
            } catch (Exception e) {
                terminal = true;
                throw new IllegalStateException("memory model stage " + stage[0] + " failed: " + e.getClass().getSimpleName());
            } finally {
                if (terminal) {
                    try { RemoteInboxTests.stop(controller[0]); }
                    catch (Exception e) { throw new IllegalStateException("controller teardown failed"); }
                    finally {
                        if (remote) RemoteBots.stop();
                        Folks.despawn(server, name);
                        server.getPlayerList().remove(owner);
                        server.getPlayerList().remove(other);
                    }
                }
            }
            if (terminal) helper.succeed();
        });
    }

    private static void advance(Stage[] stage, int[] since, GameTestHelper helper) {
        stage[0] = Stage.values()[stage[0].ordinal() + 1];
        since[0] = (int) helper.getTick();
    }

    /** Sends one bounded private turn through the normal `/tell` route after clearing both witnesses. */
    private static void whisper(net.minecraft.server.MinecraftServer server, ServerPlayer sender, String bot, String text,
            RemoteInboxTests.Witness a, RemoteInboxTests.Witness b, String[] sent) {
        a.lines.clear();
        b.lines.clear();
        sent[0] = text;
        if (server.getCommands().performPrefixedCommand(sender.createCommandSourceStack(), "tell " + bot + " " + text) != 1) {
            throw new IllegalStateException("private message did not reach the normal route");
        }
    }

    /** A bot-authored line arrived for this turn (and, for remote, the controller settled that exact message). */
    private static boolean replied(RemoteInboxTests.Witness witness, String bot, boolean remote, JsonObject journal, String text) {
        if (remote) {
            var job = journal.getAsJsonObject("job");
            if (job == null || !job.has("outcome") || !job.getAsJsonObject("message").get("text").getAsString().equals(text)) {
                return false;
            }
            if (!RemoteInboxTests.done(journal)) {
                throw new net.minecraft.gametest.framework.GameTestAssertException(
                    "remote controller did not complete the private memory turn");
            }
        }
        return witness.lines.stream().anyMatch(line -> fromBot(line, bot));
    }

    private static boolean fromBot(String line, String bot) {
        return line.startsWith(bot + " whispers to you:");
    }

    /** Only bot-authored lines count; the sender's own echo is excluded. */
    private static boolean mentions(RemoteInboxTests.Witness witness, String word) {
        return witness.lines.stream().filter(line -> !line.startsWith("You whisper"))
            .anyMatch(line -> line.toLowerCase(Locale.ROOT).contains(word));
    }

    private static boolean factMentions(Path facts, String owner, String word) {
        if (facts == null || !Files.exists(facts)) return false;
        try {
            for (var fact : JsonParser.parseString(Files.readString(facts)).getAsJsonObject().getAsJsonArray("facts")) {
                var row = fact.getAsJsonObject();
                if (row.get("owner").getAsString().equals(owner)
                    && row.get("value").getAsString().toLowerCase(Locale.ROOT).contains(word)) return true;
            }
            return false;
        } catch (Exception e) { throw new IllegalStateException("durable memory store unreadable"); }
    }

    private static boolean privateFact(Path facts, String owner, String word) {
        try {
            for (var fact : JsonParser.parseString(Files.readString(facts)).getAsJsonObject().getAsJsonArray("facts")) {
                var row = fact.getAsJsonObject();
                if (row.get("owner").getAsString().equals(owner) && "private".equals(row.get("scope").getAsString())
                    && row.get("value").getAsString().toLowerCase(Locale.ROOT).contains(word)) return true;
            }
            return false;
        } catch (Exception e) { throw new IllegalStateException("durable memory store unreadable"); }
    }
}
