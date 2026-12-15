package dev.monofuel.wayfolk.client;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.net.http.WebSocket;
import java.nio.ByteBuffer;
import java.nio.file.Path;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CompletionStage;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;
import javax.sound.sampled.AudioFormat;
import javax.sound.sampled.AudioInputStream;
import javax.sound.sampled.AudioSystem;
import javax.sound.sampled.DataLine;
import javax.sound.sampled.Mixer;
import javax.sound.sampled.TargetDataLine;
import net.minecraft.client.Minecraft;
import net.minecraftforge.fml.loading.FMLPaths;
import org.lwjgl.openal.AL10;
import org.lwjgl.openal.ALC10;
import org.lwjgl.system.MemoryUtil;

/**
 * Client-native VR voice bridge: connects directly to the server's existing
 * Wayfolk voice WebSocket (zero browser required), auto-pairs via the player's
 * authenticated server connection, runs the exact tuned 16 kHz VAD/pause logic,
 * streams incoming TTS PCM/WAV audio, and supports live mute & mic switching.
 */
public final class VoiceClient {
    public static final VoiceClient INSTANCE = new VoiceClient();

    private static final AudioFormat CAPTURE_FORMAT = new AudioFormat(VoiceVad.TARGET_RATE, 16, 1, true, false);
    private static final int FRAME_BYTES = (VoiceVad.TARGET_RATE / 25) * 2; // 40 ms @ 16 kHz PCM16 mono

    private final Path configPath = FMLPaths.GAMEDIR.get().resolve("wayfolk/client-voice.json");
    private final VoiceClientConfig config = VoiceClientConfig.load(configPath);
    private final VoiceVad vad = new VoiceVad();
    private final HttpClient http = HttpClient.newBuilder()
        .connectTimeout(Duration.ofSeconds(3))
        .build();
    private final ScheduledExecutorService netExec = Executors.newSingleThreadScheduledExecutor(r -> {
        Thread t = new Thread(r, "Wayfolk-Voice-Net");
        t.setDaemon(true);
        return t;
    });
    private final ExecutorService playExec = Executors.newSingleThreadExecutor(r -> {
        Thread t = new Thread(r, "Wayfolk-Voice-Play");
        t.setDaemon(true);
        return t;
    });

    private final AtomicInteger sessionGen = new AtomicInteger(0);
    private final AtomicInteger playbackGen = new AtomicInteger(0);
    private final AtomicReference<String> pendingCommand = new AtomicReference<>(null);

    private volatile boolean joined = false;
    private volatile boolean serviceAvailable = false;
    private volatile String activeBaseUrl = "";
    private volatile String activeToken = "";
    private volatile String state = "offline"; // offline, connecting, waiting, pairing, paired, error
    private volatile String botName = "";
    private volatile String activeSpeakerName = "";
    private volatile String waitingTargetName = "";
    private volatile String statusText = "";
    private volatile String lastAutoPairCode = "";
    private volatile int epoch = 0;
    private volatile int retryMs = 1500;
    private volatile WebSocket socket = null;

    // Incoming audio framing state (WebSocket thread only)
    private volatile int incomingAudioEpoch = -1;
    private volatile String incomingAudioFormat = "wav";
    private volatile int incomingAudioRate = 24000;
    private volatile String incomingAudioSpeaker = "";

    // Live playback state (rendered through Minecraft's active OpenAL Soft device)
    private final AtomicInteger queuedPlayChunks = new AtomicInteger(0);
    private volatile boolean playingAudio = false;
    private long alContextHandle = 0L;
    private int alSource = 0;

    // Live capture & HUD telemetry
    private volatile Thread captureThread = null;
    private volatile boolean captureRunning = false;
    private volatile boolean micOpen = false;
    private volatile float micLevel = 0.0f;
    private volatile boolean transcribing = false;
    private volatile long waitStartedMs = 0L;

    private VoiceClient() {}

    public boolean isAvailable() { return joined && serviceAvailable; }
    public boolean isPaired() { return joined && "paired".equals(state); }
    public boolean isMuted() { return config.muted; }
    public boolean isTalking() { return isPaired() && !config.muted && micOpen && vad.inTurn(); }
    public boolean isMicLive() { return isPaired() && !config.muted && micOpen; }
    public boolean isPlaying() { return playingAudio; }
    public boolean isTranscribing() { return transcribing; }
    public float micLevel() { return isMicLive() ? micLevel : 0.0f; }
    public String state() { return state; }
    public String botName() { return botName; }
    public String activeSpeakerName() { return activeSpeakerName.isEmpty() ? botName : activeSpeakerName; }
    public String waitingTargetName() { return waitingTargetName.isEmpty() ? botName : waitingTargetName; }
    public String statusText() { return statusText; }
    public long waitElapsedMs() { return waitStartedMs > 0 ? Math.max(0L, System.currentTimeMillis() - waitStartedMs) : 0L; }

    /** Run any queued auto-pairing command and maintain OpenAL streaming playback on the client thread. */
    public void tickClient() {
        pollOpenAlPlayback();
        Minecraft mc = Minecraft.getInstance();
        if (mc.player == null || mc.player.connection == null) return;
        String cmd = pendingCommand.getAndSet(null);
        if (cmd == null || cmd.isBlank()) return;
        String clean = cmd.startsWith("/") ? cmd.substring(1) : cmd;
        mc.player.connection.sendCommand(clean);
    }

    /** Called when the player joins a multiplayer or integrated server. */
    public void onJoinServer(String serverIp) {
        int gen = sessionGen.incrementAndGet();
        stopCapture();
        stopPlayback(true);
        closeSocket();
        joined = true;
        serviceAvailable = false;
        state = "connecting";
        botName = "";
        statusText = "";
        lastAutoPairCode = "";
        transcribing = false;
        waitStartedMs = 0L;
        retryMs = 1500;

        List<String> candidates = VoiceVad.deriveCandidates(serverIp, System.getenv("WAYFOLK_VOICE_URL"), config.voiceUrl);
        netExec.execute(() -> discoverAndConnect(gen, candidates));
    }

    /** Called when disconnecting from a world/server. */
    public void onDisconnect() {
        sessionGen.incrementAndGet();
        joined = false;
        serviceAvailable = false;
        state = "offline";
        botName = "";
        statusText = "";
        transcribing = false;
        waitStartedMs = 0L;
        pendingCommand.set(null);
        stopCapture();
        stopPlayback(true);
        closeSocket();
    }

    public boolean toggleMute() {
        setMuted(!config.muted);
        return config.muted;
    }

    public void setMuted(boolean muted) {
        if (config.muted == muted) return;
        config.muted = muted;
        config.save(configPath);
        if (muted) {
            stopCapture();
            if (isPaired()) {
                interruptPlayback();
                sendJson("{\"type\":\"cancel\"}");
            }
        } else if (isPaired()) {
            startCapture();
        }
    }

    /** List selectable microphone mixer names (empty string = System Default). */
    public List<String> listMicrophones() {
        List<String> names = new ArrayList<>();
        names.add("");
        DataLine.Info targetInfo = new DataLine.Info(TargetDataLine.class, CAPTURE_FORMAT);
        for (Mixer.Info info : AudioSystem.getMixerInfo()) {
            try {
                Mixer mixer = AudioSystem.getMixer(info);
                if (mixer.isLineSupported(targetInfo)) {
                    String n = info.getName();
                    if (n != null && !n.isBlank() && !names.contains(n)) names.add(n);
                }
            } catch (Exception ignored) {}
        }
        return names;
    }

    /** Cycle to the next available microphone (e.g., System Default -> Quest -> PC mic) live. */
    public String cycleMicrophone() {
        List<String> mics = listMicrophones();
        int idx = mics.indexOf(config.micName);
        String next = mics.get((idx + 1) % mics.size());
        config.micName = next;
        config.save(configPath);
        if (isPaired() && !config.muted) {
            stopCapture();
            startCapture();
        }
        return selectedMicLabel();
    }

    public String selectedMicLabel() {
        if (config.micName == null || config.micName.isBlank()) return "Default";
        String n = config.micName.trim();
        if (n.length() > 14) return n.substring(0, 13) + "…";
        return n;
    }

    public String fullMicName() {
        return (config.micName == null || config.micName.isBlank()) ? "System Default" : config.micName;
    }

    public String activeBaseUrl() {
        return activeBaseUrl;
    }

    public int chatLingerSeconds() {
        return config.chatLingerSeconds;
    }

    public void setChatLingerSeconds(int seconds) {
        int clamped = Math.max(10, Math.min(120, seconds));
        if (config.chatLingerSeconds == clamped) return;
        config.chatLingerSeconds = clamped;
        config.save(configPath);
    }

    public void setVoiceUrlOverride(String url) {
        config.voiceUrl = url == null ? "" : url.trim();
        config.save(configPath);
        if (joined) {
            Minecraft mc = Minecraft.getInstance();
            var data = mc.getCurrentServer();
            onJoinServer(data != null ? data.ip : "");
        }
    }

    private void discoverAndConnect(int gen, List<String> candidates) {
        if (gen != sessionGen.get()) return;
        String found = null;
        for (String base : candidates) {
            if (gen != sessionGen.get()) return;
            if (probeHealth(base)) {
                found = base;
                break;
            }
        }
        if (gen != sessionGen.get()) return;
        if (found == null) {
            serviceAvailable = false;
            state = "offline";
            return;
        }
        activeBaseUrl = found;
        serviceAvailable = true;
        activeToken = config.tokenFor(found);
        if (activeToken.isEmpty()) {
            createNewSession(gen);
        } else {
            connectSocket(gen);
        }
    }

    private boolean probeHealth(String baseUrl) {
        try {
            HttpRequest req = HttpRequest.newBuilder(URI.create(baseUrl + "/healthz"))
                .timeout(Duration.ofMillis(1500))
                .GET()
                .build();
            HttpResponse<Void> resp = http.send(req, HttpResponse.BodyHandlers.discarding());
            return resp.statusCode() == 200;
        } catch (Exception e) {
            return false;
        }
    }

    private void createNewSession(int gen) {
        if (gen != sessionGen.get()) return;
        try {
            HttpRequest req = HttpRequest.newBuilder(URI.create(activeBaseUrl + "/api/sessions"))
                .timeout(Duration.ofSeconds(4))
                .header("Origin", activeBaseUrl)
                .POST(HttpRequest.BodyPublishers.noBody())
                .build();
            HttpResponse<String> resp = http.send(req, HttpResponse.BodyHandlers.ofString());
            if (gen != sessionGen.get()) return;
            if (resp.statusCode() != 200) {
                state = "error";
                statusText = "Voice unavailable";
                scheduleReconnect(gen);
                return;
            }
            JsonObject doc = JsonParser.parseString(resp.body()).getAsJsonObject();
            activeToken = doc.has("token") ? doc.get("token").getAsString() : "";
            config.setToken(activeBaseUrl, activeToken, configPath);
            applyStateMessage(gen, doc);
            connectSocket(gen);
        } catch (Exception e) {
            if (gen != sessionGen.get()) return;
            state = "error";
            statusText = "Voice offline";
            scheduleReconnect(gen);
        }
    }

    private void connectSocket(int gen) {
        if (gen != sessionGen.get() || activeToken.isEmpty()) return;
        closeSocket();
        String wsUrl = VoiceVad.wsUrlFor(activeBaseUrl);
        http.newWebSocketBuilder()
            .connectTimeout(Duration.ofSeconds(4))
            .header("Origin", activeBaseUrl)
            .buildAsync(URI.create(wsUrl), new Listener(gen))
            .whenComplete((ws, err) -> {
                if (gen != sessionGen.get()) {
                    if (ws != null) try { ws.sendClose(WebSocket.NORMAL_CLOSURE, ""); } catch (Exception ignored) {}
                    return;
                }
                if (err != null || ws == null) {
                    statusText = "Reconnecting…";
                    scheduleReconnect(gen);
                    return;
                }
                socket = ws;
                retryMs = 1500;
                JsonObject auth = new JsonObject();
                auth.addProperty("type", "auth");
                auth.addProperty("token", activeToken);
                sendJson(auth.toString());
            });
    }

    private void scheduleReconnect(int gen) {
        if (gen != sessionGen.get() || !joined) return;
        int delay = retryMs;
        retryMs = Math.min(retryMs * 2, 20000);
        netExec.schedule(() -> {
            if (gen != sessionGen.get() || !joined) return;
            if (activeToken.isEmpty()) createNewSession(gen);
            else connectSocket(gen);
        }, delay, TimeUnit.MILLISECONDS);
    }

    private void closeSocket() {
        WebSocket old = socket;
        socket = null;
        if (old != null) {
            try { old.sendClose(WebSocket.NORMAL_CLOSURE, "bye"); } catch (Exception ignored) {}
        }
    }

    private boolean sendJson(String json) {
        WebSocket ws = socket;
        if (ws == null) return false;
        try {
            ws.sendText(json, true);
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    private boolean sendBinary(byte[] data) {
        WebSocket ws = socket;
        if (ws == null) return false;
        try {
            ws.sendBinary(ByteBuffer.wrap(data), true);
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    private void applyStateMessage(int gen, JsonObject msg) {
        if (gen != sessionGen.get()) return;
        String next = msg.has("state") ? msg.get("state").getAsString() : "expired";
        if (msg.has("epoch")) epoch = msg.get("epoch").getAsInt();
        state = next;
        transcribing = false;
        waitStartedMs = 0L;

        if ("waiting".equals(next)) {
            String code = msg.has("code") ? msg.get("code").getAsString() : "";
            String command = msg.has("command") ? msg.get("command").getAsString() : "";
            statusText = "Pairing…";
            if (!code.isEmpty() && !code.equals(lastAutoPairCode) && !command.isEmpty()) {
                lastAutoPairCode = code;
                pendingCommand.set(command);
            }
        } else if ("pairing".equals(next)) {
            botName = msg.has("bot") ? msg.get("bot").getAsString() : botName;
            statusText = "Pairing with " + botName + "…";
        } else if ("paired".equals(next)) {
            botName = msg.has("bot") ? msg.get("bot").getAsString() : "Wayfarer";
            statusText = "";
            if (!config.muted) startCapture();
        } else {
            // Session expired or ended: clear stale token and create a fresh one automatically.
            activeToken = "";
            lastAutoPairCode = "";
            config.setToken(activeBaseUrl, "", configPath);
            stopCapture();
            stopPlayback(false);
            closeSocket();
            statusText = "Re-pairing…";
            netExec.schedule(() -> createNewSession(gen), 1000, TimeUnit.MILLISECONDS);
        }
    }

    private void handleTextMessage(int gen, String raw) {
        if (gen != sessionGen.get()) return;
        JsonObject msg;
        try {
            msg = JsonParser.parseString(raw).getAsJsonObject();
        } catch (Exception e) {
            return;
        }
        String type = msg.has("type") ? msg.get("type").getAsString() : "";
        switch (type) {
            case "state" -> applyStateMessage(gen, msg);
            case "heard" -> {
                transcribing = false;
                String text = msg.has("text") ? msg.get("text").getAsString() : "";
                if (!text.isBlank()) {
                    waitStartedMs = System.currentTimeMillis();
                    waitingTargetName = botName.isEmpty() ? "Wayfarer" : botName;
                    statusText = "Waiting for " + waitingTargetName + "…";
                } else {
                    waitStartedMs = 0L;
                    waitingTargetName = "";
                    statusText = "";
                }
            }
            case "reply" -> {
                transcribing = false;
                waitStartedMs = 0L;
                waitingTargetName = "";
                if (msg.has("bot") && !msg.get("bot").isJsonNull()) {
                    String sp = msg.get("bot").getAsString();
                    if (!sp.isBlank()) activeSpeakerName = sp;
                }
                if (!playingAudio) statusText = "";
            }
            case "audio" -> {
                transcribing = false;
                waitStartedMs = 0L;
                waitingTargetName = "";
                incomingAudioEpoch = msg.has("epoch") ? msg.get("epoch").getAsInt() : -1;
                incomingAudioFormat = msg.has("format") ? msg.get("format").getAsString() : "wav";
                incomingAudioRate = msg.has("sampleRate") && !msg.get("sampleRate").isJsonNull()
                    ? msg.get("sampleRate").getAsInt() : 24000;
                incomingAudioSpeaker = msg.has("speaker") && !msg.get("speaker").isJsonNull()
                    ? msg.get("speaker").getAsString() : "";
                if (!incomingAudioSpeaker.isBlank()) activeSpeakerName = incomingAudioSpeaker;
                else if (!botName.isBlank()) activeSpeakerName = botName;
            }
            case "status" -> {
                String st = msg.has("status") ? msg.get("status").getAsString() : "";
                if ("transcribing".equals(st)) {
                    transcribing = true;
                    statusText = "Transcribing…";
                } else if (st.toLowerCase(java.util.Locale.ROOT).startsWith("waiting for ")) {
                    transcribing = false;
                    if (waitStartedMs == 0L) waitStartedMs = System.currentTimeMillis();
                    String who = st.substring("Waiting for ".length()).replace("…", "").replace("...", "").trim();
                    if (!who.isEmpty()) waitingTargetName = who;
                    statusText = st;
                } else {
                    transcribing = false;
                    statusText = st;
                }
            }
            case "error" -> {
                transcribing = false;
                waitStartedMs = 0L;
                statusText = msg.has("error") ? msg.get("error").getAsString() : "Voice error";
            }
            default -> {}
        }
    }

    private void handleBinaryMessage(int gen, byte[] data) {
        if (gen != sessionGen.get()) return;
        int forEpoch = incomingAudioEpoch;
        String fmt = incomingAudioFormat;
        int rate = incomingAudioRate;
        incomingAudioEpoch = -1;
        if (forEpoch < epoch || !isPaired()) return;
        if (forEpoch > epoch) epoch = forEpoch;
        int playGen = playbackGen.get();
        queuedPlayChunks.incrementAndGet();
        playingAudio = true;
        playExec.execute(() -> playAudioChunk(playGen, forEpoch, fmt, rate, data));
    }

    private void interruptPlayback() {
        epoch += 1;
        stopPlayback(false);
    }

    private void stopPlayback(boolean closeLine) {
        playbackGen.incrementAndGet();
        queuedPlayChunks.set(0);
        playingAudio = false;
        Minecraft mc = Minecraft.getInstance();
        if (mc != null) {
            mc.execute(() -> stopOpenAlOnRenderThread(closeLine));
        }
    }

    private void stopOpenAlOnRenderThread(boolean deleteSource) {
        long ctx = ALC10.alcGetCurrentContext();
        if (ctx == 0L || ctx != alContextHandle || alSource == 0 || !AL10.alIsSource(alSource)) {
            if (deleteSource) {
                alSource = 0;
                alContextHandle = 0L;
            }
            return;
        }
        AL10.alSourceStop(alSource);
        int queued = AL10.alGetSourcei(alSource, AL10.AL_BUFFERS_QUEUED);
        while (queued-- > 0) {
            int buf = AL10.alSourceUnqueueBuffers(alSource);
            if (buf != 0) AL10.alDeleteBuffers(buf);
        }
        if (deleteSource) {
            AL10.alDeleteSources(alSource);
            alSource = 0;
            alContextHandle = 0L;
        }
    }

    private void pollOpenAlPlayback() {
        long ctx = ALC10.alcGetCurrentContext();
        if (ctx == 0L || ctx != alContextHandle || alSource == 0 || !AL10.alIsSource(alSource)) {
            if (queuedPlayChunks.get() == 0) {
                playingAudio = false;
            }
            return;
        }
        int processed = AL10.alGetSourcei(alSource, AL10.AL_BUFFERS_PROCESSED);
        while (processed-- > 0) {
            int buf = AL10.alSourceUnqueueBuffers(alSource);
            if (buf != 0) AL10.alDeleteBuffers(buf);
        }
        int alState = AL10.alGetSourcei(alSource, AL10.AL_SOURCE_STATE);
        int queued = AL10.alGetSourcei(alSource, AL10.AL_BUFFERS_QUEUED);
        if (alState != AL10.AL_PLAYING && queued > 0) {
            AL10.alSourcePlay(alSource);
            alState = AL10.AL_PLAYING;
        }
        boolean active = (alState == AL10.AL_PLAYING) || queued > 0 || queuedPlayChunks.get() > 0;
        playingAudio = active;
        if (!active && waitStartedMs == 0L && !transcribing && !vad.inTurn()) {
            statusText = "";
        }
    }

    private void queueOpenAlOnRenderThread(int expectedPlayGen, int forEpoch, byte[] pcmBytes, int rate, int channels) {
        try {
            if (expectedPlayGen != playbackGen.get() || forEpoch < epoch || !isPaired()) return;
            long ctx = ALC10.alcGetCurrentContext();
            if (ctx == 0L) return;
            if (ctx != alContextHandle || alSource == 0 || !AL10.alIsSource(alSource)) {
                alSource = AL10.alGenSources();
                AL10.alSourcei(alSource, AL10.AL_SOURCE_RELATIVE, AL10.AL_TRUE);
                AL10.alSource3f(alSource, AL10.AL_POSITION, 0.0f, 0.0f, 0.0f);
                AL10.alSource3f(alSource, AL10.AL_VELOCITY, 0.0f, 0.0f, 0.0f);
                AL10.alSourcef(alSource, AL10.AL_GAIN, 1.0f);
                AL10.alSourcef(alSource, AL10.AL_ROLLOFF_FACTOR, 0.0f);
                alContextHandle = ctx;
            }
            // Reclaim any finished buffers before appending the next PCM chunk.
            int processed = AL10.alGetSourcei(alSource, AL10.AL_BUFFERS_PROCESSED);
            while (processed-- > 0) {
                int doneBuf = AL10.alSourceUnqueueBuffers(alSource);
                if (doneBuf != 0) AL10.alDeleteBuffers(doneBuf);
            }

            int frameBytes = Math.max(2, channels * 2);
            int usableLen = pcmBytes.length - (pcmBytes.length % frameBytes);
            if (usableLen <= 0) return;

            int alFmt = (channels == 2) ? AL10.AL_FORMAT_STEREO16 : AL10.AL_FORMAT_MONO16;
            ByteBuffer direct = MemoryUtil.memAlloc(usableLen);
            try {
                direct.put(pcmBytes, 0, usableLen).flip();
                int buf = AL10.alGenBuffers();
                AL10.alBufferData(buf, alFmt, direct, rate);
                AL10.alSourceQueueBuffers(alSource, buf);
            } finally {
                MemoryUtil.memFree(direct);
            }
            playingAudio = true;
            statusText = (botName.isEmpty() ? "Wayfarer" : botName) + " speaking";
            if (AL10.alGetSourcei(alSource, AL10.AL_SOURCE_STATE) != AL10.AL_PLAYING) {
                AL10.alSourcePlay(alSource);
            }
        } catch (Throwable t) {
            com.mojang.logging.LogUtils.getLogger().warn("wayfolk: OpenAL voice playback failed", t);
        } finally {
            queuedPlayChunks.updateAndGet(v -> Math.max(0, v - 1));
        }
    }

    private void playAudioChunk(int expectedPlayGen, int forEpoch, String format, int sampleRate, byte[] data) {
        boolean handedOff = false;
        try {
            if (expectedPlayGen != playbackGen.get() || forEpoch < epoch || !isPaired()) return;
            byte[] pcmBytes;
            int rate;
            int channels;
            if ("pcm".equalsIgnoreCase(format)) {
                pcmBytes = data;
                rate = sampleRate > 0 ? sampleRate : 24000;
                channels = 1;
            } else {
                try (AudioInputStream ais = AudioSystem.getAudioInputStream(new ByteArrayInputStream(data))) {
                    AudioFormat src = ais.getFormat();
                    int ch = Math.max(1, src.getChannels());
                    AudioFormat decodedFmt = new AudioFormat(
                        AudioFormat.Encoding.PCM_SIGNED,
                        src.getSampleRate(),
                        16,
                        ch,
                        ch * 2,
                        src.getSampleRate(),
                        false
                    );
                    try (AudioInputStream decoded = AudioSystem.getAudioInputStream(decodedFmt, ais)) {
                        pcmBytes = decoded.readAllBytes();
                        rate = Math.round(decodedFmt.getSampleRate());
                        channels = ch;
                    }
                }
            }
            if (pcmBytes.length == 0 || expectedPlayGen != playbackGen.get() || forEpoch < epoch) return;

            Minecraft mc = Minecraft.getInstance();
            if (mc != null) {
                final byte[] outPcm = pcmBytes;
                final int outRate = rate;
                final int outCh = channels;
                handedOff = true;
                mc.execute(() -> queueOpenAlOnRenderThread(expectedPlayGen, forEpoch, outPcm, outRate, outCh));
            }
        } catch (Exception ignored) {
        } finally {
            if (!handedOff) {
                queuedPlayChunks.updateAndGet(v -> Math.max(0, v - 1));
            }
        }
    }

    private synchronized void startCapture() {
        if (captureRunning || config.muted || !isPaired()) return;
        vad.reset();
        captureRunning = true;
        int gen = sessionGen.get();
        Thread t = new Thread(() -> captureLoop(gen), "Wayfolk-Voice-Mic");
        t.setDaemon(true);
        captureThread = t;
        t.start();
    }

    private synchronized void stopCapture() {
        captureRunning = false;
        micOpen = false;
        micLevel = 0.0f;
        vad.reset();
        captureThread = null;
    }

    private TargetDataLine openMicLine() throws Exception {
        String wanted = config.micName;
        if (wanted != null && !wanted.isBlank()) {
            DataLine.Info targetInfo = new DataLine.Info(TargetDataLine.class, CAPTURE_FORMAT);
            for (Mixer.Info info : AudioSystem.getMixerInfo()) {
                if (wanted.equals(info.getName())) {
                    Mixer mixer = AudioSystem.getMixer(info);
                    if (mixer.isLineSupported(targetInfo)) {
                        TargetDataLine line = (TargetDataLine) mixer.getLine(targetInfo);
                        line.open(CAPTURE_FORMAT, FRAME_BYTES * 8);
                        return line;
                    }
                }
            }
        }
        TargetDataLine line = AudioSystem.getTargetDataLine(CAPTURE_FORMAT);
        line.open(CAPTURE_FORMAT, FRAME_BYTES * 8);
        return line;
    }

    private void captureLoop(int gen) {
        try (TargetDataLine line = openMicLine()) {
            line.start();
            micOpen = true;
            byte[] buf = new byte[FRAME_BYTES];
            while (captureRunning && gen == sessionGen.get() && isPaired() && !config.muted) {
                int read = 0;
                while (read < FRAME_BYTES && captureRunning) {
                    int n = line.read(buf, read, FRAME_BYTES - read);
                    if (n <= 0) break;
                    read += n;
                }
                if (read < FRAME_BYTES || !captureRunning) continue;
                byte[] frame = new byte[FRAME_BYTES];
                System.arraycopy(buf, 0, frame, 0, FRAME_BYTES);

                VoiceVad.StepResult step = vad.step(frame, playingAudio);
                micLevel = (float) step.meterLevel();
                switch (step.action()) {
                    case START -> {
                        interruptPlayback();
                        sendJson("{\"type\":\"start\"}");
                        for (byte[] pre : step.preRoll()) sendBinary(pre);
                        statusText = "Hearing you…";
                    }
                    case AUDIO -> sendBinary(frame);
                    case COMMIT -> {
                        sendBinary(frame);
                        sendJson("{\"type\":\"commit\",\"held_ms\":" + step.heldMs() + "}");
                    }
                    case NONE -> {}
                }
            }
            line.stop();
        } catch (Exception e) {
            if (gen == sessionGen.get() && captureRunning) {
                statusText = "Mic unavailable";
            }
        } finally {
            micOpen = false;
            micLevel = 0.0f;
            captureRunning = false;
        }
    }

    private final class Listener implements WebSocket.Listener {
        private final int gen;
        private final StringBuilder textBuf = new StringBuilder();
        private final ByteArrayOutputStream binBuf = new ByteArrayOutputStream();

        Listener(int gen) { this.gen = gen; }

        @Override public void onOpen(WebSocket webSocket) {
            webSocket.request(1);
        }

        @Override public CompletionStage<?> onText(WebSocket webSocket, CharSequence data, boolean last) {
            textBuf.append(data);
            if (last) {
                String msg = textBuf.toString();
                textBuf.setLength(0);
                handleTextMessage(gen, msg);
            }
            webSocket.request(1);
            return null;
        }

        @Override public CompletionStage<?> onBinary(WebSocket webSocket, ByteBuffer data, boolean last) {
            byte[] chunk = new byte[data.remaining()];
            data.get(chunk);
            binBuf.write(chunk, 0, chunk.length);
            if (last) {
                byte[] full = binBuf.toByteArray();
                binBuf.reset();
                handleBinaryMessage(gen, full);
            }
            webSocket.request(1);
            return null;
        }

        @Override public CompletionStage<?> onClose(WebSocket webSocket, int statusCode, String reason) {
            if (gen == sessionGen.get() && socket == webSocket) {
                socket = null;
                stopCapture();
                statusText = "Reconnecting…";
                scheduleReconnect(gen);
            }
            return null;
        }

        @Override public void onError(WebSocket webSocket, Throwable error) {
            if (gen == sessionGen.get() && socket == webSocket) {
                socket = null;
                stopCapture();
                statusText = "Reconnecting…";
                scheduleReconnect(gen);
            }
        }
    }
}
