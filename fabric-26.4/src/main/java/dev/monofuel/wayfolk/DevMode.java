package dev.monofuel.wayfolk;

import java.nio.file.Path;
import net.minecraft.server.MinecraftServer;

public final class DevMode {
    private static final String NATIVE = System.getenv("WAYFOLK_DEV_NATIVE");
    private DevMode() {}
    public static boolean nativeReload() { return NATIVE != null && !NATIVE.isEmpty(); }
    public static boolean api() { return nativeReload() || "1".equals(System.getenv("WAYFOLK_DEV_API")); }
    public static int generation() { return ReloadCoordinator.nativeGeneration(); }
    public static Path target() {
        Path configured = Path.of(NATIVE);
        if (configured.getFileName().toString().endsWith(".so")) {
            return configured.getParent().resolveSibling("reload-v1").resolve("current.json");
        }
        return configured;
    }
    static void initialLoad(Path bundled) {
        dev.monofuel.wayfolk.nim.Wayfolk.reload(bundled.toString());
        ReloadCoordinator.loaded(bundled);
    }
    public static void tick(MinecraftServer server) {
        ReloadCoordinator.rollbackTick();
        ReloadCoordinator.tick(server);
    }
    public static String reload(MinecraftServer server) { return ReloadCoordinator.request("native"); }
}
