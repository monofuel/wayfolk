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
    private static FileTime loadedTime;
    private static FileTime pendingTime;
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

    /** First load of the real library through the loader, at mod construction. */
    static void initialLoad() {
        try {
            loadCopy();
        } catch (IOException e) {
            throw new IllegalStateException("dev mode: can't load " + NATIVE, e);
        }
    }

    private static void loadCopy() throws IOException {
        Path dir = FMLPaths.GAMEDIR.get().resolve("wayfolk").resolve("natives");
        Files.createDirectories(dir);
        FileTime time = Files.getLastModifiedTime(target());
        Path copy = dir.resolve("dev-" + (generation + 1) + ".so");
        Files.copy(target(), copy, StandardCopyOption.REPLACE_EXISTING);
        try {
            Wayfolk.reload(copy.toAbsolutePath().toString());
        } catch (RuntimeException e) {
            Files.deleteIfExists(copy);
            throw e;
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
        if (now.equals(loadedTime)) {
            pendingTime = null;
        } else if (now.equals(pendingTime)) {
            pendingTime = null;
            DevLog.info(reload(server));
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
