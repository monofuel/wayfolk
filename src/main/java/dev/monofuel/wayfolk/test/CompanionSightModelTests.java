package dev.monofuel.wayfolk.test;

import java.util.List;
import java.util.Locale;
import dev.monofuel.wayfolk.Folks;
import net.minecraft.world.phys.Vec3;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_sight_model")
@PrefixGameTestTemplate(false)
public final class CompanionSightModelTests {
    private static final String BOT = "SightProbe";
    private static final List<String> QUESTIONS = List.of(
        "Do you see any cows or villagers right near you?",
        "Can you look farther out from where you're standing? Do you see any cows or villagers now?",
        "How many blocks away is the cow, and how many blocks away is the villager?"
    );

    @GameTest(template = "empty16", timeoutTicks = 6400)
    public static void answersLocalAndFartherSightQuestionsThroughNormalChat(GameTestHelper h) {
        h.assertTrue("local".equals(System.getenv("WAYFOLK_LLM_MODEL")), "select the real Switchyard local route");
        System.out.println("Model fixture: companion/sight");
        var server = h.getLevel().getServer();
        h.getLevel().getGameRules().getRule(net.minecraft.world.level.GameRules.RULE_DOMOBSPAWNING).set(false, server);
        var sites = DiscoveryTests.setUp(h, BOT);
        var inbox = new RemoteInboxTests.Witness();
        var player = RemoteInboxTests.human(server, "SightPlayer", inbox);
        h.runAfterDelay(5, () -> {
            var folk = Folks.get(BOT);
            var viewpoint = Vec3.atBottomCenterOf(sites.start());
            folk.teleportTo(h.getLevel(), viewpoint.x, viewpoint.y, viewpoint.z, 0, 0);
            folk.setNoGravity(true);
            String frozen = WayfolkTests.lua(BOT, "update=function() end; return true");
            h.assertTrue("true".equals(frozen), "could not hold the test viewpoint: " + frozen);
        });
        int[] stage = {0};
        long[] sentAt = {-1};
        h.onEachTick(() -> {
            try {
                Thread.sleep(25);
            } catch (InterruptedException error) {
                Thread.currentThread().interrupt();
                throw new IllegalStateException("sight test interrupted", error);
            }
            if (sentAt[0] < 0) {
                if (h.getTick() < 10) return;
                h.assertTrue(Folks.get(BOT).distanceToSqr(Vec3.atBottomCenterOf(sites.start())) < .04,
                    "companion left the test viewpoint");
                DiscoveryTests.checkSight(h, BOT, sites);
                inbox.lines.clear();
                h.assertTrue(server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),
                    "tell " + BOT + " " + QUESTIONS.get(stage[0])) == 1, "normal chat refused the sight question");
                sentAt[0] = h.getTick();
                return;
            }
            h.assertTrue(h.getTick() - sentAt[0] < 2100, "sight reply timed out at stage " + stage[0]);
            var reply = inbox.lines.stream().filter(line -> line.startsWith(BOT + " whispers to you:"))
                .findFirst().map(line -> line.toLowerCase(Locale.ROOT));
            if (reply.isEmpty()) return;
            String answer = reply.get();
            System.out.println("Sight model reply " + stage[0] + ": " + answer);
            h.assertTrue(answer.contains("cow") && answer.contains("villager"), "reply did not address both animals and villagers");
            if (stage[0] < 2) h.assertTrue(!answer.matches(".*(\\b[0-9]+ blocks|tracked entit|loaded chunk|observation radius|my local scan|the visible scan|current scan|not registered).*"),
                "a routine reply exposed internal scan limits");
            if (stage[0] == 0) {
                h.assertTrue(answer.matches(".*(none|no |don't|do not|can't|cannot|aren.t|neither|not near|not right|farther away|further away).*"),
                    "nearby reply did not distinguish a distant sighting from a nearby one");
            } else if (stage[0] == 1) {
                h.assertTrue(answer.matches(".*\\b(a|one|1) (visible )?cow\\b.*")
                    && answer.matches(".*\\b(a|one|1) (visible )?villager\\b.*"),
                    "farther reply did not report the one visible cow and one visible villager");
            } else {
                h.assertTrue(answer.matches(".*\\b(32|33|34)\\b.*") && answer.matches(".*\\b(37|38|39)\\b.*"),
                    "requested distances did not match the actual animals");
            }
            if (++stage[0] == QUESTIONS.size()) {
                sites.remove();
                WayfolkTests.despawn(h, BOT);
                h.succeed();
            } else sentAt[0] = -1;
        });
    }
}
