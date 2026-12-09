package dev.monofuel.wayfolk;

import dev.monofuel.wayfolk.nim.Wayfolk;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Comparator;

public final class NativeLifecycleTest {
    /** Waits up to the reload quiescence deadline; the chat worker may still be preloading facts. */
    private static void awaitQuiescence() {
        long deadline = System.nanoTime() + java.util.concurrent.TimeUnit.SECONDS.toNanos(5);
        while (!Wayfolk.quiescent() && System.nanoTime() < deadline) Thread.onSpinWait();
    }

    public static void main(String[] args) throws Exception {
        Path dir = Files.createTempDirectory("wayfolk-lifecycle-");
        Wayfolk.load(args[0]);
        Wayfolk.reload(args[1]);
        Thread server = new Thread(() -> {
            try {
                Path previousCopy = null;
                for (int i = 0; i < 1000; i++) {
                    if (i % 2 == 0) {
                        Path copy = dir.resolve("generation-" + i + ".so");
                        Files.copy(Path.of(args[1]), copy);
                        Wayfolk.reload(copy.toString());
                        if (previousCopy != null) Files.deleteIfExists(previousCopy);
                        previousCopy = copy;
                    }
                    if (Wayfolk.layoutHash() != Wayfolk.LAYOUT_HASH) {
                        throw new AssertionError("buffer layout changed");
                    }
                    Wayfolk.start(dir.resolve("lua").toString());
                    ByteBuffer world = ByteBuffer.allocateDirect((int) Wayfolk.WORLD_BUFFER_SIZE)
                        .order(ByteOrder.LITTLE_ENDIAN);
                    ByteBuffer actions = ByteBuffer.allocateDirect((int) Wayfolk.ACTION_BUFFER_SIZE);
                    Wayfolk.bindBuffers(world, world.capacity(), actions, actions.capacity());
                    Wayfolk.addFolk("Wayfarer", 7);
                    world.putInt((int) Wayfolk.HEADER_FOLK_COUNT, 1);
                    world.putInt((int) (Wayfolk.FOLKS_OFFSET + Wayfolk.FOLK_ENTITY_ID), 7);
                    Wayfolk.tick();
                    if (!Wayfolk.evalLua("Wayfarer", "setmetatable({}, {__tostring=function() error('bad result') end})").startsWith("error:")) {
                        throw new AssertionError("malformed tostring was accepted");
                    }
                    if (!Wayfolk.evalLua("Wayfarer", "setmetatable({}, {__tostring=function() while true do end end})").startsWith("error:")) {
                        throw new AssertionError("tostring execution limit was bypassed");
                    }
                    if (i % 5 == 0) {
                        Wayfolk.requestCheckpoint();
                        if (!Wayfolk.checkpointsReady()) throw new AssertionError("idle bot failed checkpoint");
                        Wayfolk.requestQuiescence();
                        awaitQuiescence();
                        if (!Wayfolk.quiescent()) throw new AssertionError("idle workers not quiescent");
                        String snapshot = Wayfolk.exportState();
                        Wayfolk.requestDispose();
                        while (!Wayfolk.disposed()) Thread.onSpinWait();
                        Wayfolk.shutdown();
                        Path copy = dir.resolve("restored-" + i + ".so");
                        Files.copy(Path.of(args[1]), copy);
                        Wayfolk.prepareReload(copy.toString());
                        Wayfolk.activateReload();
                        Wayfolk.restoreState(snapshot, i + 2);
                        while (!Wayfolk.restoreStep()) Thread.onSpinWait();
                        Wayfolk.bindBuffers(world, world.capacity(), actions, actions.capacity());
                        Wayfolk.resumeReload();
                        Wayfolk.commitReload();
                        if (previousCopy != null) Files.deleteIfExists(previousCopy);
                        previousCopy = copy;
                        Wayfolk.tick();
                    }
                    Wayfolk.removeFolk("Wayfarer");
                    Wayfolk.requestQuiescence();
                    awaitQuiescence();
                    if (!Wayfolk.quiescent()) throw new AssertionError("workers unexpectedly busy");
                    Wayfolk.requestDispose();
                    while (!Wayfolk.disposed()) Thread.onSpinWait();
                    Wayfolk.shutdown();
                    Wayfolk.shutdown();
                    try {
                        Wayfolk.reload(dir.resolve("missing.so").toString());
                        throw new AssertionError("missing library accepted");
                    } catch (IllegalStateException expected) {
                        if (Wayfolk.layoutHash() != Wayfolk.LAYOUT_HASH) {
                            throw new AssertionError("failed reload replaced the library");
                        }
                    }
                }
            } catch (Exception e) {
                throw new RuntimeException(e);
            }
        }, "Server thread");
        server.setUncaughtExceptionHandler((thread, error) -> {
            error.printStackTrace();
            System.exit(1);
        });
        server.start();
        server.join();
        try (var paths = Files.walk(dir)) {
            for (Path path : paths.sorted(Comparator.reverseOrder()).toList()) {
                Files.delete(path);
            }
        }
    }
}
