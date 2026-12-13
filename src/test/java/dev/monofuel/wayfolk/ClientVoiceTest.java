package dev.monofuel.wayfolk;

import dev.monofuel.wayfolk.client.VoiceClientConfig;
import dev.monofuel.wayfolk.client.VoiceVad;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;

/** Unit tests for client-native VR voice VAD, URL derivation, and config persistence. */
public final class ClientVoiceTest {
    private static void check(boolean ok, String why) {
        if (!ok) throw new AssertionError(why);
    }

    private static byte[] constantFrame(int samples, short amp) {
        byte[] pcm = new byte[samples * 2];
        for (int i = 0; i < samples; i++) {
            pcm[i * 2] = (byte) (amp & 0xff);
            pcm[i * 2 + 1] = (byte) ((amp >> 8) & 0xff);
        }
        return pcm;
    }

    public static void main(String[] args) throws Exception {
        // 1. Tuned VAD constants (1500 ms silence commit avoids mid-sentence cutoffs in VR).
        check(VoiceVad.TARGET_RATE == 16000, "target rate");
        check(VoiceVad.SILENCE_COMMIT_MS == 1500, "silence commit ms");
        check(VoiceVad.MAX_TURN_MS == 28000, "max turn ms");
        check(VoiceVad.PRE_ROLL_FRAMES == 8, "pre-roll frames");

        VoiceVad vad = new VoiceVad();
        byte[] quiet = constantFrame(640, (short) 40);    // 40 ms quiet room (~0.0012 RMS)
        byte[] speech = constantFrame(640, (short) 3000); // 40 ms clear speech (~0.091 RMS)

        // Pre-roll frames stay NONE while quiet.
        for (int i = 0; i < 10; i++) {
            var r = vad.step(quiet, false);
            check(r.action() == VoiceVad.Action.NONE, "quiet frame must not start turn");
            check(!vad.inTurn(), "not in turn during quiet");
        }

        // First loud frame does not trigger yet (requires 2 consecutive frames).
        var r1 = vad.step(speech, false);
        check(r1.action() == VoiceVad.Action.NONE, "single loud frame must not trigger");
        // Second loud frame triggers START with full 8-frame pre-roll burst.
        var r2 = vad.step(speech, false);
        check(r2.action() == VoiceVad.Action.START, "second loud frame must start turn");
        check(vad.inTurn(), "inTurn after START");
        check(r2.preRoll().size() == VoiceVad.PRE_ROLL_FRAMES, "pre-roll size=" + r2.preRoll().size());
        check(r2.meterLevel() > 0.5, "speech meter level should be bright");

        // Ongoing speech emits AUDIO.
        var r3 = vad.step(speech, false);
        check(r3.action() == VoiceVad.Action.AUDIO, "ongoing speech emits AUDIO");

        // Quiet frames hold for 1500 ms (38 x 40 ms = 1520 ms) before emitting COMMIT.
        VoiceVad.StepResult committed = null;
        for (int i = 0; i < 45; i++) {
            var r = vad.step(quiet, false);
            if (r.action() == VoiceVad.Action.COMMIT) {
                committed = r;
                break;
            }
            check(r.action() == VoiceVad.Action.AUDIO, "mid-pause emits AUDIO");
        }
        check(committed != null, "expected COMMIT after 1500 ms silence");
        check(committed.heldMs() >= VoiceVad.SILENCE_COMMIT_MS, "heldMs=" + committed.heldMs());
        check(!vad.inTurn(), "turn closed after COMMIT");

        // Playback barge-in requires 2.5x higher amplitude than idle listening.
        vad.reset();
        byte[] softEcho = constantFrame(640, (short) 1600); // ~0.049 RMS (> 0.03 idle, < 0.075 playback)
        check(vad.step(softEcho, true).action() == VoiceVad.Action.NONE, "echo frame 1 ignored during playback");
        check(vad.step(softEcho, true).action() == VoiceVad.Action.NONE, "echo frame 2 ignored during playback");

        // 2. URL derivation & WebSocket conversion.
        List<String> tsUrls = VoiceVad.deriveCandidates("high-steel.tail0f4a29.ts.net:25565", null, "");
        check(tsUrls.get(0).equals("https://high-steel.tail0f4a29.ts.net:25597"), "tailscale https first: " + tsUrls);
        check(tsUrls.contains("http://high-steel.tail0f4a29.ts.net:25597"), "http fallback");
        check(VoiceVad.wsUrlFor(tsUrls.get(0)).equals("wss://high-steel.tail0f4a29.ts.net:25597/ws"), "wss url");

        List<String> localUrls = VoiceVad.deriveCandidates("127.0.0.1:25565", "", "");
        check(localUrls.get(0).equals("http://127.0.0.1:25597"), "loopback url: " + localUrls);
        check(VoiceVad.wsUrlFor(localUrls.get(0)).equals("ws://127.0.0.1:25597/ws"), "ws url");

        List<String> envOverride = VoiceVad.deriveCandidates("127.0.0.1", "https://custom.example:9999/", "");
        check(envOverride.get(0).equals("https://custom.example:9999"), "env override strips slash");

        // 3. Config persistence round-trip.
        Path tmp = Files.createTempDirectory("wayfolk-client-voice-").resolve("client-voice.json");
        VoiceClientConfig cfg = new VoiceClientConfig();
        cfg.muted = true;
        cfg.micName = "Oculus Virtual Audio Device";
        cfg.setToken("https://high-steel.tail0f4a29.ts.net:25597", "tok_abc123", tmp);

        VoiceClientConfig reloaded = VoiceClientConfig.load(tmp);
        check(reloaded.muted, "muted persisted");
        check(reloaded.micName.equals("Oculus Virtual Audio Device"), "mic name persisted");
        check(reloaded.tokenFor("https://high-steel.tail0f4a29.ts.net:25597").equals("tok_abc123"), "token persisted");

        System.out.println("PASS client VR voice VAD, URL derivation, and config persistence");
    }
}
