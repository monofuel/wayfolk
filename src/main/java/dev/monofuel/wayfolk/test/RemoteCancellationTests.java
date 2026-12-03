package dev.monofuel.wayfolk.test;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.RemoteBots;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.UUID;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.storage.LevelResource;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * One remote Lua program: a long real walk, then a craft guarded on confirmed
 * arrival. The fixture cancels the job while the walk is visibly in progress.
 *
 * Boundaries this fixture proves (and only these): a wrong or missing bearer
 * credential gets 401 and leaves the job running; an authorized DELETE on the
 * same job ID halts the remainder so the craft never runs; carried inputs, a
 * labelled destination chest and the world floor are unchanged; and a later
 * connection re-sending the same ID and Lua receives the stored terminal
 * receipt without starting physical work again. It does not prove where the
 * walk stops, which receipts a cancelled step records, or controller-side
 * (remote_controller) chat cancellation.
 */
@GameTestHolder("wayfolk_remote")
@PrefixGameTestTemplate(false)
public final class RemoteCancellationTests {
    private static final String BOT = "RemoteCanceller";
    private static final String JOB = "0000000000000000000000000000c0de";
    private static final BlockPos START = new BlockPos(2, 1, 2);
    private static final BlockPos TARGET = new BlockPos(13, 1, 13);
    private static final BlockPos DROP_OFF = new BlockPos(7, 1, 1);

    @GameTest(template="empty16", timeoutTicks=900, batch="remote_cancellation")
    public static void validCancellationHaltsGuardedCraftAndReplaysReceipt(GameTestHelper helper) throws Exception {
        WayfolkTests.floor(helper);
        var server = helper.getLevel().getServer();
        helper.setBlock(DROP_OFF, Blocks.CHEST);
        NewOwnerWoodTests.label(helper, DROP_OFF, "Drop Off");
        ((Container) helper.getBlockEntity(DROP_OFF)).setItem(0, new ItemStack(Items.COBBLESTONE, 3));
        Path root = server.getWorldPath(LevelResource.ROOT);
        Files.createDirectories(root);
        String token = UUID.randomUUID().toString();
        String wrong = UUID.randomUUID().toString();
        int port;
        try (var socket = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) { port = socket.getLocalPort(); }
        Files.writeString(root.resolve("wayfolk-remote.json"), "{\"port\":" + port + ",\"bots\":{\"" + BOT + "\":\"" + token + "\"}}");
        RemoteBots.start(server);
        var folk = Folks.get(BOT);
        if (folk == null) {
            RemoteBots.stop();
            throw new IllegalStateException("dedicated remote actor did not spawn");
        }
        var start = Vec3.atBottomCenterOf(helper.absolutePos(START));
        var target = Vec3.atBottomCenterOf(helper.absolutePos(TARGET));
        folk.teleportTo(helper.getLevel(), start.x, start.y, start.z, 0, 0);
        folk.getInventory().setItem(4, new ItemStack(Items.SPRUCE_PLANKS, 4));
        String program = """
            local x, y, z = %s, %s, %s
            local arrived = walk_to(x, y, z)
            local p = observe().position
            if not arrived.ok or (p.x-x)^2 + (p.z-z)^2 > 0.49 then
              return false, "arrival was not confirmed; the craft stays guarded"
            end
            local made = craft("crafting_table", 1)
            if not made.ok then return false, "craft was not confirmed" end
            return true
            """.formatted(target.x, target.y, target.z);

        // Owned, finite threads: one worker plus the HTTP client's executor.
        ExecutorService worker = Executors.newSingleThreadExecutor(r -> daemon(r, "Wayfolk cancellation fixture"));
        ExecutorService httpThreads = Executors.newFixedThreadPool(2, r -> daemon(r, "Wayfolk cancellation HTTP"));
        var abort = new AtomicBoolean();
        var midpoint = new CompletableFuture<Void>();
        URI endpoint = URI.create("http://" + InetAddress.getLoopbackAddress().getHostName() + ":" + port + "/v1/bots/" + BOT);
        URI job = endpoint.resolve(endpoint.getPath() + "/jobs/" + JOB);
        CompletableFuture<JsonObject[]> wire = CompletableFuture.supplyAsync(() -> {
            try { return cancelOverWire(httpThreads, endpoint, job, token, wrong, program, midpoint, abort); }
            catch (Exception e) { throw new IllegalStateException(e); }
        }, worker);

        long[] settledTick = {-1};
        double[][] rest = {null};
        helper.onEachTick(() -> {
            boolean terminal = false;
            try {
                Thread.sleep(10);
                helper.assertTrue(helper.getTick() < 850, "cancellation fixture did not settle by its tick deadline");
                double travelled = folk.position().distanceTo(start);
                double remaining = folk.position().distanceTo(target);
                // Stable midpoint: the walk has visibly left the start and is still far from arrival.
                if (!midpoint.isDone() && travelled >= 2.0 && remaining >= 6.0) midpoint.complete(null);
                helper.assertTrue(midpoint.isDone() || remaining >= 6.0,
                    "the walk neared its target before the fixture reached a stable cancellation midpoint");
                if (!wire.isDone()) return;
                var replies = wire.join();
                if (rest[0] == null) {
                    var outcome = replies[0];
                    helper.assertTrue("cancelled".equals(outcome.get("state").getAsString()), "expected cancelled: " + outcome);
                    for (var receipt : outcome.getAsJsonArray("results")) {
                        var skill = receipt.getAsJsonObject().get("skill");
                        helper.assertTrue(skill == null || !"craft".equals(skill.getAsString()),
                            "the guarded craft ran after cancellation: " + outcome);
                    }
                    helper.assertTrue(outcome.equals(replies[1]) && outcome.equals(replies[2]),
                        "same ID on a new connection changed the stored receipt");
                    rest[0] = new double[]{folk.getX(), folk.getY(), folk.getZ()};
                    settledTick[0] = helper.getTick();
                    return;
                }
                // Observe 40 more ticks: no replayed walk or craft after the same-ID retry.
                if (helper.getTick() - settledTick[0] < 40) return;
                helper.assertTrue(Math.abs(folk.getX() - rest[0][0]) < 0.25 && Math.abs(folk.getZ() - rest[0][2]) < 0.25,
                    "the actor kept moving after a terminal cancellation or same-ID retry");
                helper.assertTrue(folk.position().distanceTo(target) > 1.0, "the cancelled walk still arrived");
                helper.assertTrue(WayfolkTests.count(BOT, Items.SPRUCE_PLANKS) == 4, "carried recipe inputs changed");
                helper.assertTrue(WayfolkTests.count(BOT, Items.CRAFTING_TABLE) == 0, "a crafting table was produced");
                helper.assertTrue(WayfolkTests.stored(helper, DROP_OFF, Items.CRAFTING_TABLE) == 0
                    && WayfolkTests.stored(helper, DROP_OFF, Items.COBBLESTONE) == 3, "the destination chest changed");
                helper.assertTrue(helper.getBlockState(DROP_OFF).is(Blocks.CHEST)
                    && !helper.getBlockState(START.below()).isAir() && !helper.getBlockState(TARGET.below()).isAir(),
                    "the fixture world changed");
                terminal = true;
            } catch (InterruptedException e) {
                terminal = true;
                Thread.currentThread().interrupt();
                throw new IllegalStateException("cancellation fixture interrupted", e);
            } catch (RuntimeException e) {
                terminal = true;
                throw e;
            } finally {
                if (terminal) {
                    abort.set(true);
                    midpoint.complete(null);
                    wire.cancel(true);
                    worker.shutdownNow();
                    httpThreads.shutdownNow();
                    RemoteBots.stop();
                    Folks.despawn(server, BOT);
                    try {
                        helper.assertTrue(worker.awaitTermination(3, TimeUnit.SECONDS)
                            && httpThreads.awaitTermination(3, TimeUnit.SECONDS), "cancellation fixture threads did not exit");
                    } catch (InterruptedException e) {
                        Thread.currentThread().interrupt();
                        throw new IllegalStateException("cancellation teardown interrupted", e);
                    }
                }
            }
            if (terminal) helper.succeed();
        });
    }

    private static JsonObject[] cancelOverWire(ExecutorService threads, URI endpoint, URI job, String token, String wrong,
            String program, CompletableFuture<Void> midpoint, AtomicBoolean abort) throws Exception {
        var client = HttpClient.newBuilder().executor(threads).connectTimeout(Duration.ofSeconds(5)).build();
        var admitted = request(client, job, "PUT", token, program);
        require(admitted.statusCode() == 202, "guarded program was not admitted: " + admitted.body());
        midpoint.get(30, TimeUnit.SECONDS);
        require(!abort.get(), "fixture aborted before cancellation");
        require(running(client, job, token), "the walk was not still executing at the midpoint");
        // Authority boundary: wrong and missing credentials cannot cancel or read the job.
        require(request(client, job, "DELETE", wrong, "").statusCode() == 401, "a wrong credential reached the job");
        require(request(client, job, "DELETE", "", "").statusCode() == 401, "a missing credential reached the job");
        require(request(client, job, "GET", wrong, "").statusCode() == 401, "a wrong credential read the job");
        Thread.sleep(150);
        require(running(client, job, token), "an unauthorized request changed the running job");
        var cancel = request(client, job, "DELETE", token, "");
        require(cancel.statusCode() == 200, "authorized cancellation was refused: " + cancel.body());
        JsonObject outcome = null;
        for (int i = 0; i < 500 && !abort.get(); i++) {
            var reply = JsonParser.parseString(request(client, job, "GET", token, "").body()).getAsJsonObject();
            String state = reply.get("state").getAsString();
            if (!state.equals("queued") && !state.equals("running")) { outcome = reply; break; }
            Thread.sleep(20);
        }
        require(outcome != null, "cancellation did not reach a terminal receipt");
        // Reconnect: a fresh client re-sends the exact ID and Lua; the stored receipt must come back as-is.
        var fresh = HttpClient.newBuilder().executor(threads).connectTimeout(Duration.ofSeconds(5)).build();
        var retry = request(fresh, job, "PUT", token, program);
        require(retry.statusCode() == 200, "same-ID retry was not answered from the receipt: " + retry.body());
        require(request(fresh, job, "PUT", token, "walk_to(0,64,0)").statusCode() == 409, "same ID accepted changed Lua");
        var status = request(fresh, job, "GET", token, "");
        return new JsonObject[]{outcome, JsonParser.parseString(retry.body()).getAsJsonObject(),
            JsonParser.parseString(status.body()).getAsJsonObject()};
    }

    private static boolean running(HttpClient client, URI job, String token) throws Exception {
        var reply = request(client, job, "GET", token, "");
        return reply.statusCode() == 200 && reply.body().contains("\"running\"");
    }

    private static HttpResponse<String> request(HttpClient client, URI uri, String method, String token, String body) throws Exception {
        var request = HttpRequest.newBuilder(uri).timeout(Duration.ofSeconds(5));
        if (!token.isEmpty()) request.header("Authorization", "Bearer " + token);
        return client.send(request.method(method, HttpRequest.BodyPublishers.ofString(body)).build(), HttpResponse.BodyHandlers.ofString());
    }

    private static Thread daemon(Runnable work, String name) {
        Thread thread = new Thread(work, name);
        thread.setDaemon(true);
        return thread;
    }

    private static void require(boolean ok, String message) {
        if (!ok) throw new IllegalStateException(message);
    }
}
