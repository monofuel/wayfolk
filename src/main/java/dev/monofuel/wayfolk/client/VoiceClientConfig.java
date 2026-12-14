package dev.monofuel.wayfolk.client;

import com.google.gson.Gson;
import com.google.gson.GsonBuilder;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.LinkedHashMap;
import java.util.Map;

/** Persistent client-only VR voice preferences and per-server session tokens. */
public final class VoiceClientConfig {
    private static final Gson GSON = new GsonBuilder().setPrettyPrinting().create();

    public boolean muted = false;
    public String micName = "";
    public String voiceUrl = "";
    public int chatLingerSeconds = 30;
    public Map<String, String> tokens = new LinkedHashMap<>();

    public static VoiceClientConfig load(Path file) {
        try {
            if (Files.isRegularFile(file)) {
                VoiceClientConfig parsed = GSON.fromJson(Files.readString(file), VoiceClientConfig.class);
                if (parsed != null) {
                    if (parsed.micName == null) parsed.micName = "";
                    if (parsed.voiceUrl == null) parsed.voiceUrl = "";
                    if (parsed.chatLingerSeconds < 10 || parsed.chatLingerSeconds > 120) {
                        parsed.chatLingerSeconds = 30;
                    }
                    if (parsed.tokens == null) parsed.tokens = new LinkedHashMap<>();
                    return parsed;
                }
            }
        } catch (Exception ignored) {
            // Fall back cleanly to defaults if the file is unreadable or corrupt.
        }
        return new VoiceClientConfig();
    }

    public synchronized void save(Path file) {
        try {
            Files.createDirectories(file.getParent());
            Path tmp = file.resolveSibling(file.getFileName().toString() + ".tmp");
            Files.writeString(tmp, GSON.toJson(this));
            Files.move(tmp, file, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
        } catch (IOException ignored) {
            try {
                Files.writeString(file, GSON.toJson(this));
            } catch (IOException ignored2) {
                // Best-effort local client preference persistence.
            }
        }
    }

    public synchronized String tokenFor(String baseUrl) {
        if (baseUrl == null || tokens == null) return "";
        String t = tokens.get(baseUrl);
        return t == null ? "" : t;
    }

    public synchronized void setToken(String baseUrl, String token, Path file) {
        if (baseUrl == null || baseUrl.isEmpty()) return;
        if (tokens == null) tokens = new LinkedHashMap<>();
        if (token == null || token.isEmpty()) tokens.remove(baseUrl);
        else tokens.put(baseUrl, token);
        save(file);
    }
}
