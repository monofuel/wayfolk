package dev.monofuel.wayfolk.client;

/** Explicit local handover. Delayed work cannot acquire control on its own. */
public final class PilotControl {
    private boolean controlling;
    private long epoch;

    public boolean controlling() { return controlling; }
    public long epoch() { return epoch; }
    public void handOver() { epoch++; controlling = true; }
    public void takeOver() { epoch++; controlling = false; }
    public boolean accepts(long capturedEpoch) { return controlling && epoch == capturedEpoch; }
}
