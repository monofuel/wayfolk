package dev.monofuel.wayfolk;

import dev.monofuel.wayfolk.nim.Query;
import dev.monofuel.wayfolk.nim.Wayfolk;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Comparator;

public final class NativeTransactionTest {
    private static void rejected(Runnable operation) {
        try { operation.run(); throw new AssertionError("invalid native transaction accepted"); }
        catch (IllegalStateException expected) {}
    }

    private static void dispose() {
        Wayfolk.requestQuiescence();
        if (!Wayfolk.quiescent()) throw new AssertionError("fixture unexpectedly busy");
        Wayfolk.requestDispose();
        while (!Wayfolk.disposed()) Thread.onSpinWait();
        Wayfolk.shutdown();
    }

    private static Path fixture(Path dir, String name, String source) throws Exception {
        Path file = dir.resolve(name + ".c"), lib = dir.resolve(name + ".so");
        Files.writeString(file, source);
        Process compiler = new ProcessBuilder("cc", "-shared", "-fPIC", file.toString(), "-o", lib.toString()).inheritIO().start();
        if (compiler.waitFor() != 0) throw new AssertionError("fixture compile failed");
        return lib;
    }

    public static void main(String[] args) throws Exception {
        Path dir = Files.createTempDirectory("wayfolk-transaction-");
        Path state = dir.resolve("saved.json");
        ReloadCoordinator.atomicWrite(state, "{\"value\":1}");
        ReloadCoordinator.atomicWrite(state, "{\"value\":2}");
        Path backup = state.resolveSibling("saved.json.previous");
        if (!Files.readString(backup).equals("{\"value\":1}")) throw new AssertionError("previous good snapshot not retained");
        Files.writeString(state, "{truncated");
        ReloadCoordinator.atomicWrite(state, "{\"value\":3}");
        if (!Files.readString(backup).equals("{\"value\":1}")) throw new AssertionError("corrupt primary replaced good backup");
        Path wrongAbi = fixture(dir, "wrong-abi", "const char *genny_abi_fingerprint(void) { return \"wrong\"; }");
        Path missing = fixture(dir, "missing-exports", "const char *genny_abi_fingerprint(void) { return \"" + Wayfolk.ABI_FINGERPRINT + "\"; }");
        Path crashing = fixture(dir, "crashing", "#include <stdlib.h>\n__attribute__((constructor)) void crash(void) { abort(); }");
        Path corrupt = dir.resolve("corrupt.so"); Files.writeString(corrupt, "not an ELF library");
        NativePreflight.check(dir, Path.of(args[0]), Path.of(args[1]), null);
        for (Path invalid : new Path[] {wrongAbi, missing, crashing, corrupt}) {
            try {
                NativePreflight.check(dir, Path.of(args[0]), invalid, null);
                throw new AssertionError("invalid preflight accepted");
            } catch (java.io.IOException expected) {
                if (Files.readString(dir.resolve("preflight.log")).contains("ClassNotFoundException")) {
                    throw new AssertionError("preflight rejected its own classpath", expected);
                }
            }
        }
        Wayfolk.load(args[0]); Wayfolk.reload(args[1]);
        Thread runtime = new Thread(() -> {
            try {
                Wayfolk.start(dir.resolve("lua").toString()); Wayfolk.addFolk("Probe", 7);
                ByteBuffer world = ByteBuffer.allocateDirect((int)Wayfolk.WORLD_BUFFER_SIZE).order(ByteOrder.LITTLE_ENDIAN);
                ByteBuffer actions = ByteBuffer.allocateDirect((int)Wayfolk.ACTION_BUFFER_SIZE).order(ByteOrder.LITTLE_ENDIAN);
                world.putInt((int)Wayfolk.HEADER_FOLK_COUNT, 1);
                world.putInt((int)(Wayfolk.FOLKS_OFFSET + Wayfolk.FOLK_ENTITY_ID), 7);
                world.putDouble((int)(Wayfolk.FOLKS_OFFSET + Wayfolk.FOLK_POS_Y), 64);
                world.put((int)(Wayfolk.FOLKS_OFFSET + Wayfolk.FOLK_ON_GROUND), (byte)1);
                Wayfolk.bindBuffers(world, world.capacity(), actions, actions.capacity()); Wayfolk.tick();
                Wayfolk.evalLua("Probe", "memory.set('progress', 17)");
                Query previous = Wayfolk.takeQuery();
                long previousId=previous.getId();
                String previousKind=previous.getKind(),previousFolk=previous.getFolk();
                if(previousId==0 || !previousKind.equals("survival") || !previousFolk.equals("Probe"))
                    throw new AssertionError("fixture did not retain its real queued survival observation");
                for (Path invalid : new Path[] {wrongAbi, missing, corrupt}) {
                    rejected(() -> Wayfolk.prepareReload(invalid.toString()));
                    if (previous.getId() != previousId || !previous.getKind().equals(previousKind)
                        || !previous.getFolk().equals(previousFolk) || Wayfolk.layoutHash() != Wayfolk.LAYOUT_HASH)
                        throw new AssertionError("rejection changed active generation");
                }
                Path candidate = dir.resolve("candidate.so"); Files.copy(Path.of(args[1]), candidate);
                Wayfolk.prepareReload(candidate.toString());
                if (previous.getId() != previousId) throw new AssertionError("prepare invalidated handles");
                Wayfolk.cancelReload();
                if (previous.getId() != previousId) throw new AssertionError("cancel invalidated handles");
                Wayfolk.requestCheckpoint(); Wayfolk.requestQuiescence();
                String saved = Wayfolk.exportState();
                dispose();
                Wayfolk.prepareReload(candidate.toString()); Wayfolk.activateReload();
                rejected(() -> previous.getId());
                try {
                    Wayfolk.restoreState(saved.replace("\"schema\":" + Wayfolk.SNAPSHOT_SCHEMA, "\"schema\":999"), 2);
                    throw new AssertionError("invalid snapshot schema accepted");
                } catch (dev.monofuel.wayfolk.nim.WayfolkException expected) {}
                Query failed = Wayfolk.takeQuery();
                dispose(); Wayfolk.rollbackReload();
                rejected(() -> previous.getId()); rejected(() -> failed.getId());
                previous.close(); failed.close();
                Wayfolk.restoreState(saved, 3); while (!Wayfolk.restoreStep()) Thread.onSpinWait();
                Wayfolk.bindBuffers(world, world.capacity(), actions, actions.capacity()); Wayfolk.resumeReload(); Wayfolk.tick();
                if (!Wayfolk.evalLua("Probe", "memory.get('progress')").equals("17")) throw new AssertionError("rollback lost progress");
                dispose();
            } catch (Exception e) { throw new IllegalStateException(e); }
        }, "Server thread");
        runtime.setUncaughtExceptionHandler((thread, error) -> { error.printStackTrace(); System.exit(2); });
        runtime.start(); runtime.join();
        try (var paths = Files.walk(dir)) {
            for (Path path : paths.sorted(Comparator.reverseOrder()).toList()) Files.delete(path);
        }
    }
}
