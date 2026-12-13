package dev.monofuel.wayfolk.client;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.List;

/**
 * Pure voice-activity detection matching the tuned browser voice parameters
 * (16 kHz PCM16 mono, 900 ms silence commit, 28 s max turn, 8-frame pre-roll)
 * plus server voice URL derivation. Zero Minecraft dependencies so unit tests
 * run directly against it.
 */
public final class VoiceVad {
    public static final int TARGET_RATE = 16000;
    public static final int SILENCE_COMMIT_MS = 1500;
    public static final int MAX_TURN_MS = 28000;
    public static final int PRE_ROLL_FRAMES = 8;
    public static final int DEFAULT_VOICE_PORT = 25597;
    public static final double METER_FLOOR_DB = -60.0;
    public static final double METER_CEIL_DB = -10.0;

    public enum Action { NONE, START, AUDIO, COMMIT }

    public record StepResult(Action action, double rms, double meterLevel, List<byte[]> preRoll, int heldMs) {}

    private double floor = 0.01;
    private int loud = 0;
    private boolean inTurn = false;
    private double silentMs = 0.0;
    private double turnMs = 0.0;
    private final Deque<byte[]> preRoll = new ArrayDeque<>(PRE_ROLL_FRAMES + 1);

    public boolean inTurn() { return inTurn; }

    public synchronized void reset() {
        floor = 0.01;
        loud = 0;
        inTurn = false;
        silentMs = 0.0;
        turnMs = 0.0;
        preRoll.clear();
    }

    /** Compute normalized RMS (0..1) of 16-bit signed little-endian mono PCM. */
    public static double pcm16Rms(byte[] pcm, int length) {
        int samples = length / 2;
        if (samples <= 0) return 0.0;
        double energy = 0.0;
        for (int i = 0; i < samples * 2; i += 2) {
            int lo = pcm[i] & 0xff;
            int hi = pcm[i + 1];
            short s = (short) ((hi << 8) | lo);
            double v = s / 32768.0;
            energy += v * v;
        }
        return Math.sqrt(energy / samples);
    }

    /** Map linear RMS to 0..1 on the browser meter's -60..-10 dB scale. */
    public static double meterScale(double rms) {
        double db = 20.0 * Math.log10(Math.max(rms, 1e-6));
        return Math.max(0.0, Math.min(1.0, (db - METER_FLOOR_DB) / (METER_CEIL_DB - METER_FLOOR_DB)));
    }

    /** Advance VAD by one captured PCM16 frame using the exact browser thresholds. */
    public synchronized StepResult step(byte[] frame, boolean playbackActive) {
        double rms = pcm16Rms(frame, frame.length);
        double meter = meterScale(rms);
        double frameMs = ((frame.length / 2.0) / TARGET_RATE) * 1000.0;
        double threshold = Math.max(0.015, floor * 3.0) * (playbackActive ? 2.5 : 1.0);

        if (!inTurn) {
            floor = floor * 0.95 + rms * 0.05;
            preRoll.addLast(frame);
            while (preRoll.size() > PRE_ROLL_FRAMES) preRoll.removeFirst();
            loud = rms > threshold ? loud + 1 : 0;
            if (loud >= 2) {
                inTurn = true;
                silentMs = 0.0;
                turnMs = 0.0;
                List<byte[]> burst = new ArrayList<>(preRoll);
                preRoll.clear();
                return new StepResult(Action.START, rms, meter, burst, 0);
            }
            return new StepResult(Action.NONE, rms, meter, List.of(), 0);
        }

        turnMs += frameMs;
        silentMs = rms < threshold * 0.6 ? silentMs + frameMs : 0.0;
        if (silentMs >= SILENCE_COMMIT_MS || turnMs >= MAX_TURN_MS) {
            int held = (int) Math.round(silentMs);
            inTurn = false;
            loud = 0;
            silentMs = 0.0;
            turnMs = 0.0;
            return new StepResult(Action.COMMIT, rms, meter, List.of(), held);
        }
        return new StepResult(Action.AUDIO, rms, meter, List.of(), 0);
    }

    /** Build ordered candidate base URLs (without trailing slash) for the active server. */
    public static List<String> deriveCandidates(String serverIp, String envUrl, String savedUrl) {
        List<String> out = new ArrayList<>();
        addCleanUrl(out, envUrl);
        addCleanUrl(out, savedUrl);
        String host = extractHost(serverIp);
        if (host.isEmpty() || isLoopback(host)) {
            addCleanUrl(out, "http://127.0.0.1:" + DEFAULT_VOICE_PORT);
            addCleanUrl(out, "http://localhost:" + DEFAULT_VOICE_PORT);
        } else {
            addCleanUrl(out, "https://" + host + ":" + DEFAULT_VOICE_PORT);
            addCleanUrl(out, "http://" + host + ":" + DEFAULT_VOICE_PORT);
            addCleanUrl(out, "http://127.0.0.1:" + DEFAULT_VOICE_PORT);
        }
        return out;
    }

    public static String extractHost(String serverIp) {
        if (serverIp == null) return "";
        String s = serverIp.trim();
        if (s.isEmpty()) return "";
        if (s.startsWith("[")) {
            int close = s.indexOf(']');
            return close > 1 ? s.substring(1, close) : "";
        }
        int colon = s.lastIndexOf(':');
        if (colon > 0 && s.indexOf(':') == colon) {
            return s.substring(0, colon).trim();
        }
        return s;
    }

    public static boolean isLoopback(String host) {
        if (host == null) return true;
        String h = host.trim().toLowerCase(java.util.Locale.ROOT);
        return h.isEmpty() || h.equals("127.0.0.1") || h.equals("localhost") || h.equals("::1");
    }

    public static String wsUrlFor(String httpBaseUrl) {
        String base = stripTrailingSlash(httpBaseUrl);
        if (base.startsWith("https://")) return "wss://" + base.substring("https://".length()) + "/ws";
        if (base.startsWith("http://")) return "ws://" + base.substring("http://".length()) + "/ws";
        return "ws://" + base + "/ws";
    }

    private static void addCleanUrl(List<String> list, String raw) {
        if (raw == null) return;
        String s = stripTrailingSlash(raw.trim());
        if (s.isEmpty()) return;
        if (!s.startsWith("http://") && !s.startsWith("https://")) return;
        if (!list.contains(s)) list.add(s);
    }

    private static String stripTrailingSlash(String s) {
        while (s.endsWith("/")) s = s.substring(0, s.length() - 1);
        return s;
    }
}
