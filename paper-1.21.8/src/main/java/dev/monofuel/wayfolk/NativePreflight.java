package dev.monofuel.wayfolk;

import dev.monofuel.wayfolk.nim.Wayfolk;
import dev.monofuel.wayfolk.nim.Query;
import dev.monofuel.wayfolk.nim.Reply;
import dev.monofuel.wayfolk.nim.WayfolkException;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.HashSet;
import java.util.concurrent.TimeUnit;
import java.util.jar.JarEntry;
import java.util.jar.JarOutputStream;

public final class NativePreflight {
    static void check(Path directory, Path loader, Path library, Path state) throws Exception {
        Files.createDirectories(directory);
        Path archive = Files.createTempFile(directory, "preflight-", ".jar");
        Process child = null;
        try {
            try (var out = new JarOutputStream(Files.newOutputStream(archive))) {
                var written = new HashSet<String>();
                for (Class<?> type : new Class<?>[] {NativePreflight.class, Wayfolk.class, Query.class, Reply.class, WayfolkException.class}) {
                    writeClass(out, written, type);
                }
            }
            var command = new java.util.ArrayList<>(java.util.List.of(
                Path.of(System.getProperty("java.home"), "bin", "java").toString(), "-XX:-CreateCoredumpOnCrash",
                "-XX:ErrorFile=" + directory.resolve("hs_err_%p.log"), "-cp", archive.toAbsolutePath().toString(),
                NativePreflight.class.getName(), loader.toAbsolutePath().toString(), library.toAbsolutePath().toString()));
            if (state != null) command.add(state.toAbsolutePath().toString());
            Path log = directory.resolve("preflight.log");
            child = new ProcessBuilder(command).redirectErrorStream(true).redirectOutput(log.toFile()).start();
            if (!child.waitFor(5, TimeUnit.SECONDS)) throw new IOException("native preflight exceeded five-second deadline");
            if (child.exitValue() != 0) throw new IOException("native preflight failed (exit " + child.exitValue() + "); see " + log);
        } finally {
            if (child != null && child.isAlive()) {
                child.destroyForcibly();
                child.waitFor(5, TimeUnit.SECONDS);
            }
            Files.deleteIfExists(archive);
        }
    }

    private static void writeClass(JarOutputStream out, java.util.Set<String> written, Class<?> type) throws IOException {
        String name = type.getName().replace('.', '/') + ".class";
        if (!written.add(name)) return;
        try (var in = type.getResourceAsStream("/" + name)) {
            if (in == null) throw new IOException("missing preflight class resource: " + name);
            out.putNextEntry(new JarEntry(name));
            in.transferTo(out);
            out.closeEntry();
        }
        for (Class<?> nested : type.getDeclaredClasses()) writeClass(out, written, nested);
    }

    public static void main(String[] args) throws Exception {
        Wayfolk.load(args[0]);
        Wayfolk.reload(args[1]);
        if (Wayfolk.layoutHash() != Wayfolk.LAYOUT_HASH) throw new IllegalStateException("buffer layout mismatch");
        Thread runtime = new Thread(() -> {
            if (args.length > 2) {
                try {
                    Wayfolk.restoreState(Files.readString(Path.of(args[2])), 1);
                    while (!Wayfolk.restoreStep()) Thread.onSpinWait();
                } catch (Exception e) {
                    throw new IllegalStateException("snapshot restore failed", e);
                }
            } else {
                Wayfolk.start("");
                Wayfolk.requestQuiescence();
                Wayfolk.addFolk("Preflight", 7);
            }
            ByteBuffer world = ByteBuffer.allocateDirect((int)Wayfolk.WORLD_BUFFER_SIZE).order(ByteOrder.LITTLE_ENDIAN);
            ByteBuffer actions = ByteBuffer.allocateDirect((int)Wayfolk.ACTION_BUFFER_SIZE).order(ByteOrder.LITTLE_ENDIAN);
            Wayfolk.bindBuffers(world, world.capacity(), actions, actions.capacity());
            if (args.length == 2) {
                world.putInt((int)Wayfolk.HEADER_FOLK_COUNT, 1);
                world.putInt((int)(Wayfolk.FOLKS_OFFSET + Wayfolk.FOLK_ENTITY_ID), 7);
                world.putDouble((int)(Wayfolk.FOLKS_OFFSET + Wayfolk.FOLK_POS_Y), 64);
                world.put((int)(Wayfolk.FOLKS_OFFSET + Wayfolk.FOLK_ON_GROUND), (byte)1);
            }
            for (int i = 0; i < 3; i++) {
                world.putLong((int)Wayfolk.HEADER_TICK, i);
                Wayfolk.tick();
            }
            Wayfolk.requestQuiescence();
            while (!Wayfolk.workersReady()) Thread.onSpinWait();
            // The chat worker may still be finishing a local facts preload; wait up to
            // the reload quiescence deadline.
            long deadline = System.nanoTime() + java.util.concurrent.TimeUnit.SECONDS.toNanos(5);
            while (!Wayfolk.quiescent() && System.nanoTime() < deadline) Thread.onSpinWait();
            if (!Wayfolk.quiescent()) throw new IllegalStateException("preflight worker unexpectedly busy");
            Wayfolk.requestDispose();
            while (!Wayfolk.disposed()) Thread.onSpinWait();
            Wayfolk.shutdown();
            Wayfolk.shutdown();
        }, "Server thread");
        runtime.setUncaughtExceptionHandler((thread, error) -> { error.printStackTrace(); System.exit(2); });
        runtime.start();
        runtime.join();
    }
}
