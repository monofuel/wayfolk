package dev.monofuel.wayfolk.test;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import com.mojang.authlib.GameProfile;
import com.sun.net.httpserver.HttpServer;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.RemoteBots;
import java.io.IOException;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.ArrayList;
import java.util.UUID;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;
import net.minecraft.core.BlockPos;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.PacketSendListener;
import net.minecraft.network.protocol.Packet;
import net.minecraft.network.protocol.game.ClientboundSystemChatPacket;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.crafting.RecipeType;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.storage.LevelResource;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.common.ForgeHooks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_remote")
@PrefixGameTestTemplate(false)
public final class RemoteInboxTests {
    static final String BOT = "RemoteCrafter";
    private static final String REFERENCE_QUESTION = "How do half-height slab steps work?";
    private static final String PUBLIC = "A bottom slab makes a half-block step.";
    private static final String PRIVATE_NOTE = "Remember that my favorite block is moss.";
    private static final String PRIVATE_QUESTION = "What was my favorite block again?";
    private static final String PRIVATE = "You said your favorite block was moss.";
    private static final String RECALL = "Your favorite was a moss block.";
    private static final String GOAL = "Please make one crafting table.";

    static final class Witness extends FolkConnection {
        final ArrayList<String> lines = new ArrayList<>();
        @Override public void send(Packet<?> packet) {
            if (packet instanceof ClientboundSystemChatPacket chat) lines.add(chat.content().getString());
        }
        @Override public void send(Packet<?> packet, PacketSendListener listener) { send(packet); }
        boolean contains(String text) { return lines.stream().anyMatch(line -> line.contains(text)); }
    }

    static ServerPlayer human(MinecraftServer server, String name, Witness connection) {
        var player = new ServerPlayer(server, server.overworld(), new GameProfile(UUID.randomUUID(), name));
        server.getPlayerList().placeNewPlayer(connection, player);
        return player;
    }

    @GameTest(template="empty16", batch="minecraft_reference")
    public static void supportedReferencesMatchMinecraft(GameTestHelper helper) {
        var registry = BuiltInRegistries.ITEM;
        helper.assertTrue(!registry.containsKey(new ResourceLocation("minecraft:herb"))
            && !registry.containsKey(new ResourceLocation("minecraft:rosemary")), "unexpected herb item in the vanilla registry");
        helper.assertTrue(registry.get(new ResourceLocation("minecraft:moss_block")) == Items.MOSS_BLOCK,
            "moss block is missing from the vanilla registry");
        var ironOre = Blocks.IRON_ORE.defaultBlockState();
        var ironPick = new ItemStack(Items.IRON_PICKAXE);
        var drops = Block.getDrops(ironOre, helper.getLevel(), helper.absolutePos(new BlockPos(2, 1, 2)), null, null, ironPick);
        helper.assertTrue(drops.size() == 1 && drops.get(0).is(Items.RAW_IRON) && drops.get(0).getCount() == 1,
            "expected one raw iron from an ordinary pickaxe");
        var diamondOre = Blocks.DIAMOND_ORE.defaultBlockState();
        helper.assertTrue(ironPick.isCorrectToolForDrops(diamondOre)
            && !new ItemStack(Items.STONE_PICKAXE).isCorrectToolForDrops(diamondOre), "diamond requires an iron-tier pick or better");
        helper.assertTrue(ForgeHooks.getBurnTime(new ItemStack(Items.CHARCOAL), RecipeType.SMELTING) == 1600
            && ForgeHooks.getBurnTime(new ItemStack(Items.OAK_PLANKS), RecipeType.SMELTING) == 300, "furnace fuel values must come from Minecraft");
        var soil = new BlockPos(6, 1, 6);
        helper.setBlock(soil, Blocks.FARMLAND);
        helper.setBlock(soil.offset(2, 1, 0), Blocks.GLOWSTONE);
        helper.runAfterDelay(20, () -> verifyVanillaProgression(helper, soil));
    }

    private static void verifyVanillaProgression(GameTestHelper helper, BlockPos soil) {
        var world = helper.getLevel();
        var crop = helper.absolutePos(soil.above());
        var ripe = Blocks.WHEAT.defaultBlockState().setValue(net.minecraft.world.level.block.CropBlock.AGE, 7);
        helper.assertTrue(world.getRawBrightness(crop, 0) >= 8 || world.canSeeSky(crop), "crop fixture did not receive light");
        helper.assertTrue(ripe.canSurvive(world, crop), "wheat should survive on lit farmland");
        var harvest = Block.getDrops(ripe, world, crop, null, null, ItemStack.EMPTY);
        helper.assertTrue(harvest.stream().filter(stack -> stack.is(Items.WHEAT)).mapToInt(ItemStack::getCount).sum() == 1,
            "one ripe wheat plant should drop one wheat");
        helper.setBlock(soil, Blocks.STONE);
        helper.assertTrue(!ripe.canSurvive(world, crop), "wheat cannot be planted on bare stone");
        var raw = new net.minecraft.world.SimpleContainer(new ItemStack(Items.RAW_IRON));
        var smelting = world.getRecipeManager().getRecipeFor(RecipeType.SMELTING, raw, world);
        helper.assertTrue(smelting.isPresent()
            && smelting.get().assemble(raw, world.registryAccess()).is(Items.IRON_INGOT),
            "the vanilla furnace must turn raw iron into an iron ingot");
        verifyClockRecipe(helper);
        helper.succeed();
    }

    private static void verifyClockRecipe(GameTestHelper helper) {
        var level = helper.getLevel();
        var recipe = level.getRecipeManager().byKey(new ResourceLocation("minecraft:clock")).orElseThrow();
        helper.assertTrue(recipe instanceof net.minecraft.world.item.crafting.CraftingRecipe,
            "the clock should have a registered crafting recipe");
        var shaped = (net.minecraft.world.item.crafting.CraftingRecipe) recipe;
        var menu = new net.minecraft.world.inventory.AbstractContainerMenu(null, 0) {
            @Override public boolean stillValid(net.minecraft.world.entity.player.Player player) { return true; }
            @Override public ItemStack quickMoveStack(net.minecraft.world.entity.player.Player player, int slot) {
                return ItemStack.EMPTY;
            }
        };
        var grid = new net.minecraft.world.inventory.TransientCraftingContainer(menu, 3, 3);
        for (int slot : new int[]{1, 3, 5, 7}) grid.setItem(slot, new ItemStack(Items.GOLD_INGOT));
        grid.setItem(4, new ItemStack(Items.REDSTONE));
        helper.assertTrue(shaped.matches(grid, level) && shaped.assemble(grid, level.registryAccess()).is(Items.CLOCK),
            "the clock needs four gold ingots around redstone");
        grid.setItem(1, ItemStack.EMPTY);
        grid.setItem(0, new ItemStack(Items.GOLD_INGOT));
        helper.assertTrue(!shaped.matches(grid, level), "the correct clock ingredients in the wrong shape must fail");
    }

    @GameTest(template="empty16", timeoutTicks=1800, batch="remote_inbox")
    public static void addressedControllerSurvivesRestartAndCrafts(GameTestHelper helper) throws Exception {
        WayfolkTests.floor(helper);
        var server = helper.getLevel().getServer();
        var inbox = new BlockPos(4, 1, 7);
        helper.setBlock(inbox, Blocks.CHEST);
        NewOwnerWoodTests.label(helper, inbox, "Drop Off");
        Path root = server.getWorldPath(LevelResource.ROOT);
        String token = UUID.randomUUID().toString();
        int port;
        try (var socket = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) { port = socket.getLocalPort(); }
        Files.writeString(root.resolve("wayfolk-remote.json"), "{\"port\":" + port + ",\"bots\":{\"" + BOT + "\":\"" + token + "\"}}");
        RemoteBots.start(server);
        var folk = Folks.get(BOT);
        helper.assertTrue(folk != null, "dedicated remote actor did not spawn");
        var start = Vec3.atBottomCenterOf(helper.absolutePos(new BlockPos(4, 1, 5)));
        folk.teleportTo(helper.getLevel(), start.x, start.y, start.z, 0, 0);
        folk.getInventory().setItem(4, new ItemStack(Items.SPRUCE_PLANKS, 4));
        var alicePackets = new Witness();
        var bobPackets = new Witness();
        var alice = human(server, "RemoteInboxAlice", alicePackets);
        var bob = human(server, "RemoteInboxBob", bobPackets);
        ReloadCoordinator.chat(alice.getId(), alice.getGameProfile().getName(), "@" + BOT + " stale request",
            alice.getUUID().toString());
        var failure = new AtomicReference<String>();
        var craftDecisions = new AtomicInteger();
        var outageResponses = new AtomicInteger();
        var serviceRestored = new AtomicBoolean();
        var model = HttpServer.create(new InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 4);
        model.createContext("/v1/chat/completions", exchange -> {
            try (exchange) {
                String body = new String(exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8);
                if (body.contains("stale request")) failure.set("cold start interpreted old inbox traffic");
                if (body.contains(GOAL) && !serviceRestored.get()) {
                    outageResponses.incrementAndGet();
                    exchange.sendResponseHeaders(503, -1);
                    return;
                }
                if (body.contains(GOAL)) craftDecisions.incrementAndGet();
                var decision = JsonParser.parseString(body.contains(GOAL)
                    ? "{\"choice\":\"craft_items\",\"items\":[{\"item\":\"crafting_table\",\"count\":1}]}"
                    : "{\"choice\":\"chat\",\"items\":[]}").getAsJsonObject();
                var fields = JsonParser.parseString(body).getAsJsonObject().getAsJsonObject("response_format")
                    .getAsJsonObject("json_schema").getAsJsonObject("schema").getAsJsonObject("properties");
                if (fields.has("name")) decision.addProperty("name", "");
                if (fields.has("structure")) decision.add("structure", com.google.gson.JsonNull.INSTANCE);
                var message = new JsonObject();
                message.addProperty("content", decision.toString());
                respond(exchange, "{\"choices\":[{\"message\":" + message + "}]}");
            }
        });
        model.createContext("/v1/responses", exchange -> {
            try (exchange) {
                String body = new String(exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8);
                String line = PUBLIC;
                if (body.contains(REFERENCE_QUESTION)) {
                    var request = JsonParser.parseString(body).getAsJsonObject();
                    var tools = request.getAsJsonArray("tools");
                    if (tools == null || tools.size() != 1
                            || !tools.get(0).getAsJsonObject().get("name").getAsString().equals("lookup_minecraft_fact")) {
                        failure.set("remote chat must see the Minecraft reference, not server world tools");
                    } else {
                        var input = request.getAsJsonArray("input");
                        var last = input.get(input.size() - 1).getAsJsonObject();
                        if (!last.get("type").getAsString().equals("function_call_output")) {
                            respond(exchange, """
                                {"output":[{"type":"function_call","name":"lookup_minecraft_fact",
                                "call_id":"slab-note","arguments":"{\\"query\\":\\"half-height slab steps\\"}"}]}
                                """);
                            return;
                        }
                        var reference = JsonParser.parseString(last.get("output").getAsString()).getAsJsonObject();
                        if (!reference.get("known").getAsBoolean()
                                || !last.get("output").getAsString().contains("knowledge/playing-minecraft.md#slabs-torches-and-snow")) {
                            failure.set("remote chat did not get the checked-in slab note");
                        }
                    }
                } else if (body.contains(PRIVATE_QUESTION)) {
                    if (!body.contains(PRIVATE)) failure.set("private conversation was lost across controller restart");
                    line = RECALL;
                } else if (body.contains(PRIVATE_NOTE)) {
                    if (body.contains(PUBLIC)) failure.set("public conversation was mixed into private context");
                    line = PRIVATE;
                } else if (body.contains(PRIVATE)) {
                    failure.set("private history leaked into public context");
                }
                respond(exchange, "{\"output\":[{\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\""
                    + line + "\"}]}]}");
            }
        });
        model.start();
        Path state = root.resolve("persistent-controller.json").toAbsolutePath();
        Path log = root.resolve("persistent-controller.log").toAbsolutePath();
        String host = InetAddress.getLoopbackAddress().getHostName();
        var craftPuts = new AtomicInteger();
        var lostResponse = new AtomicReference<String>();
        var proxy = dropCraftResponse("http://" + host + ":" + port, craftPuts, lostResponse);
        String endpoint = "http://" + host + ":" + proxy.getAddress().getPort();
        String modelUrl = "http://" + host + ":" + model.getAddress().getPort() + "/v1";
        Process[] process = {null};
        int[] stage = {0};
        helper.onEachTick(() -> {
            boolean terminal = false;
            try {
                helper.assertTrue(failure.get() == null, failure.get());
                helper.assertTrue(helper.getTick() < 1650, "controller did not reach stage " + stage[0] + " by its tick deadline");
                helper.assertTrue(process[0] == null || process[0].isAlive(), "controller stopped before the test completed");
                // Keep network/model wall time proportional to GameTest ticks.
                Thread.sleep(20);
                var journal = Files.exists(state) ? JsonParser.parseString(Files.readString(state)).getAsJsonObject() : new JsonObject();
                switch (stage[0]) {
                    case 0 -> {
                        if (helper.getTick() < 20) return;
                        process[0] = startController(state, log, endpoint, token, modelUrl);
                        stage[0]++;
                    }
                    case 1 -> {
                        if (!journal.has("inbox")) return;
                        ReloadCoordinator.chat(alice.getId(), alice.getGameProfile().getName(), BOT + ", " + REFERENCE_QUESTION,
                            alice.getUUID().toString());
                        stage[0]++;
                    }
                    case 2 -> {
                        if (!done(journal) || !bobPackets.contains(PUBLIC)) return;
                        server.getCommands().performPrefixedCommand(alice.createCommandSourceStack(), "tell " + BOT + " " + PRIVATE_NOTE);
                        stage[0]++;
                    }
                    case 3 -> {
                        if (!alicePackets.contains(PRIVATE) || !done(journal)) return;
                        helper.assertTrue(!bobPackets.contains(PRIVATE), "a private reply reached a second player");
                        stop(process[0]);
                        Files.deleteIfExists(log);
                        process[0] = startController(state, log, endpoint, token, modelUrl);
                        server.getCommands().performPrefixedCommand(alice.createCommandSourceStack(), "tell " + BOT + " " + PRIVATE_QUESTION);
                        stage[0]++;
                    }
                    case 4 -> {
                        if (!alicePackets.contains(RECALL) || !done(journal)) return;
                        helper.assertTrue(!bobPackets.contains(RECALL), "restored private context broadcast to another player");
                        ReloadCoordinator.chat(alice.getId(), alice.getGameProfile().getName(), "@" + BOT + " " + GOAL,
                            alice.getUUID().toString());
                        stage[0]++;
                    }
                    case 5 -> {
                        if (!serviceRestored.get() && outageResponses.get() > 0) {
                            helper.assertTrue(craftPuts.get()==0 && WayfolkTests.count(BOT, Items.SPRUCE_PLANKS)==4
                                && WayfolkTests.stored(helper, inbox, Items.CRAFTING_TABLE)==0,
                                "unavailable decision service changed the original ingredients or admitted work");
                            serviceRestored.set(true);
                        }
                        String id = lostResponse.get();
                        if (id == null) return;
                        var task = journal.getAsJsonObject("job");
                        if (task == null || !task.get("id").getAsString().equals(id)) return;
                        helper.assertTrue(task.get("submitted").getAsBoolean(), "no durable pre-submission checkpoint");
                        stop(process[0]);
                        process[0] = startController(state, log, endpoint, token, modelUrl);
                        stage[0]++;
                    }
                    case 6 -> {
                        var task = journal.getAsJsonObject("job");
                        if (task == null || !task.getAsJsonObject("message").get("text").getAsString().equals(GOAL) || !task.has("outcome")) return;
                        helper.assertTrue(done(journal), task.get("outcome").toString());
                        helper.assertTrue(task.get("id").getAsString().equals(lostResponse.get()), "reconnect replaced the original durable ID");
                        helper.assertTrue(outageResponses.get() > 0 && serviceRestored.get()
                            && craftDecisions.get() == 1 && craftPuts.get() == 1,
                            "expected unavailable service, then one decision and admission across reconnect");
                        helper.assertTrue(WayfolkTests.stored(helper, inbox, Items.CRAFTING_TABLE) == 1, "the original request produced no table in Drop Off");
                        helper.assertTrue(WayfolkTests.count(BOT, Items.SPRUCE_PLANKS) == 0, "the exact recipe inputs were not consumed");
                        terminal = true;
                    }
                    default -> throw new IllegalStateException("invalid remote test stage");
                }
            } catch (Exception e) {
                terminal = true;
                throw new IllegalStateException(e);
            } finally {
                if (terminal) {
                    try { stop(process[0]); }
                    catch (Exception e) { throw new IllegalStateException(e); }
                    finally {
                        proxy.stop(0);
                        model.stop(0);
                        RemoteBots.stop();
                        Folks.despawn(server, BOT);
                        server.getPlayerList().remove(alice);
                        server.getPlayerList().remove(bob);
                    }
                }
            }
            if (terminal) helper.succeed();
        });
    }

    static boolean done(JsonObject journal) {
        var job = journal.getAsJsonObject("job");
        return job != null && job.has("outcome") && job.getAsJsonObject("outcome").get("state").getAsString().equals("done");
    }

    static Process startController(Path state, Path log, String endpoint, String token, String modelUrl) throws IOException {
        var command = new ProcessBuilder(System.getenv("WAYFOLK_REMOTE_TEST_CONTROLLER"), "serve", state.toString());
        command.environment().put("WAYFOLK_REMOTE_URL", endpoint);
        command.environment().put("WAYFOLK_REMOTE_BOT", BOT);
        command.environment().put("WAYFOLK_REMOTE_TOKEN", token);
        command.environment().put("WAYFOLK_LLM_BASE_URL", modelUrl);
        command.environment().put("WAYFOLK_SYSTEMONE_BASE_URL", modelUrl);
        command.environment().put("WAYFOLK_LLM_API_KEY", "none");
        command.environment().put("WAYFOLK_LLM_MODEL", "local");
        command.environment().put("WAYFOLK_DECIDE_MODEL", "local");
        command.environment().put("WAYFOLK_DECIDE_TRACE", "0");
        command.environment().put("WAYFOLK_CHAT_DUMP_DIR", "");
        return command.redirectErrorStream(true).redirectOutput(ProcessBuilder.Redirect.appendTo(log.toFile())).start();
    }

    static void stop(Process process) throws Exception {
        if (process == null || !process.isAlive()) return;
        process.destroy();
        if (process.waitFor(Duration.ofSeconds(3).toMillis(), TimeUnit.MILLISECONDS)) return;
        process.destroyForcibly();
        if (!process.waitFor(3, TimeUnit.SECONDS)) throw new IllegalStateException("isolated controller did not exit");
    }

    /** Drops just the response to a real admission. The server still runs its exact job. */
    private static HttpServer dropCraftResponse(String target, AtomicInteger craftPuts,
            AtomicReference<String> lostResponse) throws IOException {
        var proxy = HttpServer.create(new InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 4);
        var client = HttpClient.newHttpClient();
        proxy.createContext("/v1/bots/", exchange -> {
            try (exchange) {
                String input = new String(exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8);
                var request = HttpRequest.newBuilder(URI.create(target + exchange.getRequestURI()))
                    .timeout(Duration.ofSeconds(5))
                    .header("Authorization", exchange.getRequestHeaders().getFirst("Authorization"));
                String bound = exchange.getRequestHeaders().getFirst("X-Wayfolk-Event");
                if (bound != null) request.header("X-Wayfolk-Event", bound);
                var response = client.send(request.method(exchange.getRequestMethod(), HttpRequest.BodyPublishers.ofString(input)).build(),
                    HttpResponse.BodyHandlers.ofByteArray());
                if (exchange.getRequestMethod().equals("PUT") && input.startsWith("craft(")) {
                    if (craftPuts.incrementAndGet() == 1 && response.statusCode() == 202) {
                        String path = exchange.getRequestURI().getPath();
                        lostResponse.set(path.substring(path.lastIndexOf('/') + 1));
                        return;
                    }
                }
                exchange.getResponseHeaders().set("Content-Type", "application/json");
                exchange.sendResponseHeaders(response.statusCode(), response.body().length);
                exchange.getResponseBody().write(response.body());
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            }
        });
        proxy.start();
        return proxy;
    }

    private static void respond(com.sun.net.httpserver.HttpExchange exchange, String body) throws IOException {
        byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
        exchange.getResponseHeaders().set("Content-Type", "application/json");
        exchange.sendResponseHeaders(200, bytes.length);
        exchange.getResponseBody().write(bytes);
    }
}
