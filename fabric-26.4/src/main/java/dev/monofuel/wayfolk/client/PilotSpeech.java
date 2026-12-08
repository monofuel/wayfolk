package dev.monofuel.wayfolk.client;

import dev.monofuel.wayfolk.Voice;
import dev.monofuel.wayfolk.voicenim.WayfolkVoice;
import java.io.ByteArrayOutputStream;
import java.util.Base64;
import java.util.concurrent.*;
import javax.sound.sampled.*;
import net.minecraft.client.Minecraft;

/** Explicit push-to-talk only. Recognition fills a reviewable draft. */
final class PilotSpeech {
    static final PilotSpeech INSTANCE=new PilotSpeech();
    private final ExecutorService worker=Executors.newSingleThreadExecutor(r->{var t=new Thread(r,"Wayfolk Autopilot speech"); t.setDaemon(true); return t;});
    private volatile boolean recording,busy;
    private volatile String status="Hold V to dictate a goal, or type one below.";
    private volatile TargetDataLine line;
    boolean recording() { return recording; }
    boolean busy() { return busy; }
    String status() { return status; }
    synchronized void start() {
        if(busy || recording) return;
        recording=true; busy=true; status="Listening… release V or press Stop recording.";
        Autopilot.INSTANCE.pause("Listening to a new goal. You have control.");
        String context=Autopilot.INSTANCE.context();
        long epoch=Autopilot.INSTANCE.control.epoch();
        worker.execute(()->{
            try {
                var format=new AudioFormat(16000,16,1,true,false);
                try(var capture=AudioSystem.getTargetDataLine(format)) {
                    line=capture; capture.open(format); capture.start();
                    var bytes=new ByteArrayOutputStream(); byte[] chunk=new byte[1600];
                    while(recording && bytes.size()<960000) {
                        int n=capture.read(chunk,0,Math.min(chunk.length,960000-bytes.size()));
                        if(n>0) bytes.write(chunk,0,n);
                    }
                    capture.stop(); line=null; recording=false;
                    if(bytes.size()<8000) { status="That recording was too short. Hold V to try again."; return; }
                    status="Recognizing speech… you still have control.";
                    Voice.ensureLoaded();
                    String transcript=WayfolkVoice.transcribeAudio(Base64.getEncoder().encodeToString(bytes.toByteArray()));
                    if(transcript.isBlank()) { status="No speech was recognized. Your current task is unchanged."; return; }
                    Minecraft.getInstance().execute(()->{
                        if(Minecraft.getInstance().player==null || !context.equals(Autopilot.INSTANCE.context()) || epoch!=Autopilot.INSTANCE.control.epoch()) {
                            status="Control or world changed; the old voice draft was discarded."; return;
                        }
                        status="Voice draft ready. Review it before handing over control.";
                        Autopilot.INSTANCE.transcript(transcript);
                    });
                }
            } catch(Exception|LinkageError e) { status="Microphone or speech service unavailable. You can still type your goal."; }
            finally { line=null; recording=false; busy=false; }
        });
    }
    void stop() {
        recording=false;
        // Reading uses 50 ms chunks, so the capture closes on its own thread.
        // Never interrupt or close the system's unrelated audio lines.
    }
}
