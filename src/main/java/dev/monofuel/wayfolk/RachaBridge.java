package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.List;
import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Thread-safe loopback inbox for owner-only "Hey Racha" / "Hey Azem" voice turns.
 * Lets a coding agent watching the local DevApi wake up immediately on a spoken
 * request and stream a spoken reply straight back into the owner's VR headset.
 */
public final class RachaBridge {
    private static final int MAX_MESSAGES = 64;
    private static final int MAX_WAIT_SECONDS = 55;
    private static final long BARE_WAKE_FOLLOWUP_MS = 12_000L;

    private static final Pattern WAKE_PREFIX = Pattern.compile(
        "^(?:[\\p{Punct}\\s]*(?:hey|ok|okay|yo|hi|tell|also|and|oh|um|uh|wait|so|well|sorry|please))+" +
        "[\\p{Punct}\\s]*(?:racha|racho|ratcha|ratch|ratchet|rocha|rasha|raja|raka|rodger|roger|racher|rachel|russia|azem|azam|azim)\\b[\\s,.:;!?-]*(.*)$",
        Pattern.CASE_INSENSITIVE | Pattern.DOTALL
    );

    private static final Pattern DIRECT_PREFIX = Pattern.compile(
        "^\\s*[\\p{Punct}\\s]*(?:racha|racho|ratcha|ratch|rocha|rodger|roger|azem)\\s*[,:;!?-]+\\s*(.+)$",
        Pattern.CASE_INSENSITIVE | Pattern.DOTALL
    );

    private static final Pattern OPENING_MENTION = Pattern.compile(
        "^.{0,32}?\\b(?:racha|racho|ratcha|azem)\\b[\\s,.:;!?-]*(.*)$",
        Pattern.CASE_INSENSITIVE | Pattern.DOTALL
    );

    public record Message(
        long id,
        long timestampMs,
        String playerUuid,
        String playerName,
        String bot,
        String text,
        String rawText
    ) {
        public JsonObject toJson() {
            JsonObject o = new JsonObject();
            o.addProperty("id", id);
            o.addProperty("timestampMs", timestampMs);
            o.addProperty("playerUuid", playerUuid);
            o.addProperty("playerName", playerName);
            o.addProperty("bot", bot);
            o.addProperty("text", text);
            o.addProperty("rawText", rawText);
            return o;
        }
    }

    private static final Object LOCK = new Object();
    private static final Deque<Message> MESSAGES = new ArrayDeque<>();
    private static long nextId = 0;
    private static String pendingFollowupPlayer = "";
    private static long pendingFollowupUntilMs = 0L;

    private RachaBridge() {}

    /**
     * Extracts the prompt directed at Racha if spoken text starts with a wake
     * phrase (e.g. "Hey Racha, ...", "Okay Azem ..."), or returns null if the
     * utterance is meant for the in-game bot.
     */
    public static String extractPrompt(String spoken) {
        if (spoken == null) return null;
        String trimmed = spoken.trim();
        if (trimmed.isEmpty()) return null;

        String extra = System.getenv("WAYFOLK_RACHA_WAKE");
        if (extra != null && !extra.isBlank()) {
            String low = trimmed.toLowerCase(Locale.ROOT);
            for (String rawPrefix : extra.split(",")) {
                String p = rawPrefix.trim().toLowerCase(Locale.ROOT);
                if (!p.isEmpty() && low.startsWith(p)) {
                    String rest = trimmed.substring(p.length()).replaceFirst("^[\\s,.:;!?-]+", "").trim();
                    return rest.isEmpty() ? "hey" : rest;
                }
            }
        }

        Matcher m = WAKE_PREFIX.matcher(trimmed);
        if (m.matches()) {
            String rest = m.group(1) == null ? "" : m.group(1).trim();
            return rest.isEmpty() ? "hey" : rest;
        }

        Matcher d = DIRECT_PREFIX.matcher(trimmed);
        if (d.matches()) {
            String rest = d.group(1) == null ? "" : d.group(1).trim();
            return rest.isEmpty() ? "hey" : rest;
        }

        Matcher o = OPENING_MENTION.matcher(trimmed);
        if (o.matches()) {
            String rest = o.group(1) == null ? "" : o.group(1).trim();
            return rest.isEmpty() ? trimmed : rest;
        }

        return null;
    }

    /**
     * Resolves an owner utterance to a Racha prompt, either via wake phrase or
     * when it arrives within a short window after a bare "Hey Racha." wake turn.
     */
    public static String extractPromptForPlayer(String playerUuid, String spoken) {
        String direct = extractPrompt(spoken);
        if (direct != null) {
            synchronized (LOCK) {
                if ("hey".equals(direct) && playerUuid != null && !playerUuid.isBlank()) {
                    pendingFollowupPlayer = playerUuid;
                    pendingFollowupUntilMs = System.currentTimeMillis() + BARE_WAKE_FOLLOWUP_MS;
                } else if (playerUuid != null && playerUuid.equals(pendingFollowupPlayer)) {
                    pendingFollowupUntilMs = 0L;
                }
            }
            return direct;
        }
        if (spoken == null || spoken.isBlank() || playerUuid == null || playerUuid.isBlank()) return null;
        synchronized (LOCK) {
            if (playerUuid.equals(pendingFollowupPlayer) && System.currentTimeMillis() <= pendingFollowupUntilMs) {
                pendingFollowupUntilMs = 0L;
                return spoken.trim();
            }
        }
        return null;
    }

    /** Records an owner voice message and wakes any waiting long-poll callers. */
    public static Message enqueue(String playerUuid, String playerName, String bot, String text, String rawText) {
        synchronized (LOCK) {
            long id = ++nextId;
            Message msg = new Message(
                id,
                System.currentTimeMillis(),
                playerUuid == null ? "" : playerUuid,
                playerName == null ? "" : playerName,
                bot == null ? "" : bot,
                text == null ? "" : text,
                rawText == null ? "" : rawText
            );
            MESSAGES.addLast(msg);
            while (MESSAGES.size() > MAX_MESSAGES) {
                MESSAGES.removeFirst();
            }
            LOCK.notifyAll();
            return msg;
        }
    }

    /** Returns all buffered messages with id > afterId without blocking. */
    public static JsonObject inbox(long afterId) {
        synchronized (LOCK) {
            return snapshotLocked(afterId);
        }
    }

    /**
     * Blocks until at least one message with id > afterId arrives, or until
     * timeoutSeconds elapses (clamped to 1..55 seconds).
     */
    public static JsonObject waitForNext(long afterId, int timeoutSeconds) {
        int clamped = Math.max(1, Math.min(timeoutSeconds, MAX_WAIT_SECONDS));
        long deadline = System.currentTimeMillis() + clamped * 1000L;
        synchronized (LOCK) {
            while (nextId <= afterId) {
                long remaining = deadline - System.currentTimeMillis();
                if (remaining <= 0) break;
                try {
                    LOCK.wait(remaining);
                } catch (InterruptedException e) {
                    Thread.currentThread().interrupt();
                    break;
                }
            }
            return snapshotLocked(afterId);
        }
    }

    /** Looks up a message by id, or returns the most recent message when id <= 0. */
    public static Message find(long id) {
        synchronized (LOCK) {
            if (id <= 0) {
                return MESSAGES.peekLast();
            }
            for (Message m : MESSAGES) {
                if (m.id() == id) return m;
            }
            return MESSAGES.peekLast();
        }
    }

    /** Clears state for unit tests. */
    static void resetForTest() {
        synchronized (LOCK) {
            MESSAGES.clear();
            nextId = 0;
            pendingFollowupPlayer = "";
            pendingFollowupUntilMs = 0L;
        }
    }

    private static JsonObject snapshotLocked(long afterId) {
        JsonArray arr = new JsonArray();
        List<Message> list = new ArrayList<>(MESSAGES);
        for (Message m : list) {
            if (m.id() > afterId) {
                arr.add(m.toJson());
            }
        }
        JsonObject out = new JsonObject();
        out.add("messages", arr);
        out.addProperty("lastId", nextId);
        return out;
    }
}
