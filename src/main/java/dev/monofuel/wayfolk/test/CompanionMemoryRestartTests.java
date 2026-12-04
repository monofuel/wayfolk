package dev.monofuel.wayfolk.test;

import com.google.gson.JsonParser;
import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Locale;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.level.storage.LevelResource;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_memory_restart")
@PrefixGameTestTemplate(false)
public final class CompanionMemoryRestartTests {
    private static final String BOT = "MemoryProbe";
    private static final String PLACE = "west workshop door";
    private static final UUID PLAYER = UUID.fromString("d145177c-56dd-4608-a055-fbfb8e69773c");

    @GameTest(template = "empty16", timeoutTicks = 2500)
    public static void meetingPointSurvivesRestart(GameTestHelper h) throws Exception {
        String phase = System.getenv("WAYFOLK_TEST_RESTART_PHASE");
        h.assertTrue("save".equals(phase) || "recall".equals(phase), "select the save or recall JVM");
        h.assertTrue("local".equals(System.getenv("WAYFOLK_LLM_MODEL"))
            || "local-max".equals(System.getenv("WAYFOLK_LLM_MODEL")), "select a real Switchyard route");
        System.out.println("Model fixture: companion/meeting-point/" + phase);
        var server = h.getLevel().getServer();
        Path checkpoint = server.getWorldPath(LevelResource.ROOT).resolve("wayfolk-meeting-point-pid");
        Path facts = Path.of(Wayfolk.luaDir()).getParent().resolve("facts").resolve(BOT + ".json");
        boolean saving = "save".equals(phase);
        var witness = new RemoteInboxTests.Witness();
        var player = new ServerPlayer(server, server.overworld(), new GameProfile(PLAYER, "MeetingOwner"));
        server.getPlayerList().placeNewPlayer(witness, player);
        if (saving) {
            h.assertTrue(Folks.spawn(server, BOT) && !Files.exists(facts), "fresh actor or memory store unavailable");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + BOT + " MeetingOwner") == 1, "could not assign the test companion");
        } else {
            h.assertTrue(Long.parseLong(Files.readString(checkpoint)) != ProcessHandle.current().pid(),
                "the recall phase must run in a fresh JVM");
            // GameTestServer skips the normal startup spawn. Run that same
            // startup restore against this JVM's independently loaded save.
            Folks.restore(server, "Wayfarer");
        }
        byte[] before = saving ? new byte[0] : Files.readAllBytes(facts);
        boolean[] sent = {false};
        h.onEachTick(() -> {
            try {
                Thread.sleep(25);
                if (!sent[0]) {
                    var actor = Folks.get(BOT);
                    if (actor == null || !"owner".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(BOT, PLAYER.toString()))) {
                        h.assertTrue(h.getTick() < 100, "the companion or its saved identity did not restore");
                        return;
                    }
                    WayfolkTests.floor(h);
                    var start = Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(7, 1, 7)));
                    actor.teleportTo(h.getLevel(), start.x, start.y, start.z, 0, 0);
                    String input = saving ? "Can you remember that the meeting point is the west workshop door?"
                        : "Where is the meeting point?";
                    witness.lines.clear();
                    h.assertTrue(server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),
                        "tell " + BOT + " " + input) == 1, "ordinary Minecraft chat did not accept the request");
                    sent[0] = true;
                    return;
                }
                var answer = witness.lines.stream().filter(line -> line.startsWith(BOT + " whispers to you:"))
                    .findFirst();
                if (answer.isEmpty()) return;
                h.assertTrue(answer.get().toLowerCase(Locale.ROOT).contains(PLACE),
                    "the player-visible answer did not contain the meeting point");
                if (saving) {
                    var stored = JsonParser.parseString(Files.readString(facts)).getAsJsonObject().getAsJsonArray("facts");
                    h.assertTrue(stored.size() == 1, "expected one durable taught fact");
                    var fact = stored.get(0).getAsJsonObject();
                    h.assertTrue(fact.get("owner").getAsString().equals(player.getUUID().toString())
                        && fact.get("scope").getAsString().equals("private")
                        && fact.get("value").getAsString().toLowerCase(Locale.ROOT).contains(PLACE),
                        "durable fact did not preserve the place and its private conversation");
                    Files.writeString(checkpoint, Long.toString(ProcessHandle.current().pid()));
                    server.saveEverything(true, false, true);
                } else {
                    h.assertTrue(java.util.Arrays.equals(before, Files.readAllBytes(facts)),
                        "asking to recall the meeting point changed stored facts");
                }
                System.out.println("Meeting-point " + phase + " passed");
                h.succeed();
            } catch (java.io.IOException | InterruptedException e) {
                throw new IllegalStateException("meeting-point " + phase + " failed to read its proof", e);
            }
        });
    }
}
