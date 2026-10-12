package dev.monofuel.wayfolk;

import dev.monofuel.wayfolk.nim.Wayfolk;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.attribute.FileTime;
import net.minecraft.server.MinecraftServer;
import net.minecraftforge.fml.loading.FMLPaths;

/**
 * Development-only features, enabled by environment variables on the game
 * process. WAYFOLK_DEV_NATIVE (path to a freshly built libwayfolk.so) turns on
 * native hot reload and the dev API; WAYFOLK_DEV_API=1 turns on just the API.
 */
public final class DevMode {
    private static final String NATIVE = System.getenv("WAYFOLK_DEV_NATIVE");
    private static final int POLL_TICKS = 20;

    private static int generation;
    private static Path loadedCopy;
    /** The bundled library, when it's what is running (dev build unusable at startup). */
    private static Path bundledLib;
    private static FileTime loadedTime;
    private static FileTime pendingTime;
    private static FileTime failedTime;
    private static int ticks;

    private DevMode() {}

    public static boolean nativeReload() {
        return NATIVE != null && !NATIVE.isEmpty();
    }

    public static boolean api() {
        return nativeReload() || "1".equals(System.getenv("WAYFOLK_DEV_API"));
    }

    public static int generation() {
        return generation;
    }

    public static Path target() {
        return Path.of(NATIVE);
    }

    /**
     * First load of the real library through the loader, at mod construction.
     * If the dev build doesn't match this jar's Java code (an old build left
     * over), the library bundled in the jar is loaded instead; the next dev
     * build is picked up as usual.
     */
    static void initialLoad(Path bundled) {
        try {
            loadCopy();
        } catch (IOException | RuntimeException e) {
            DevLog.info("dev library unusable (" + e.getMessage() + "), using the bundled one until the next build");
            Wayfolk.reload(bundled.toString());
            bundledLib = bundled;
            try {
                loadedTime = Files.getLastModifiedTime(target());
            } catch (IOException ignored) {
                loadedTime = null;
            }
            failedTime = loadedTime;
            generation++;
        }
    }

    private static void loadCopy() throws IOException {
        Path dir = FMLPaths.GAMEDIR.get().resolve("wayfolk").resolve("natives");
        Files.createDirectories(dir);
        FileTime time = Files.getLastModifiedTime(target());
        Path copy = Files.createTempFile(dir, "dev-", ".so");
        Files.copy(target(), copy, StandardCopyOption.REPLACE_EXISTING);
        try {
            Wayfolk.reload(copy.toAbsolutePath().toString());
        } catch (RuntimeException e) {
            Files.deleteIfExists(copy);
            throw e;
        }
        if (Wayfolk.layoutHash() != Wayfolk.LAYOUT_HASH) {
            // Always go back to whatever was running before, or the mismatched
            // library would stay bound and crash on the next tick.
            Path previous = loadedCopy != null ? loadedCopy : bundledLib;
            if (previous != null) {
                Wayfolk.reload(previous.toAbsolutePath().toString());
            }
            Files.deleteIfExists(copy);
            throw new IllegalStateException(
                "the new library's buffer layout doesn't match the running Java code; restart the game");
        }
        if (loadedCopy != null) {
            Files.deleteIfExists(loadedCopy);
        }
        loadedCopy = copy;
        loadedTime = time;
        generation++;
    }

    /** Polls the target library and reloads it once a new build has settled. */
    public static void tick(MinecraftServer server) {
        if (!nativeReload() || ++ticks < POLL_TICKS) {
            return;
        }
        ticks = 0;
        FileTime now;
        try {
            now = Files.getLastModifiedTime(target());
        } catch (IOException e) {
            return;
        }
        if (now.equals(loadedTime) || now.equals(failedTime)) {
            pendingTime = null;
        } else if (now.equals(pendingTime)) {
            pendingTime = null;
            String result = reload(server);
            if (result.startsWith("native reload failed")) {
                failedTime = now;
            }
            DevLog.info(result);
        } else {
            pendingTime = now;
        }
    }

    /** Swaps in the latest build of the native library. Server thread only. */
    public static String reload(MinecraftServer server) {
        if (!nativeReload()) {
            return "dev mode off (WAYFOLK_DEV_NATIVE not set)";
        }
        Folks.detach(server);
        String result;
        try {
            loadCopy();
            result = "native reloaded (generation " + generation + ")";
        } catch (IOException | RuntimeException e) {
            result = "native reload failed, keeping generation " + generation + ": " + e.getMessage();
        }
        Folks.attach(server);
        return result;
    }
}
