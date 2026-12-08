package dev.monofuel.wayfolk;

import com.mojang.logging.LogUtils;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;
import org.slf4j.Logger;

/** wayfolk log lines with sequence numbers, kept for the dev API to tail. */
public final class DevLog {
    private static final Logger LOGGER = LogUtils.getLogger();
    private static final int CAPACITY = 2000;
    private static final ArrayDeque<Entry> LINES = new ArrayDeque<>();
    private static long nextSeq = 1;

    public record Entry(long seq, long millis, String line) {}

    private DevLog() {}

    /** Logs to the game log and keeps the line for the dev API. */
    public static synchronized void info(String line) {
        LOGGER.info("wayfolk: {}", line);
        LINES.addLast(new Entry(nextSeq++, System.currentTimeMillis(), line));
        if (LINES.size() > CAPACITY) {
            LINES.removeFirst();
        }
    }

    public static synchronized List<Entry> since(long seq) {
        List<Entry> out = new ArrayList<>();
        for (Entry e : LINES) {
            if (e.seq() > seq) {
                out.add(e);
            }
        }
        return out;
    }
}
