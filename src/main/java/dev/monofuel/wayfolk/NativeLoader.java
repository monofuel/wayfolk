package dev.monofuel.wayfolk;

import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import net.minecraftforge.fml.loading.FMLPaths;

public final class NativeLoader {
    private static final String RESOURCE = "/natives/linux-x86_64/libwayfolk.so";

    private NativeLoader() {}

    public static void load() {
        Path dir = FMLPaths.GAMEDIR.get().resolve("wayfolk").resolve("natives");
        Path lib = dir.resolve("libwayfolk.so");
        try (InputStream in = NativeLoader.class.getResourceAsStream(RESOURCE)) {
            if (in == null) {
                throw new IllegalStateException("missing " + RESOURCE + " in the wayfolk jar");
            }
            Files.createDirectories(dir);
            Files.copy(in, lib, StandardCopyOption.REPLACE_EXISTING);
        } catch (IOException e) {
            throw new IllegalStateException("failed to extract " + RESOURCE, e);
        }
        dev.monofuel.wayfolk.nim.Wayfolk.load(lib.toAbsolutePath().toString());
    }
}
