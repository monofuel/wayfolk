package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Thread-safe loopback inbox for owner-only "Hey Racha" / "Hey Azem" voice turns.
 * Tracks active /racha/wait watcher presence so the game warns immediately if no
 * agent is listening, and holds a brief sticky window after bare wake turns.
 */
public final class RachaBridge {
    private static final int MAX_MESSAGES = 64;
    private static final int MAX_WAIT_SECONDS = 55;
    private static final long BARE_WAKE_FOLLOWUP_MS = 12_000L;
    private static final long WATCHER_GRACE_MS = 15_000L;

    private static final Set<String> FILLER_ONLY_PROMPTS = Set.of(
        "", "hey", "hi", "um", "uh", "uhm", "so", "well", "like", "wait", "hold on", "just a sec", "one sec"
    );

    private static final Pattern WAKE_PREFIX = Pattern.compile(
        "^(?:[\\p{Punct}\\s]*(?:hey|ok|okay|yo|hi|tell|also|and|oh|um|uh|wait|so|well|sorry|please))+" +
        "[\\p{Punct}\\s]*(?:racha|racho|ratcha|ratcho|ratch|ratchet|rocha|rocho|rocher|robcho|robcha|robja|" +
        "recha|recho|richa|raucha|rawcha|rache|rasha|raja|radja|raka|" +
        "rodger|roger|racher|rachel|raucher|russia|azem|azam|azim|" +
        "r[aoeu](?:b|t)?(?:ch|sh|dg|g|j)[aeou]r?)\\b[\\s,.:;!?-]*(.*)$",
        Pattern.CASE_INSENSITIVE | Pattern.DOTALL
    );

    private static final Pattern DIRECT_PREFIX = Pattern.compile(
        "^\\s*[\\p{Punct}\\s]*(?:racha|racho|ratcha|ratcho|ratch|rocha|rocho|robcho|robcha|recha|recho|rodger|roger|raja|azem)\\s*[,:;!?-]+\\s*(.+)$",
        Pattern.CASE_INSENSITIVE | Pattern.DOTALL
    );

    private static final Pattern OPENING_MENTION = Pattern.compile(
        "^.{0,32}?\\b(?:racha|racho|ratcha|ratcho|rocha|rocho|robcho|robcha|recha|recho|azem)\\b[\\s,.:;!?-]*(.*)$",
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
    private static int activeWatchers = 0;
    private static long lastWatcherSeenMs = 0L;

    private RachaBridge() {}

    /**
     * Checks whether a player is authorized to trigger the Hey Racha bridge.
     * When WAYFOLK_RACHA_ALLOWED_PLAYERS is set (comma-separated UUIDs or names),
     * only listed players match; "none" or "off" disables interception for all.
     */
    public static boolean isAllowedPlayer(String playerUuid, String playerName) {
        return isAllowedPlayer(System.getenv("WAYFOLK_RACHA_ALLOWED_PLAYERS"), playerUuid, playerName);
    }

    static boolean isAllowedPlayer(String allowList, String playerUuid, String playerName) {
        if (allowList == null || allowList.isBlank()) return true;
        String uuid = playerUuid == null ? "" : playerUuid.trim().toLowerCase(Locale.ROOT);
        String name = playerName == null ? "" : playerName.trim().toLowerCase(Locale.ROOT);
        for (String raw : allowList.split(",")) {
            String token = raw.trim().toLowerCase(Locale.ROOT);
            if (token.isEmpty() || token.equals("none") || token.equals("off")) continue;
            if ((!uuid.isEmpty() && token.equals(uuid)) || (!name.isEmpty() && token.equals(name))) {
                return true;
            }
        }
        return false;
    }

    /** Returns true if a wake prompt is bare or filler-only ("Hey Racha, so..."). */
    private static boolean isFillerOnly(String text) {
        if (text == null) return true;
        String clean = text.toLowerCase(Locale.ROOT)
            .replaceAll("[\\p{Punct}]+", " ")
            .replaceAll("\\s+", " ")
            .trim();
        return FILLER_ONLY_PROMPTS.contains(clean);
    }

    /**
     * Extracts the prompt directed at Racha if spoken text starts with a wake
     * phrase (e.g. "Hey Racha, ...", "Okay Azem ...", "Hey Ratcha ..."), or
     * returns null if the utterance is meant for the in-game bot.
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
     * when it arrives within a short window after a bare/filler-only wake turn.
     */
    public static String extractPromptForPlayer(String playerUuid, String spoken) {
        String direct = extractPrompt(spoken);
        if (direct != null) {
            synchronized (LOCK) {
                if (isFillerOnly(direct) && playerUuid != null && !playerUuid.isBlank()) {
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

    /** Returns true when a /racha/wait watcher is actively connected (or recently re-arming). */
    public static boolean isWatcherConnected() {
        synchronized (LOCK) {
            return activeWatchers > 0
                || (lastWatcherSeenMs > 0L && (System.currentTimeMillis() - lastWatcherSeenMs) <= WATCHER_GRACE_MS);
        }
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
     * timeoutSeconds elapses (clamped to 1..55 seconds). Marks the watcher live.
     */
    public static JsonObject waitForNext(long afterId, int timeoutSeconds) {
        int clamped = Math.max(1, Math.min(timeoutSeconds, MAX_WAIT_SECONDS));
        long deadline = System.currentTimeMillis() + clamped * 1000L;
        synchronized (LOCK) {
            activeWatchers++;
            lastWatcherSeenMs = System.currentTimeMillis();
            try {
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
            } finally {
                activeWatchers = Math.max(0, activeWatchers - 1);
                lastWatcherSeenMs = System.currentTimeMillis();
            }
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
            activeWatchers = 0;
            lastWatcherSeenMs = 0L;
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
        out.addProperty("watcherConnected", activeWatchers > 0
            || (lastWatcherSeenMs > 0L && (System.currentTimeMillis() - lastWatcherSeenMs) <= WATCHER_GRACE_MS));
        return out;
    }
}
