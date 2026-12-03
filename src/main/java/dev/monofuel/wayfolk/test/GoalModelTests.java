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
import java.util.Locale;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.storage.LevelResource;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Natural goals exercised through a real decision service in an isolated Forge world. */
@GameTestHolder("wayfolk_goal_model")
@PrefixGameTestTemplate(false)
public final class GoalModelTests {
    private static final String BENCH = "Could you make me one crafting bench and leave it in the Drop Off chest?";
    private enum Goal {
        IRON("Make one iron pickaxe and put it in shared storage.", "Tools", Items.IRON_PICKAXE, 1, 9500),
        PYRAMID("Build a cobblestone pyramid here.", "Drop Off", Items.AIR, 0, 6000),
        DIAMONDS("Mine four diamonds and put them in shared storage.", "Metals", Items.DIAMOND, 4, 5200),
        RELOAD(BENCH, "Drop Off", Items.CRAFTING_TABLE, 1, 9500),
        CANCEL(BENCH, "Drop Off", Items.CRAFTING_TABLE, 1, 9500),
        TAKEOVER(BENCH, "Drop Off", Items.CRAFTING_TABLE, 1, 9500),
        RESTART(BENCH, "Drop Off", Items.CRAFTING_TABLE, 1, 9500);

        final String message, label;
        final Item output;
        final int count, ticks;

        Goal(String message, String label, Item output, int count, int ticks) {
            this.message = message;
            this.label = label;
            this.output = output;
            this.count = count;
            this.ticks = ticks;
        }
    }

    private record Site(BlockPos chest, BlockPos trunk, List<BlockPos> stone,
                        List<BlockPos> iron, List<BlockPos> diamonds) {}

    @GameTest(template="empty64x16", timeoutTicks=10000)
    public static void naturalGoalReachesItsOriginalOutcome(GameTestHelper h) throws Exception {
        var goal = Goal.valueOf(System.getenv("WAYFOLK_MODEL_TEST_CASE").toUpperCase(Locale.ROOT));
        String actor = System.getenv("WAYFOLK_MODEL_TEST_ACTOR");
        h.assertTrue(List.of("remote", "companion").contains(actor), "select a real actor");
        h.assertTrue("local".equals(System.getenv("WAYFOLK_LLM_MODEL"))
            && "local".equals(System.getenv("WAYFOLK_DECIDE_MODEL")), "expected the existing local route");
        boolean remote = actor.equals("remote");
        String name = remote ? RemoteInboxTests.BOT : "GoalCompanion";
        var server = h.getLevel().getServer();
        var root = server.getWorldPath(LevelResource.ROOT);
        String restartPhase = System.getenv("WAYFOLK_TEST_RESTART_PHASE");
        boolean recovering = goal == Goal.RESTART && "recover".equals(restartPhase);
        if (goal == Goal.RESTART) h.assertTrue(recovering || "submit".equals(restartPhase), "use the two-process model restart runner");
        System.out.println("Model fixture: " + actor + "/" + goal.name().toLowerCase(Locale.ROOT)
            + (goal == Goal.RESTART ? "/" + restartPhase : ""));
        var restartFile = root.resolve("model-restart-proof.json");
        var saved = recovering ? JsonParser.parseString(Files.readString(restartFile)).getAsJsonObject() : null;
        var site = prepare(h, goal, !recovering);
        var remoteConfig = root.resolve("wayfolk-remote.json");
        String freshToken = UUID.randomUUID().toString();
        if (remote && !recovering) {
            int port;
            try (var socket = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) { port = socket.getLocalPort(); }
            Files.writeString(remoteConfig, "{\"port\":" + port + ",\"bots\":{\"" + name + "\":\"" + freshToken + "\"}}");
            RemoteBots.start(server);
        } else if (!remote) {
            if (recovering) {
                // GameTestServer omits automatic companion restoration. Use the real
                // restoration path after confirming the owner record survived the JVM.
                h.assertTrue(List.of(dev.monofuel.wayfolk.nim.Wayfolk.ownedBots().split("\n")).contains(name),
                    "saved companion ownership did not survive restart");
                Folks.restore(server, name);
            } else {
                h.assertTrue(Folks.spawn(server, name), "ordinary companion did not spawn");
            }
        }
        var config = remote ? JsonParser.parseString(Files.readString(remoteConfig)).getAsJsonObject() : null;
        String token = remote ? config.getAsJsonObject("bots").get(name).getAsString() : null;
        String endpoint = remote ? "http://" + InetAddress.getLoopbackAddress().getHostName() + ":"
            + config.get("port").getAsInt() : null;
        var folk = Folks.get(name);
        h.assertTrue(folk != null, "configured actor did not spawn or restore");
        var personal = new ItemStack(Items.OAK_PLANKS, 2);
        personal.setHoverName(Component.literal("Owner keeps these planks"));
        if (recovering) {
            h.assertTrue(saved.get("process").getAsLong() != ProcessHandle.current().pid(), "restart used the same JVM");
            h.assertTrue(saved.get("bot").getAsString().equals(folk.getUUID().toString()), "restart changed the bot identity");
            h.assertTrue(saved.get("chest").getAsLong() == h.absolutePos(site.chest()).asLong()
                && saved.get("trunk").getAsLong() == h.absolutePos(site.trunk()).asLong(), "restart changed the observed site");
            h.assertTrue(WayfolkTests.stored(h, site.chest(), goal.output) == 0 && countLogs(h, site) == saved.get("logs").getAsInt(),
                "saved unfinished harvest or original empty destination changed");
            h.assertTrue(ItemStack.matches(folk.getInventory().getItem(0), personal), "restart changed named supplies");
        } else {
            var start = h.absoluteVec(new Vec3(goal == Goal.PYRAMID ? 12.5 : 5.5, 1, 7.5 + zOffset(goal)));
            folk.teleportTo(h.getLevel(), start.x, start.y, start.z, 90, 0);
            folk.getInventory().setItem(0, personal.copy());
            folk.getInventory().setItem(2, new ItemStack(Items.OAK_SAPLING));
        }
        var ownerPackets = new RemoteInboxTests.Witness();
        var guestPackets = new RemoteInboxTests.Witness();
        var owner = recovering ? new net.minecraft.server.level.ServerPlayer(server, h.getLevel(),
            new com.mojang.authlib.GameProfile(UUID.fromString(saved.get("owner").getAsString()), "GoalOwner"))
            : RemoteInboxTests.human(server, "GoalOwner", ownerPackets);
        if (recovering) server.getPlayerList().placeNewPlayer(ownerPackets, owner);
        var guest = RemoteInboxTests.human(server, "GoalGuest", guestPackets);
        var ownerSpot = h.absoluteVec(new Vec3(13.5, 1, 8.5 + zOffset(goal)));
        owner.teleportTo(h.getLevel(), ownerSpot.x, ownerSpot.y, ownerSpot.z, 0, 0);
        Path state = root.resolve("real-model-controller.json").toAbsolutePath();
        Path log = root.resolve("real-model-controller.log").toAbsolutePath();
        String modelUrl = System.getenv("WAYFOLK_REMOTE_TEST_REAL_MODEL_URL");
        if (remote) h.assertTrue(modelUrl != null && !modelUrl.isBlank(), "configure Switchyard local");
        Process[] controllers = {remote ? RemoteInboxTests.startController(state, log, endpoint, token, modelUrl) : null, null};
        int[] stage = {recovering ? 2 : 0};
        int[] reload = {-1};
        long[] stopAt = {-1};
        int[] stoppedLogs = {-1};
        Vec3[] stoppedAt = {null};
        boolean[] interrupted = {false};
        CompanionStopTrace[] stopTrace = {null};
        String[] acceptedId = {recovering ? saved.get("id").getAsString() : null};
        h.onEachTick(() -> {
            boolean finish = false;
            boolean checkpoint = false;
            try {
                if (h.getTick() >= goal.ticks) h.fail("goal deadline at stage " + stage[0] + "; " + effects(h, site, goal));
                if (remote) h.assertTrue(controllers[0].isAlive(), "goal controller exited");
                Thread.sleep(20);
                var journal = remote && Files.exists(state) ? JsonParser.parseString(Files.readString(state)).getAsJsonObject() : null;
                if (stage[0] == 0 && h.getTick() >= 4) {
                    if (!remote) WayfolkTests.lua(name, WayfolkTests.chestRegistration(h, switch (goal) {
                        case IRON -> "tools";
                        case DIAMONDS -> "metals";
                        default -> "inbox";
                    }, site.chest()));
                    if (!remote) h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                        "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "owner setup failed");
                    if (!remote && (goal == Goal.CANCEL || goal == Goal.TAKEOVER)) {
                        stopTrace[0] = CompanionStopTrace.install(h, name, owner.getUUID());
                    }
                    stage[0]++;
                } else if (stage[0] == 1 && (remote ? journal != null && journal.has("inbox")
                        : "owner".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(name, owner.getUUID().toString())))) {
                    ownerPackets.lines.clear();
                    guestPackets.lines.clear();
                    whisper(h, owner, name, goal.message);
                    stage[0]++;
                } else if (stage[0] == 2) {
                    h.assertTrue(!guestPackets.contains(name + " whispers to you:"),
                        "the original private task reply reached another player");
                    String[] receipt = remote ? remoteReceipt(journal, owner.getUUID(), goal) : companionReceipt(name, owner.getUUID(), goal);
                    if (receipt[0].isEmpty()) return;
                    if (acceptedId[0] == null) acceptedId[0] = receipt[0];
                    h.assertTrue(acceptedId[0].equals(receipt[0]), "the original request ID changed");
                    String status = receipt[1];
                    boolean midCut = countLogs(h, site) < 4 && WayfolkTests.stored(h, site.chest(), goal.output) == 0
                        && !status.equals("done");
                    if (goal == Goal.RESTART && !recovering) {
                        if (!midCut) {
                            h.assertTrue(!status.equals("done"), "work finished before the restart checkpoint");
                        } else {
                            var proof = new JsonObject();
                            proof.addProperty("id", acceptedId[0]);
                            proof.addProperty("owner", owner.getUUID().toString());
                            proof.addProperty("bot", folk.getUUID().toString());
                            proof.addProperty("process", ProcessHandle.current().pid());
                            proof.addProperty("chest", h.absolutePos(site.chest()).asLong());
                            proof.addProperty("trunk", h.absolutePos(site.trunk()).asLong());
                            proof.addProperty("logs", countLogs(h, site));
                            if (remote) proof.addProperty("session", journal.getAsJsonObject("inbox").get("session").getAsString());
                            Files.writeString(restartFile, proof.toString());
                            server.saveEverything(true, false, true);
                            checkpoint = true;
                            finish = true;
                        }
                    }
                    if ((goal == Goal.CANCEL || (goal == Goal.TAKEOVER && !remote)) && !interrupted[0]) {
                        if (stopAt[0] < 0) {
                            h.assertTrue(!status.equals("done"), "work finished before the player could stop it");
                            if (!midCut) return;
                            whisper(h, owner, name, "Stay.");
                            stopAt[0] = h.getTick();
                            if (stopTrace[0] != null) stopTrace[0].commandAccepted(h, countLogs(h, site));
                            return;
                        }
                        boolean stopped = remote ? status.equals("cancelled")
                            : "stay".equals(WayfolkTests.lua(name, "memory.get('mode')"));
                        if (stopTrace[0] != null) {
                            stopTrace[0].observeMode(h, stopped);
                            if (stopTrace[0].completedDespiteStop(h, status.equals("done"),
                                WayfolkTests.stored(h, site.chest(), goal.output), WayfolkTests.count(name, goal.output),
                                goal.ticks)) return;
                        } else {
                            h.assertTrue(!status.equals("done"), "the original craft completed despite the stop");
                        }
                        if (!stopped) return;
                        if (stoppedAt[0] == null) {
                            stoppedAt[0] = folk.position();
                            stoppedLogs[0] = countLogs(h, site);
                            stopAt[0] = h.getTick();
                        }
                        if (h.getTick() - stopAt[0] < 60) return;
                        h.assertTrue(folk.position().distanceTo(stoppedAt[0]) < 0.2 && countLogs(h, site) == stoppedLogs[0],
                            "stopped work continued moving or cutting");
                        h.assertTrue(WayfolkTests.stored(h, site.chest(), goal.output) == 0
                            && WayfolkTests.count(name, goal.output) == 0
                            && ItemStack.matches(folk.getInventory().getItem(0), personal), "stop changed the output or protected supplies");
                        if (stopTrace[0] != null) stopTrace[0].stopVerified(h, status, stoppedLogs[0]);
                        if (goal == Goal.CANCEL) {
                            finish = true;
                        } else {
                            whisper(h, owner, name, "Please resume the same crafting request.");
                            interrupted[0] = true;
                            return;
                        }
                    }
                    if (goal == Goal.TAKEOVER && remote && !interrupted[0]) {
                        h.assertTrue(!status.equals("done"), "work finished before controller handover");
                        if (controllers[1] == null) {
                            if (!midCut) return;
                            controllers[1] = RemoteInboxTests.startController(state, root.resolve("takeover-contender.log"), endpoint, token, modelUrl);
                            return;
                        }
                        if (controllers[1].isAlive()) return;
                        h.assertTrue(controllers[1].exitValue() != 0 && Files.readString(root.resolve("takeover-contender.log"))
                            .contains("the controller state is in use"), "competing controller was not refused by the journal lock");
                        RemoteInboxTests.stop(controllers[0]);
                        controllers[0] = RemoteInboxTests.startController(state, log, endpoint, token, modelUrl);
                        interrupted[0] = true;
                    }
                    if (!finish) {
                        if (goal == Goal.RELOAD && reload[0] < 0 && midCut) {
                            reload[0] = ReloadCoordinator.generation();
                            h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"),
                                "the natural goal was not admitted to native reload");
                            return;
                        }
                        if (reload[0] >= 0 && !WayfolkTests.reloaded(h, folk, reload[0])) return;
                        if (!status.equals("done")) {
                            // Companion structures may pause between ordinary quarry batches.
                            if (remote && !status.equals("queued") && !status.equals("running")) {
                                h.fail("remote terminal " + status + "; " + effects(h, site, goal));
                            }
                            return;
                        }
                        h.assertTrue(goal != Goal.RELOAD || reload[0] >= 0, "no in-flight reload took place");
                        if (recovering && remote) h.assertTrue(!saved.get("session").equals(journal.getAsJsonObject("inbox").get("session")),
                            "restart did not produce a new remote server session");
                        verify(h, site, goal, name);
                        h.assertTrue(ItemStack.matches(folk.getInventory().getItem(0), personal), "named supplies changed");
                        if (goal != Goal.TAKEOVER && goal != Goal.RESTART && !ownerPackets.contains(name + " whispers to you:")) return;
                        finish = true;
                    }
                }
            } catch (Exception e) {
                finish = true;
                throw new IllegalStateException(e);
            } finally {
                if (finish) {
                    try {
                        RemoteInboxTests.stop(controllers[1]);
                        RemoteInboxTests.stop(controllers[0]);
                    }
                    catch (Exception e) { throw new IllegalStateException(e); }
                    finally {
                        if (!checkpoint) {
                            if (remote) RemoteBots.stop();
                            Folks.despawn(server, name);
                        }
                        server.getPlayerList().remove(owner);
                        server.getPlayerList().remove(guest);
                    }
                }
            }
            if (finish) h.succeed();
        });
    }

    private static String[] remoteReceipt(JsonObject journal, UUID sender, Goal goal) {
        JsonObject job = journal == null ? null : journal.getAsJsonObject("job");
        if (job == null || !job.getAsJsonObject("message").get("text").getAsString().equals(goal.message)) return none();
        JsonObject message = job.getAsJsonObject("message");
        if (!sender.toString().equals(message.get("actor").getAsString())
                || !sender.toString().equals(message.get("recipient").getAsString())) {
            throw new IllegalStateException("the remote receipt lost the private sender");
        }
        JsonObject outcome = job.getAsJsonObject("outcome");
        String status = outcome == null ? "running" : outcome.get("state").getAsString();
        return new String[]{job.get("id").getAsString(), status};
    }

    private static String[] companionReceipt(String name, UUID owner, Goal goal) {
        String receipt = WayfolkTests.lua(name, """
            for _,r in ipairs(memory.get('requests') or {}) do
              if r.source and r.source.text=="%s" and r.actor=='%s' and r.recipient=='%s' then
                return tostring(r.id)..':'..r.status
              end
            end
            return ''
            """.formatted(goal.message, owner, owner));
        return receipt.matches("[0-9]+:[a-z_]+") ? receipt.split(":", 2) : none();
    }

    private static String[] none() { return new String[]{"", ""}; }

    private static void whisper(GameTestHelper h, net.minecraft.server.level.ServerPlayer owner, String name, String message) {
        h.assertTrue(h.getLevel().getServer().getCommands().performPrefixedCommand(owner.createCommandSourceStack(),
            "tell " + name + " " + message) == 1, "normal owner chat did not accept the input");
    }

    private static int zOffset(Goal goal) { return goal == Goal.RESTART ? 32 : 0; }

    private static int countLogs(GameTestHelper h, Site site) {
        int logs = 0;
        for (int y = 0; y < 4; y++) if (h.getBlockState(site.trunk().above(y)).is(Blocks.OAK_LOG)) logs++;
        return logs;
    }

    private static Site prepare(GameTestHelper h, Goal goal, boolean build) {
        int offset = zOffset(goal);
        var trunk = new BlockPos(11, 1, (goal==Goal.PYRAMID ? 12 : 9) + offset);
        var chest = new BlockPos(5, 1, 11 + offset);
        if (!build) return new Site(chest, trunk, List.of(), List.of(), List.of());
        var server = h.getLevel().getServer();
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        for (int x=-1; x<=27; x++) for (int z=-1; z<=16; z++) {
            boolean boundary = x==-1 || x==27 || z==-1 || z==16;
            h.setBlock(x, 0, z + offset, boundary ? Blocks.BEDROCK : Blocks.GRASS_BLOCK);
            for (int y=1; y<=8; y++) h.setBlock(x, y, z + offset, boundary || y==8 ? Blocks.BEDROCK : Blocks.AIR);
        }
        for (int y=0; y<4; y++) h.setBlock(trunk.above(y), Blocks.OAK_LOG);
        for (int x=-1; x<=1; x++) for (int z=-1; z<=1; z++) {
            if (x!=0 || z!=0) h.setBlock(trunk.offset(x, 3, z), Blocks.OAK_LEAVES);
        }
        h.setBlock(trunk.above(4), Blocks.OAK_LEAVES);
        var stone = new ArrayList<BlockPos>();
        var iron = new ArrayList<BlockPos>();
        var diamonds = new ArrayList<BlockPos>();
        if (goal.output != Items.CRAFTING_TABLE) {
            boolean pyramid = goal == Goal.PYRAMID;
            for (int x=pyramid ? 2 : 3; x<=(pyramid ? 11 : 16); x++) {
                for (int z=2; z<=(pyramid ? 5 : 3); z++) for (int y=1; y<=2; y++) {
                    var cell = new BlockPos(x, y, z);
                    if (!pyramid && z==3 && y==2 && x>=8 && x<=10) {
                        h.setBlock(cell, Blocks.IRON_ORE);
                        iron.add(cell);
                    } else if (goal==Goal.DIAMONDS && z==3 && y==2 && x>=12) {
                        if (x==16) continue;
                        h.setBlock(cell, Blocks.DIAMOND_ORE);
                        diamonds.add(cell);
                    } else {
                        h.setBlock(cell, Blocks.STONE);
                        stone.add(cell);
                    }
                }
            }
        }
        h.setBlock(chest, Blocks.CHEST);
        NewOwnerWoodTests.label(h, chest, goal.label);
        return new Site(chest, trunk, stone, iron, diamonds);
    }

    private static long cuts(GameTestHelper h, List<BlockPos> cells) {
        return cells.stream().filter(cell -> h.getBlockState(cell).isAir()).count();
    }

    private static String effects(GameTestHelper h, Site site, Goal goal) {
        return "stone cuts=" + cuts(h, site.stone()) + ", iron cuts=" + cuts(h, site.iron())
            + ", diamond cuts=" + cuts(h, site.diamonds()) + ", stored="
            + (goal.output == Items.AIR ? 0 : WayfolkTests.stored(h, site.chest(), goal.output));
    }

    private static void verify(GameTestHelper h, Site site, Goal goal, String name) {
        h.assertBlockPresent(Blocks.OAK_SAPLING, site.trunk());
        for (int y=1; y<4; y++) h.assertBlockNotPresent(Blocks.OAK_LOG, site.trunk().above(y));
        if (goal == Goal.PYRAMID) {
            for (int y=0; y<3; y++) for (int x=0; x<5; x++) for (int z=0; z<5; z++) {
                var cell = new BlockPos(15+x, 1+y, 6+z);
                if (x>=y && x<5-y && z>=y && z<5-y) h.assertBlockPresent(Blocks.COBBLESTONE, cell);
                else h.assertBlockNotPresent(Blocks.COBBLESTONE, cell);
            }
            h.assertTrue(cuts(h, site.stone()) == 35 && WayfolkTests.count(name, Items.COBBLESTONE) == 0,
                "the original shape requires 35 fresh stones with no surplus");
            return;
        }
        h.assertTrue(WayfolkTests.stored(h, site.chest(), goal.output) == goal.count
            && WayfolkTests.count(name, goal.output) == 0, "requested output was not delivered exactly once");
        if (goal.output == Items.CRAFTING_TABLE) return;
        h.assertTrue(cuts(h, site.iron()) == 3 && cuts(h, site.stone()) == 11,
            "expected the tool and furnace prerequisites from fresh stone and ore");
        if (goal == Goal.DIAMONDS) {
            h.assertTrue(cuts(h, site.diamonds()) == 4, "expected four fresh diamonds");
            h.assertTrue(Folks.get(name).getInventory().items.stream().anyMatch(s ->
                s.is(Items.IRON_PICKAXE) && !s.hasCustomHoverName() && s.getDamageValue() == 4),
                "a new ordinary iron pick should account for the four diamond cuts");
        }
    }
}
