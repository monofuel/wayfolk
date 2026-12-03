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
    private enum Goal {
        IRON("Make one iron pickaxe and put it in shared storage.", "Tools", Items.IRON_PICKAXE, 1, 9500),
        PYRAMID("Build a cobblestone pyramid here.", "Drop Off", Items.AIR, 0, 6000),
        DIAMONDS("Mine four diamonds and put them in shared storage.", "Metals", Items.DIAMOND, 4, 5200),
        RELOAD("Could you make me one crafting bench and leave it in the Drop Off chest?",
            "Drop Off", Items.CRAFTING_TABLE, 1, 9500);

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
        var site = prepare(h, goal);
        var root = server.getWorldPath(LevelResource.ROOT);
        String token = UUID.randomUUID().toString();
        String endpoint = null;
        if (remote) {
            int port;
            try (var socket = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) { port = socket.getLocalPort(); }
            Files.writeString(root.resolve("wayfolk-remote.json"), "{\"port\":" + port + ",\"bots\":{\"" + name + "\":\"" + token + "\"}}");
            endpoint = "http://" + InetAddress.getLoopbackAddress().getHostName() + ":" + port;
            RemoteBots.start(server);
        } else {
            h.assertTrue(Folks.spawn(server, name), "ordinary companion did not spawn");
        }
        var folk = Folks.get(name);
        h.assertTrue(folk != null, "configured actor did not spawn");
        var start = h.absoluteVec(new Vec3(goal == Goal.PYRAMID ? 12.5 : 5.5, 1, 7.5));
        folk.teleportTo(h.getLevel(), start.x, start.y, start.z, 90, 0);
        var personal = new ItemStack(Items.OAK_PLANKS, 2);
        personal.setHoverName(Component.literal("Owner keeps these planks"));
        folk.getInventory().setItem(0, personal.copy());
        folk.getInventory().setItem(2, new ItemStack(Items.OAK_SAPLING));
        var ownerPackets = new RemoteInboxTests.Witness();
        var guestPackets = new RemoteInboxTests.Witness();
        var owner = RemoteInboxTests.human(server, "GoalOwner", ownerPackets);
        var guest = RemoteInboxTests.human(server, "GoalGuest", guestPackets);
        var ownerSpot = h.absoluteVec(new Vec3(13.5, 1, 8.5));
        owner.teleportTo(h.getLevel(), ownerSpot.x, ownerSpot.y, ownerSpot.z, 0, 0);
        Path state = root.resolve("real-model-controller.json").toAbsolutePath();
        Path log = root.resolve("real-model-controller.log").toAbsolutePath();
        String modelUrl = System.getenv("WAYFOLK_REMOTE_TEST_REAL_MODEL_URL");
        if (remote) h.assertTrue(modelUrl != null && !modelUrl.isBlank(), "configure Switchyard local");
        Process controller = remote ? RemoteInboxTests.startController(state, log, endpoint, token, modelUrl) : null;
        int[] stage = {0};
        int[] reload = {-1};
        String[] acceptedId = {null};
        h.onEachTick(() -> {
            boolean finish = false;
            try {
                if (h.getTick() >= goal.ticks) h.fail("goal deadline at stage " + stage[0] + "; " + effects(h, site, goal));
                if (remote) h.assertTrue(controller.isAlive(), "goal controller exited");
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
                    stage[0]++;
                } else if (stage[0] == 1 && (remote ? journal != null && journal.has("inbox")
                        : "owner".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(name, owner.getUUID().toString())))) {
                    ownerPackets.lines.clear();
                    guestPackets.lines.clear();
                    h.assertTrue(server.getCommands().performPrefixedCommand(owner.createCommandSourceStack(),
                        "tell " + name + " " + goal.message) == 1, "normal owner chat did not accept the input");
                    stage[0]++;
                } else if (stage[0] == 2) {
                    h.assertTrue(!guestPackets.contains(name + " whispers to you:"),
                        "the original private task reply reached another player");
                    String[] receipt = remote ? remoteReceipt(journal, owner.getUUID(), goal) : companionReceipt(name, owner.getUUID(), goal);
                    if (receipt[0].isEmpty()) return;
                    if (acceptedId[0] == null) acceptedId[0] = receipt[0];
                    h.assertTrue(acceptedId[0].equals(receipt[0]), "the original request ID changed");
                    String status = receipt[1];
                    if (goal == Goal.RELOAD && reload[0] < 0 && !h.getBlockState(site.trunk()).is(Blocks.OAK_LOG)
                            && WayfolkTests.stored(h, site.chest(), goal.output) == 0) {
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
                    verify(h, site, goal, name);
                    h.assertTrue(ItemStack.matches(folk.getInventory().getItem(0), personal), "named supplies changed");
                    if (!ownerPackets.contains(name + " whispers to you:")) return;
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
                        if (remote) RemoteBots.stop();
                        Folks.despawn(server, name);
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

    private static Site prepare(GameTestHelper h, Goal goal) {
        var server = h.getLevel().getServer();
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        for (int x=-1; x<=27; x++) for (int z=-1; z<=16; z++) {
            boolean boundary = x==-1 || x==27 || z==-1 || z==16;
            h.setBlock(x, 0, z, boundary ? Blocks.BEDROCK : Blocks.GRASS_BLOCK);
            for (int y=1; y<=8; y++) h.setBlock(x, y, z, boundary || y==8 ? Blocks.BEDROCK : Blocks.AIR);
        }
        var trunk = new BlockPos(11, 1, goal==Goal.PYRAMID ? 12 : 9);
        for (int y=0; y<4; y++) h.setBlock(trunk.above(y), Blocks.OAK_LOG);
        for (int x=-1; x<=1; x++) for (int z=-1; z<=1; z++) {
            if (x!=0 || z!=0) h.setBlock(trunk.offset(x, 3, z), Blocks.OAK_LEAVES);
        }
        h.setBlock(trunk.above(4), Blocks.OAK_LEAVES);
        var stone = new ArrayList<BlockPos>();
        var iron = new ArrayList<BlockPos>();
        var diamonds = new ArrayList<BlockPos>();
        if (goal != Goal.RELOAD) {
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
        var chest = new BlockPos(5, 1, 11);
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
        if (goal == Goal.RELOAD) return;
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
