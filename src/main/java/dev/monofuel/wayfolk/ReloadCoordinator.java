package dev.monofuel.wayfolk;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.nim.Wayfolk;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.security.MessageDigest;
import java.util.HexFormat;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import net.minecraft.server.MinecraftServer;

public final class ReloadCoordinator {
    private record Candidate(String kind, String id, Path library, String bundle) {}
    private static final String[] LUA_FILES = {"lib.lua", "skills.lua", "build.lua", "policy.lua"};
    private static final ScheduledExecutorService IO = Executors.newSingleThreadScheduledExecutor(r -> {
        Thread thread = new Thread(r, "Wayfolk reload IO");
        thread.setDaemon(true);
        return thread;
    });
    private static volatile Path luaDirectory, runtimeDirectory;
    private static volatile Candidate offered;
    private static volatile boolean watching;
    private static volatile String acceptedLua = "", acceptedNative = "", rejected = "";
    private static String sampledLua = "", sampledNative = "";
    private static long luaSampleTime, nativeSampleTime;
    private static Candidate candidate;
    private static CompletableFuture<?> future;
    private static String phase = "committed", kind = "", reason = "", request = "", snapshot;
    private static long started, phaseStarted, sequence;
    private static int generation = 1;
    private static int nativeGeneration = 1, luaGeneration = 1;
    private static boolean refreshed, detached, preparedNative, preparedLua, oldDisposed, activated, candidateOwned;
    private static String queuedKind, queuedRequest;
    private static final java.util.ArrayDeque<Path> ACCEPTED_NATIVE_FILES = new java.util.ArrayDeque<>();
    private static volatile String watcherError = "";
    private record HumanEvent(int id, String name, String text) {}
    private static final java.util.ArrayDeque<HumanEvent> HUMAN_EVENTS = new java.util.ArrayDeque<>();

    private ReloadCoordinator() {}

    static void loaded(Path bundled) {
        try { acceptedNative = hash(readBounded(bundled, 64 * 1024 * 1024)); }
        catch (Exception e) { throw new IllegalStateException("could not fingerprint bundled library", e); }
    }

    public static synchronized void start() {
        luaDirectory = Path.of(dev.monofuel.wayfolk.Wayfolk.luaDir());
        runtimeDirectory = luaDirectory.getParent().resolve("reloads");
        watching = true;
    }

    static {
        IO.scheduleWithFixedDelay(() -> {
            if (!watching) return;
            try {
                Candidate lua = readLua();
                long now = System.nanoTime();
                if (!lua.id.equals(sampledLua)) { sampledLua = lua.id; luaSampleTime = now; }
                else if (now - luaSampleTime >= TimeUnit.MILLISECONDS.toNanos(500)) offer(lua);
                if (DevMode.nativeReload()) {
                    Candidate nativeBuild = readNative();
                    if (!nativeBuild.id.equals(sampledNative)) { sampledNative = nativeBuild.id; nativeSampleTime = now; }
                    else if (now - nativeSampleTime >= TimeUnit.MILLISECONDS.toNanos(500)) offer(nativeBuild);
                }
                watcherError = "";
            } catch (Exception e) {
                watcherError = e.getMessage();
            }
        }, 500, 500, TimeUnit.MILLISECONDS);
    }

    private static void offer(Candidate value) {
        String accepted = value.kind.equals("lua") ? acceptedLua : acceptedNative;
        if (accepted.isEmpty() && value.kind.equals("lua")) { acceptedLua = value.id; return; }
        if (!value.id.equals(accepted) && !value.id.equals(rejected)) offered = value;
    }

    private static byte[] readBounded(Path path, int limit) throws IOException {
        if (Files.size(path) > limit) throw new IOException("file exceeds reload size limit: " + path.getFileName());
        try (var in = Files.newInputStream(path)) {
            byte[] bytes = in.readNBytes(limit + 1);
            if (bytes.length > limit) throw new IOException("file grew beyond reload size limit");
            return bytes;
        }
    }

    private static String hash(byte[] value) throws Exception {
        return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(value));
    }

    private static Candidate readLua() throws Exception {
        JsonObject bundle = new JsonObject();
        for (String name : LUA_FILES) bundle.addProperty(name,
            new String(readBounded(luaDirectory.resolve(name), 262144), java.nio.charset.StandardCharsets.UTF_8));
        String text = bundle.toString();
        return new Candidate("lua", hash(text.getBytes(java.nio.charset.StandardCharsets.UTF_8)), null, text);
    }

    private static Candidate readNative() throws Exception {
        Path manifest = DevMode.target();
        JsonObject node = JsonParser.parseString(new String(readBounded(manifest, 4096),
            java.nio.charset.StandardCharsets.UTF_8)).getAsJsonObject();
        if (node.get("schema").getAsInt() != 1) throw new IOException("unknown native manifest schema");
        String id = node.get("buildId").getAsString();
        if (!id.matches("[a-f0-9]{64}")) throw new IOException("invalid native build ID");
        Path library = manifest.toAbsolutePath().getParent().resolve(node.get("library").getAsString()).normalize();
        if (!library.getParent().equals(manifest.toAbsolutePath().getParent())) throw new IOException("library outside manifest directory");
        byte[] bytes = readBounded(library, 64 * 1024 * 1024);
        if (!hash(bytes).equals(id)) throw new IOException("native build SHA-256 mismatch");
        return new Candidate("native", id, library, null);
    }

    public static synchronized String request(String type) {
        if (!watching) return "no active Minecraft world";
        if (type.equals("native") && !DevMode.nativeReload()) return "dev mode off (WAYFOLK_DEV_NATIVE not set)";
        String id = "reload-" + ++sequence;
        if (busy()) { queuedKind = type; queuedRequest = id; return "reload queued (" + id + ")"; }
        begin(type, null, id);
        return "reload requested (" + request + ")";
    }

    private static boolean busy() {
        return !phase.equals("committed") && !phase.equals("rejected") && !phase.equals("rolled_back");
    }

    private static void phase(String next) { phase = next; phaseStarted = System.nanoTime(); }

    private static void begin(String type, Candidate value, String id) {
        request = id;
        started = System.nanoTime(); kind = type; reason = "";
        refreshed = detached = preparedNative = preparedLua = oldDisposed = activated = candidateOwned = false;
        candidate = value;
        phase("preparing");
        future = CompletableFuture.supplyAsync(() -> {
            Path ownedCopy = null;
            try {
                Candidate selected = value != null ? value : type.equals("lua") ? readLua() : readNative();
                if (type.equals("native")) {
                    Files.createDirectories(runtimeDirectory);
                    Path copy = Files.createTempFile(runtimeDirectory, "candidate-", ".so");
                    ownedCopy = copy;
                    Files.copy(selected.library, copy, StandardCopyOption.REPLACE_EXISTING);
                    if (!hash(readBounded(copy, 64 * 1024 * 1024)).equals(selected.id)) throw new IOException("candidate changed during copy");
                    selected = new Candidate(type, selected.id, copy, null);
                    preflight(copy, null);
                }
                return selected;
            } catch (Exception e) {
                if (ownedCopy != null) {
                    try { Files.deleteIfExists(ownedCopy); } catch (IOException cleanup) { e.addSuppressed(cleanup); }
                }
                throw new IllegalStateException(e);
            }
        }, IO);
    }

    private static void preflight(Path library, Path state) throws Exception {
        NativePreflight.check(runtimeDirectory, NativeLoader.loaderPath(), library, state);
    }

    static void atomicWrite(Path path, String contents) throws IOException {
        Files.createDirectories(path.toAbsolutePath().getParent());
        Path temporary = Files.createTempFile(path.toAbsolutePath().getParent(), "snapshot-", ".tmp");
        try {
            try (FileChannel out = FileChannel.open(temporary, StandardOpenOption.WRITE)) {
                ByteBuffer bytes = java.nio.charset.StandardCharsets.UTF_8.encode(contents);
                while (bytes.hasRemaining()) out.write(bytes);
                out.force(true);
            }
            if (validBackup(path)) {
                Path backup = path.resolveSibling(path.getFileName() + ".previous");
                Path tempBackup = Files.createTempFile(path.toAbsolutePath().getParent(), "backup-", ".tmp");
                try {
                    Files.copy(path, tempBackup, StandardCopyOption.REPLACE_EXISTING);
                    try (FileChannel out = FileChannel.open(tempBackup, StandardOpenOption.WRITE)) { out.force(true); }
                    Files.move(tempBackup, backup, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
                } finally { Files.deleteIfExists(tempBackup); }
            }
            Files.move(temporary, path, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
            try (FileChannel directory = FileChannel.open(path.toAbsolutePath().getParent(), StandardOpenOption.READ)) { directory.force(true); }
        } finally { Files.deleteIfExists(temporary); }
    }

    private static boolean validBackup(Path path) {
        try {
            String text = new String(readBounded(path, 16 * 1024 * 1024), java.nio.charset.StandardCharsets.UTF_8);
            int depth = 0;
            boolean quoted = false, escaped = false;
            for (int i = 0; i < text.length(); i++) {
                char ch = text.charAt(i);
                if (quoted) {
                    if (escaped) escaped = false;
                    else if (ch == '\\') escaped = true;
                    else if (ch == '"') quoted = false;
                } else if (ch == '"') quoted = true;
                else if (ch == '{' || ch == '[') { if (++depth > 32) return false; }
                else if (ch == '}' || ch == ']') depth--;
            }
            return JsonParser.parseString(text).isJsonObject();
        } catch (IOException | RuntimeException e) { return false; }
    }

    public static synchronized void tick(MinecraftServer server) {
        drainWrites();
        if (!busy()) {
            if (queuedKind != null) { String next = queuedKind; String id = queuedRequest; queuedKind = queuedRequest = null; begin(next, null, id); }
            else if (offered != null) {
                Candidate next = offered; offered = null;
                if (!next.id.equals(rejected) && !(next.kind.equals("lua") ? next.id.equals(acceptedLua) : next.id.equals(acceptedNative))) begin(next.kind, next, "reload-" + ++sequence);
            }
            return;
        }
        try {
            switch (phase) {
                case "preparing" -> {
                    if (!future.isDone()) return;
                    if (!preparedLua && !preparedNative) {
                        candidate = (Candidate)future.join();
                        if (kind.equals("native")) {
                            candidateOwned = true;
                            Wayfolk.prepareReload(candidate.library.toString());
                            preparedNative = true;
                        } else { Wayfolk.prepareLua(candidate.bundle); preparedLua = true; }
                    }
                    if (kind.equals("lua") && !Wayfolk.stageLua()) return;
                    Wayfolk.requestCheckpoint(); phase("waiting_checkpoint");
                }
                case "waiting_checkpoint" -> {
                    if (elapsedPhase() > 10_000) throw new IllegalStateException("checkpoint deadline exceeded; active legacy task has no safe resume point");
                    if (!Wayfolk.checkpointsReady()) return;
                    Folks.pause(); detached = true;
                    Wayfolk.requestQuiescence(); phase("quiescing");
                }
                case "quiescing" -> {
                    if (elapsedPhase() > 5_000) throw new IllegalStateException("model quiescence deadline exceeded; keeping the busy generation");
                    if (!Wayfolk.quiescent()) return;
                    JsonObject state = JsonParser.parseString(Wayfolk.exportState()).getAsJsonObject();
                    state.addProperty("buildId", acceptedNative);
                    state.addProperty("abi", Wayfolk.ABI_FINGERPRINT);
                    snapshot = state.toString();
                    if (kind.equals("lua")) { Wayfolk.prepareLua(candidate.bundle); refreshed = true; }
                    final String saved = snapshot;
                    future = CompletableFuture.runAsync(() -> {
                        try {
                            Path path = runtimeDirectory.resolve("runtime.json");
                            atomicWrite(path, saved);
                            JsonObject policy = JsonParser.parseString(saved).getAsJsonObject().getAsJsonObject("policy");
                            Path memory = Path.of(policy.get("directory").getAsString()).getParent().resolve("memory");
                            for (var value : policy.getAsJsonArray("folks")) {
                                JsonObject folk = value.getAsJsonObject();
                                atomicWrite(memory.resolve(folk.get("name").getAsString() + ".json"), folk.get("memory").toString());
                            }
                            if (kind.equals("native")) preflight(candidate.library, path);
                            else atomicWrite(runtimeDirectory.resolve("lua-" + candidate.id + ".json"), candidate.bundle);
                        } catch (Exception e) { throw new IllegalStateException(e); }
                    }, IO);
                    phase("activating");
                }
                case "activating" -> {
                    if (kind.equals("lua") && refreshed && !Wayfolk.stageLua()) return;
                    if (!future.isDone()) return;
                    future.join();
                    if (kind.equals("lua")) {
                        Wayfolk.commitLua(); acceptedLua = candidate.id; generation++; luaGeneration++;
                        Wayfolk.resumeReload(); Folks.resume(); detached = false;
                        phase("committed"); reason = "lua reloaded"; DevLog.info(reason + " (" + request + ")");
                    } else {
                        if (!oldDisposed) {
                            Wayfolk.requestDispose(); oldDisposed = true; return;
                        }
                        if (!Wayfolk.disposed()) return;
                        Wayfolk.shutdown();
                        drainWrites();
                        Wayfolk.activateReload(); activated = true; nativeGeneration++;
                        Wayfolk.restoreState(snapshot, ++generation);
                        phase("restoring");
                    }
                }
                case "restoring" -> {
                    if (elapsedPhase() > 5_000) throw new IllegalStateException("native restoration deadline exceeded");
                    if (!Wayfolk.restoreStep()) return;
                    if (!Wayfolk.workersReady()) return;
                    Bridge.bind();
                    Wayfolk.commitReload(); activated = false; preparedNative = false;
                    acceptedNative = candidate.id;
                    ACCEPTED_NATIVE_FILES.add(candidate.library);
                    while (ACCEPTED_NATIVE_FILES.size() > 2) deleteLater(ACCEPTED_NATIVE_FILES.remove());
                    Wayfolk.resumeReload(); Folks.resume(); detached = false;
                    phase("committed"); reason = "native reloaded (generation " + generation + ")"; DevLog.info(reason);
                }
            }
        } catch (RuntimeException e) { reject(e); }
    }

    private static void reject(RuntimeException error) {
        reason = error.getMessage();
        if (candidate != null) rejected = candidate.id;
        try {
            if (activated) {
                Wayfolk.requestQuiescence();
                Wayfolk.requestDispose();
                phase("rolling_back");
                return;
            }
            if (preparedNative) { Wayfolk.cancelReload(); preparedNative = false; }
            if (candidateOwned && !activated) deleteLater(candidate.library);
            if (oldDisposed) {
                if (!Wayfolk.disposed()) { phase("recovering"); return; }
                Wayfolk.shutdown();
                Wayfolk.restoreState(snapshot, ++generation);
                phase("recovering_state");
                oldDisposed = false;
                return;
            }
            Wayfolk.cancelLua();
            Wayfolk.resumeReload();
            Folks.resume(); detached = false;
            phase("rejected");
        } catch (RuntimeException failure) {
            reason += "; recovery pending: " + failure.getMessage();
        }
        DevLog.info("reload rejected (" + request + "): " + reason);
    }

    public static synchronized void rollbackTick() {
        if (phase.equals("recovering_state")) {
            if (!Wayfolk.restoreStep()) return;
            Bridge.bind(); Wayfolk.resumeReload(); Folks.resume(); detached = false;
            phase("rolled_back"); return;
        }
        if (phase.equals("recovering") && Wayfolk.disposed()) {
            Wayfolk.shutdown(); Wayfolk.restoreState(snapshot, ++generation);
            phase("recovering_state"); return;
        }
        if (!phase.equals("rolling_back") || !Wayfolk.disposed()) return;
        Wayfolk.shutdown();
        Wayfolk.rollbackReload(); activated = false; preparedNative = false; nativeGeneration++;
        deleteLater(candidate.library);
        Wayfolk.restoreState(snapshot, ++generation);
        phase("recovering_state"); DevLog.info("reload rolling back: " + reason);
    }

    private static long elapsedPhase() { return TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - phaseStarted); }

    public static boolean detached() { return detached; }
    public static int generation() { return generation; }
    public static int nativeGeneration() { return nativeGeneration; }

    public static synchronized JsonObject status() {
        JsonObject value = new JsonObject();
        value.addProperty("requestId", request); value.addProperty("phase", phase); value.addProperty("kind", kind);
        value.addProperty("generation", generation); value.addProperty("buildId", acceptedNative);
        value.addProperty("nativeGeneration", nativeGeneration); value.addProperty("luaGeneration", luaGeneration);
        value.addProperty("luaBuildId", acceptedLua); value.addProperty("reason", reason);
        value.addProperty("elapsedMs", started == 0 ? 0 : TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - started));
        value.addProperty("queuedRequestId", queuedRequest);
        value.addProperty("watcherError", watcherError);
        return value;
    }

    private static void drainWrites() {
        if (activated) return;
        while (Wayfolk.pendingWrites() > 0) {
            JsonObject write = JsonParser.parseString(Wayfolk.takeWrite()).getAsJsonObject();
            IO.execute(() -> {
                try { atomicWrite(Path.of(write.get("path").getAsString()), write.get("contents").getAsString()); }
                catch (IOException e) { DevLog.info("memory persistence failed: " + e.getMessage()); }
            });
        }
    }

    private static void deleteLater(Path path) {
        IO.execute(() -> {
            try { Files.deleteIfExists(path); }
            catch (IOException e) { DevLog.info("native candidate cleanup failed: " + e.getMessage()); }
        });
    }

    public static void chat(int id, String name, String text) {
        if (detached) HUMAN_EVENTS.add(new HumanEvent(id, name, text));
        else Wayfolk.onChat(id, name, text);
    }

    public static void playerJoined(int id, String name) {
        if (detached) HUMAN_EVENTS.add(new HumanEvent(id, name, null));
        else Wayfolk.playerJoined(id, name);
    }

    static void flushHumanEvents() {
        while (!HUMAN_EVENTS.isEmpty()) {
            HumanEvent event = HUMAN_EVENTS.remove();
            if (event.text == null) Wayfolk.playerJoined(event.id, event.name);
            else Wayfolk.onChat(event.id, event.name, event.text);
        }
    }

    public static synchronized void stop() {
        Folks.pause();
        watching = false;
        Wayfolk.requestQuiescence();
        int timeout = Integer.parseInt(System.getenv().getOrDefault("WAYFOLK_LLM_TIMEOUT_SECONDS", "30"));
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(timeout + 5);
        while (!Wayfolk.quiescent() && System.nanoTime() < deadline) {
            try { Thread.sleep(5); } catch (InterruptedException e) { Thread.currentThread().interrupt(); throw new IllegalStateException(e); }
        }
        Wayfolk.requestDispose();
        while (!Wayfolk.disposed()) Thread.onSpinWait();
        Wayfolk.shutdown(); drainWrites();
        if (activated) {
            Wayfolk.rollbackReload(); activated = false; preparedNative = false;
        } else if (preparedNative) {
            Wayfolk.cancelReload(); preparedNative = false;
        }
        Wayfolk.cancelLua();
        detached = false; offered = null; queuedKind = null;
        HUMAN_EVENTS.clear();
        phase("committed"); reason = "world stopped";
        CompletableFuture.runAsync(() -> {}, IO).join();
    }
}
