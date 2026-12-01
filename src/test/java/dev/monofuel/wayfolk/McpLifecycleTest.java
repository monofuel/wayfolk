package dev.monofuel.wayfolk;

import dev.monofuel.wayfolk.mcpnim.WayfolkMcp;
import dev.monofuel.wayfolk.nim.Wayfolk;
import java.net.ServerSocket;
import java.nio.file.Files;
import java.nio.file.Path;

public final class McpLifecycleTest {
    public static void main(String[] args) throws Exception {
        WayfolkMcp.load(args[0]);
        Wayfolk.load(args[1]);
        Wayfolk.reload(args[2]);
        Path directory = Files.createTempDirectory("wayfolk-mcp-jni-");
        int port;
        try (ServerSocket socket = new ServerSocket(0)) { port = socket.getLocalPort(); }
        for (int cycle = 0; cycle < 10; cycle++) {
            WayfolkMcp.start(directory.toString(), port);
            WayfolkMcp.status("{\"worldId\":\"jni-world\",\"generation\":" + cycle + "}");
            var client = java.net.http.HttpClient.newHttpClient();
            {
                var request = java.net.http.HttpRequest.newBuilder(java.net.URI.create("http://127.0.0.1:" + port + "/mcp"))
                    .header("Content-Type", "application/json")
                    .POST(java.net.http.HttpRequest.BodyPublishers.ofString("{\"jsonrpc\":\"2.0\",\"id\":\"wait\",\"method\":\"tools/call\",\"params\":{\"name\":\"wait_for_events\",\"arguments\":{\"cursor\":" + cycle + ",\"timeout_seconds\":5}}}"))
                    .build();
                var waiting = client.sendAsync(request, java.net.http.HttpResponse.BodyHandlers.ofString());
                Wayfolk.start(directory.resolve("lua").toString());
                Wayfolk.requestQuiescence();
                while (!Wayfolk.quiescent()) Thread.onSpinWait();
                String snapshot = Wayfolk.exportState();
                Wayfolk.requestDispose();
                while (!Wayfolk.disposed()) Thread.onSpinWait();
                Wayfolk.shutdown();
                Path candidate = directory.resolve("core-" + cycle + ".so");
                Files.copy(Path.of(args[2]), candidate);
                Wayfolk.prepareReload(candidate.toString());
                Wayfolk.activateReload();
                Wayfolk.restoreState(snapshot, cycle + 2);
                while (!Wayfolk.restoreStep()) Thread.onSpinWait();
                Wayfolk.commitReload();
                Wayfolk.requestQuiescence();
                Wayfolk.requestDispose();
                while (!Wayfolk.disposed()) Thread.onSpinWait();
                Wayfolk.shutdown();
                WayfolkMcp.publish("{\"kind\":\"reload_outcome\",\"data\":{\"cycle\":" + cycle + "}}");
                if (!waiting.get(10, java.util.concurrent.TimeUnit.SECONDS).body().contains("reload_outcome"))
                    throw new AssertionError("MCP event wait lost during native reload");
            }
            if (!WayfolkMcp.take().isEmpty()) throw new AssertionError("unexpected request");
            WayfolkMcp.stop();
            if (!WayfolkMcp.event(cycle + 1).contains("reload_outcome")) throw new AssertionError("journal missing event");
        }
        try (ServerSocket socket = new ServerSocket(port)) {
            try {
                WayfolkMcp.start(directory.toString(), port);
                throw new AssertionError("occupied port accepted");
            } catch (RuntimeException expected) {
                if (expected instanceof UnsupportedOperationException) throw expected;
            }
        }
        WayfolkMcp.start(directory.toString(), port);
        var first = new java.util.concurrent.CountDownLatch(1);
        var failure = new java.util.concurrent.atomic.AtomicReference<Throwable>();
        Thread publisher = new Thread(() -> {
            try {
                for (int i = 0; i < 1000; i++) {
                    WayfolkMcp.publish("{\"kind\":\"shutdown_probe\"}");
                    first.countDown();
                }
            } catch (Throwable e) { failure.set(e); first.countDown(); }
        });
        publisher.start();
        first.await();
        WayfolkMcp.stop();
        publisher.join();
        if (failure.get() != null) throw new AssertionError("publication raced shutdown", failure.get());
        try (var paths = Files.walk(directory)) {
            for (Path path : paths.sorted(java.util.Comparator.reverseOrder()).toList()) Files.delete(path);
        }
    }
}
