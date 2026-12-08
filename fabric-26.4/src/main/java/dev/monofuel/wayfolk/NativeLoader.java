package dev.monofuel.wayfolk;

import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import net.fabricmc.loader.api.FabricLoader;

public final class NativeLoader {
    private static final String RESOURCE_DIR = "/natives/linux-x86_64/";

    private NativeLoader() {}
    private static Path loader;
    static Path loaderPath() { return loader; }

    public static void load() {
        if (DevMode.nativeReload()) {
            loader = extract("libwayfolk_loader.so");
            dev.monofuel.wayfolk.nim.Wayfolk.load(loader.toString());
            DevMode.initialLoad(extract("libwayfolk.so"));
            DevLog.info("dev mode: native hot reload from " + DevMode.target());
            return;
        }
        dev.monofuel.wayfolk.nim.Wayfolk.load(extract("libwayfolk.so").toString());
    }

    public static Path extract(String name) {
        String resource = RESOURCE_DIR + name;
        Path dir = FabricLoader.getInstance().getGameDir().resolve("wayfolk").resolve("natives");
        Path lib;
        try (InputStream in = NativeLoader.class.getResourceAsStream(resource)) {
            if (in == null) {
                throw new IllegalStateException("missing " + resource + " in the wayfolk jar");
            }
            Files.createDirectories(dir);
            lib = Files.createTempFile(dir, name + "-", ".so");
            Files.copy(in, lib, StandardCopyOption.REPLACE_EXISTING);
        } catch (IOException e) {
            throw new IllegalStateException("failed to extract " + resource, e);
        }
        return lib.toAbsolutePath();
    }
}
