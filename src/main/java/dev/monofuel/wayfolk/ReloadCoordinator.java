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
    private static final String[] LUA_FILES = {
        "catalog.lua",
        "vr_social.lua",
        "stranding_recovery.lua",
        "goal_verify.lua",
        "policy.lua"
    };
    private static final ScheduledExecutorService IO = Executors.newSingleThreadScheduledExecutor(r -> {
        Thread thread = new Thread(r, "Wayfolk reload IO");
        thread.setDaemon(true);
        return thread;
    });
    private static volatile Path luaDirectory, runtimeDirectory;
    private static final Object LUA_FILES_LOCK = new Object();
    private static volatile boolean publishingLua;
    private static volatile long luaPublicationEpoch;
    private static boolean deployedLua, publicationStarted;
    private static Path luaBackup;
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
    private record HumanEvent(int id, String name, String text, String folk, String recipient, String actor) {}
    private static final java.util.concurrent.ConcurrentLinkedQueue<HumanEvent> HUMAN_EVENTS = new java.util.concurrent.ConcurrentLinkedQueue<>();

    private ReloadCoordinator() {}

    static void loaded(Path bundled) {
        try { acceptedNative = hash(readBounded(bundled, 64 * 1024 * 1024)); }
        catch (Exception e) { throw new IllegalStateException("could not fingerprint bundled library", e); }
    }

    public static synchronized void start() {
        luaDirectory = Path.of(dev.monofuel.wayfolk.Wayfolk.luaDir());
        if (DevMcp.enabled()) prepareLuaDirectory();
        runtimeDirectory = luaDirectory.getParent().resolve("reloads");
        watching = true;
        generation++;
    }

    static {
        IO.scheduleWithFixedDelay(() -> {
            if (!watching || publishingLua) return;
            try {
                long epoch = luaPublicationEpoch;
                Candidate lua = readLua();
                long now = System.nanoTime();
                if (!lua.id.equals(sampledLua)) { sampledLua = lua.id; luaSampleTime = now; }
                else if (!publishingLua && epoch == luaPublicationEpoch && now - luaSampleTime >= TimeUnit.MILLISECONDS.toNanos(500)) offer(lua);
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
        synchronized (LUA_FILES_LOCK) {
            JsonObject bundle = new JsonObject();
            for (String name : LUA_FILES) bundle.addProperty(name,
                new String(readBounded(luaDirectory.resolve(name), 262144), java.nio.charset.StandardCharsets.UTF_8));
            String text = bundle.toString();
            return new Candidate("lua", hash(text.getBytes(java.nio.charset.StandardCharsets.UTF_8)), null, text);
        }
    }

    public static synchronized String deployLua(JsonObject bundle) {
        if (!watching) throw new IllegalStateException("no active world");
        if (busy()) throw new IllegalStateException("reload already in progress");
        if (bundle.size() != LUA_FILES.length) throw new IllegalArgumentException("complete Lua bundle required");
        for (String name : LUA_FILES) {
            if (!bundle.has(name) || !bundle.get(name).isJsonPrimitive() || !bundle.get(name).getAsJsonPrimitive().isString() ||
                bundle.get(name).getAsString().getBytes(java.nio.charset.StandardCharsets.UTF_8).length > 262144)
                throw new IllegalArgumentException("missing or oversized Lua file: " + name);
        }
        try {
            JsonObject canonical = new JsonObject();
            for (String name : LUA_FILES) canonical.add(name, bundle.get(name));
            String text = canonical.toString();
            String id = hash(text.getBytes(java.nio.charset.StandardCharsets.UTF_8));
            publishingLua = true;
            luaPublicationEpoch++;
            offered = null;
            begin("lua", new Candidate("lua", id, null, text), "reload-" + ++sequence);
            deployedLua = true;
            luaBackup = null;
            return request;
        } catch (Exception e) { publishingLua = false; throw new IllegalStateException(e); }
    }

    private static void publishLuaBundle(Candidate value) throws Exception {
        Path staged = Files.createTempDirectory(luaDirectory.getParent(), "lua-stage-");
        JsonObject bundle = JsonParser.parseString(value.bundle).getAsJsonObject();
        Path defaults = luaDirectory.resolve(".defaults");
        if (Files.exists(defaults)) Files.copy(defaults, staged.resolve(".defaults"));
        for (String name : LUA_FILES) atomicWrite(staged.resolve(name), bundle.get(name).getAsString());
        synchronized (LUA_FILES_LOCK) {
            luaBackup = luaDirectory.getParent().resolve(Files.readSymbolicLink(luaDirectory));
            publishLuaLink(staged);
        }
    }

    static void prepareLuaDirectory() {
        synchronized (LUA_FILES_LOCK) {
            Path lua = Path.of(dev.monofuel.wayfolk.Wayfolk.luaDir());
            Path marker = lua.resolveSibling("lua-migration.json");
            try {
                if (Files.isSymbolicLink(lua)) return;
                if (!Files.exists(lua) && Files.exists(marker)) {
                    Path saved = lua.getParent().resolve(JsonParser.parseString(Files.readString(marker)).getAsJsonObject().get("directory").getAsString());
                    if (Files.isDirectory(saved)) { luaDirectory = lua; publishLuaLink(saved); Files.delete(marker); return; }
                }
                if (!Files.isDirectory(lua)) return;
                Path initial = lua.resolveSibling("lua-initial-" + java.util.UUID.randomUUID());
                JsonObject record = new JsonObject(); record.addProperty("directory", initial.getFileName().toString());
                atomicWrite(marker, record.toString());
                Files.move(lua, initial, StandardCopyOption.ATOMIC_MOVE);
                luaDirectory = lua; publishLuaLink(initial);
                Files.deleteIfExists(marker);
            } catch (IOException e) { throw new IllegalStateException("could not prepare atomic Lua publication", e); }
        }
    }

    private static void publishLuaLink(Path directory) throws IOException {
        Path link = luaDirectory.resolveSibling("lua-link-" + java.util.UUID.randomUUID());
        try {
            Files.createSymbolicLink(link, directory.getFileName());
            Files.move(link, luaDirectory, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
            try (FileChannel parent = FileChannel.open(luaDirectory.getParent(), StandardOpenOption.READ)) { parent.force(true); }
        } finally { Files.deleteIfExists(link); }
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
        if (!type.equals("native") && !type.equals("lua")) throw new IllegalArgumentException("unknown reload kind");
        if (!watching) return "no active Minecraft world";
        if (type.equals("native") && !DevMode.nativeReload()) return "dev mode off (WAYFOLK_DEV_NATIVE not set)";
        String id = "reload-" + ++sequence;
        if (busy()) {
            if (queuedKind != null) throw new IllegalStateException("reload queue full; inspect the existing request");
            queuedKind = type; queuedRequest = id; return "reload queued (" + id + ")";
        }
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
        deployedLua = publicationStarted = false;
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
                            else {
                                atomicWrite(runtimeDirectory.resolve("lua-" + candidate.id + ".json"), candidate.bundle);
                            }
                        } catch (Exception e) { throw new IllegalStateException(e); }
                    }, IO);
                    phase("activating");
                }
                case "activating" -> {
                    if (kind.equals("lua") && refreshed && !Wayfolk.stageLua()) return;
                    if (!future.isDone()) return;
                    future.join();
                    if (kind.equals("lua")) {
                        if (deployedLua) {
                            publicationStarted = true;
                            future = CompletableFuture.runAsync(() -> {
                                try { publishLuaBundle(candidate); }
                                catch (Exception e) { throw new IllegalStateException(e); }
                            }, IO);
                            phase("publishing");
                        } else commitLua();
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
                case "publishing" -> {
                    if (!future.isDone()) return;
                    future.join();
                    commitLua();
                }
                case "restoring_lua_files" -> {
                    if (!future.isDone()) return;
                    future.join();
                    luaBackup = null;
                    publishingLua = false;
                    Wayfolk.resumeReload(); Folks.resume(); detached = false;
                    phase("rejected");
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
            if (deployedLua && luaBackup != null) {
                future = CompletableFuture.runAsync(ReloadCoordinator::restoreLuaFiles, IO);
                phase("restoring_lua_files");
                return;
            }
            publishingLua = false;
            Wayfolk.resumeReload();
            Folks.resume(); detached = false;
            phase("rejected");
        } catch (RuntimeException failure) {
            reason += "; recovery pending: " + failure.getMessage();
        }
        DevLog.info("reload rejected (" + request + "): " + reason);
    }

    private static void commitLua() {
        Wayfolk.commitLua(); acceptedLua = candidate.id; generation++; luaGeneration++;
        Wayfolk.resumeReload(); Folks.resume(); detached = false;
        phase("committed"); reason = "lua reloaded"; DevLog.info(reason + " (" + request + ")");
        publishingLua = false;
        sampledLua = acceptedLua;
    }

    private static void restoreLuaFiles() {
        synchronized (LUA_FILES_LOCK) {
            try {
                publishLuaLink(luaBackup);
            } catch (IOException e) { throw new IllegalStateException("Lua publication rollback failed", e); }
        }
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

    private record WriteAck(String ack, boolean ok, String error) {}
    private static final java.util.concurrent.ConcurrentLinkedQueue<WriteAck> WRITE_ACKS = new java.util.concurrent.ConcurrentLinkedQueue<>();

    /**
     * Hands native writes to the IO thread. Writes carrying an ack (ownership)
     * report their durable outcome back to native code on the server thread.
     */
    private static void drainWrites() {
        if (activated) return;
        while (Wayfolk.pendingWrites() > 0) {
            JsonObject write = JsonParser.parseString(Wayfolk.takeWrite()).getAsJsonObject();
            String ack = write.has("ack") ? write.get("ack").getAsString() : null;
            IO.execute(() -> {
                try {
                    atomicWrite(Path.of(write.get("path").getAsString()), write.get("contents").getAsString());
                    if (ack != null) WRITE_ACKS.add(new WriteAck(ack, true, ""));
                } catch (IOException | RuntimeException e) {
                    DevLog.info("persistence failed: " + e.getMessage());
                    if (ack != null) WRITE_ACKS.add(new WriteAck(ack, false, String.valueOf(e.getMessage())));
                }
            });
        }
        for (WriteAck done = WRITE_ACKS.poll(); done != null; done = WRITE_ACKS.poll()) {
            try { Wayfolk.writeCompleted(done.ack, done.ok, done.error); }
            catch (RuntimeException e) { DevLog.info("write acknowledgement rejected: " + e.getMessage()); }
        }
        dev.monofuel.wayfolk.Wayfolk.ownershipResults();
    }

    private static void deleteLater(Path path) {
        IO.execute(() -> {
            try { Files.deleteIfExists(path); }
            catch (IOException e) { DevLog.info("native candidate cleanup failed: " + e.getMessage()); }
        });
    }

    public static void chat(int id, String name, String text) {
        chat(id, name, text, "");
    }

    public static void chat(int id, String name, String text, String actor) {
        RemoteBots.addressed(name, actor, text);
        if (detached) HUMAN_EVENTS.add(new HumanEvent(id, name, text, null, null, actor));
        else Wayfolk.onPublicChat(id, name, text, actor);
    }

    public static void privateChat(String folk, int id, String name, String text, String recipient) {
        if (RemoteBots.privateMessage(folk, name, recipient, text)) return;
        if (detached) HUMAN_EVENTS.add(new HumanEvent(id, name, text, folk, recipient, recipient));
        else Wayfolk.onPrivateChat(folk, id, name, text, recipient);
    }

    public static void playerJoined(int id, String name) {
        playerJoined(id, name, "");
    }

    /** Records a joined player with the server-authenticated UUID used for ownership. */
    public static void playerJoined(int id, String name, String uuid) {
        if (detached) HUMAN_EVENTS.add(new HumanEvent(id, name, null, null, null, uuid));
        else applyPlayerJoin(id, name, uuid);
    }

    private static void applyPlayerJoin(int id, String name, String uuid) {
        if (uuid.isEmpty()) Wayfolk.playerJoined(id, name);
        else Wayfolk.playerIdentity(id, name, uuid);
    }

    static void flushHumanEvents() {
        HumanEvent event;
        while ((event = HUMAN_EVENTS.poll()) != null) {
            // The native side has resumed, but the coordinator can still be detached here.
            if (event.text == null) applyPlayerJoin(event.id, event.name, event.actor);
            else if (event.folk != null) Wayfolk.onPrivateChat(event.folk, event.id, event.name, event.text, event.recipient);
            else Wayfolk.onPublicChat(event.id, event.name, event.text, event.actor);
        }
    }

    public static synchronized void stop() {
        Folks.pause();
        watching = false;
        if (publicationStarted && publishingLua) {
            try { future.join(); }
            catch (RuntimeException e) { DevLog.info("Lua publication interrupted: " + e.getMessage()); }
            if (luaBackup != null && !phase.equals("committed")) restoreLuaFiles();
        }
        publishingLua = false;
        Wayfolk.requestQuiescence();
        int timeout = Integer.parseInt(System.getenv().getOrDefault("WAYFOLK_LLM_TIMEOUT_SECONDS", "30"));
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(timeout + 5);
        while (!Wayfolk.quiescent() && System.nanoTime() < deadline) {
            drainWrites();
            try { Thread.sleep(5); } catch (InterruptedException e) { Thread.currentThread().interrupt(); throw new IllegalStateException(e); }
        }
        Wayfolk.requestDispose();
        while (!Wayfolk.disposed()) Thread.onSpinWait();
        Wayfolk.shutdown(); drainWrites();
        try { IO.submit(() -> {}).get(2, TimeUnit.SECONDS); }
        catch (Exception e) { DevLog.info("shutdown persistence flush warning: " + e.getMessage()); }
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
