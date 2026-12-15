package dev.monofuel.wayfolk;

import com.google.gson.JsonObject;

/** Standalone tests for RachaBridge wake-phrase parsing, sticky follow-up, and watcher presence. */
public final class RachaBridgeTest {
    private static void check(boolean cond, String msg) {
        if (!cond) throw new AssertionError(msg);
    }

    public static void main(String[] args) throws Exception {
        // Positive wake variants (including observed LFM3 STT spellings & conversational lead-ins).
        check("fix the farm".equals(RachaBridge.extractPrompt("Hey Racha, fix the farm")), "standard hey racha");
        check("check the vault".equals(RachaBridge.extractPrompt("okay azem check the vault")), "backup wake word");
        check("why is the bot stuck?".equals(RachaBridge.extractPrompt("Hey Rocha, why is the bot stuck?")), "rocha variant");
        check("can you hear me?".equals(RachaBridge.extractPrompt("Hey Rodger, can you hear me?")), "rodger variant");
        check("fix voice".equals(RachaBridge.extractPrompt("Hey Roger fix voice")), "roger variant");
        check("the voice is still lagging".equals(RachaBridge.extractPrompt("Hey Ratch, the voice is still lagging")), "ratch variant");
        check("not hearing the bot".equals(RachaBridge.extractPrompt("Hey Ratcha, not hearing the bot")), "ratcha variant");
        check("why is it lagging".equals(RachaBridge.extractPrompt("Hey Racho, why is it lagging")), "racho variant");
        check("help me".equals(RachaBridge.extractPrompt("Hey Rocher, help me")), "phonetic rocher variant");
        check("can you hear me?".equals(RachaBridge.extractPrompt("Hey Robcho, can you hear me?")), "robcho variant");
        check("fix voice".equals(RachaBridge.extractPrompt("Hey Recha, fix voice")), "recha variant");
        check("the items are glitching".equals(RachaBridge.extractPrompt("Also, Racha, the items are glitching")), "also racha lead-in");
        check("hey".equals(RachaBridge.extractPrompt("Hey Racha.")), "bare wake phrase");
        check("how many diamonds?".equals(RachaBridge.extractPrompt("Racha: how many diamonds?")), "direct colon prefix");

        // Negative cases: ordinary Minecraft speech must never false-trigger Racha.
        check(RachaBridge.extractPrompt("Hey Wayfarer, how many diamonds?") == null, "bot chat must not match");
        check(RachaBridge.extractPrompt("I found a chicken") == null, "normal speech must not match");
        check(RachaBridge.extractPrompt("Hey rock, let's mine") == null, "rock must not match");
        check(RachaBridge.extractPrompt("Oh right, grab some coal") == null, "right must not match");
        check(RachaBridge.extractPrompt("Hey reach over there") == null, "reach must not match");
        check(RachaBridge.extractPrompt("Okay road looks good") == null, "road must not match");

        // Bare wake & filler-only wake open the 12s sticky follow-up window.
        RachaBridge.resetForTest();
        check("hey".equals(RachaBridge.extractPromptForPlayer("uuid-1", "Hey Roger.")), "bare wake opens follow-up window");
        check("to pillar up".equals(RachaBridge.extractPromptForPlayer("uuid-1", "to pillar up")), "follow-up routes to Racha");
        check(RachaBridge.extractPromptForPlayer("uuid-1", "hi wayfarer") == null, "window closes after follow-up");

        check("so...".equals(RachaBridge.extractPromptForPlayer("uuid-1", "Hey Roger, so...")), "filler-only wake opens window");
        check("the UI is glitching".equals(RachaBridge.extractPromptForPlayer("uuid-1", "the UI is glitching")), "filler follow-up routes to Racha");

        // Watcher presence tracking & long-poll wakeup.
        RachaBridge.resetForTest();
        check(!RachaBridge.isWatcherConnected(), "watcher should start disconnected");
        RachaBridge.Message m1 = RachaBridge.enqueue("uuid-1", "monofuel", "Wayfarer", "test prompt", "Hey Racha, test prompt");
        check(m1.id() == 1, "first id should be 1");
        JsonObject box = RachaBridge.inbox(0);
        check(box.get("lastId").getAsLong() == 1, "lastId should be 1");
        check(!box.get("watcherConnected").getAsBoolean(), "inbox alone must not fake watcher");
        check(box.getAsJsonArray("messages").size() == 1, "one queued message");

        Thread producer = new Thread(() -> {
            try { Thread.sleep(80); } catch (InterruptedException ignored) {}
            check(RachaBridge.isWatcherConnected(), "watcher must be connected during waitForNext");
            RachaBridge.enqueue("uuid-1", "monofuel", "Wayfarer", "second prompt", "Hey Racha second prompt");
        });
        producer.start();
        JsonObject waited = RachaBridge.waitForNext(1, 5);
        producer.join();
        check(waited.get("lastId").getAsLong() == 2, "waitForNext should wake with id 2");
        check(waited.get("watcherConnected").getAsBoolean(), "waitForNext reports watcherConnected");
        check(waited.getAsJsonArray("messages").size() == 1, "waitForNext should return only newer message");

        // Player allowlist checks (lock Hey Racha to specific UUID/name on shared servers).
        check(RachaBridge.isAllowedPlayer(null, "42608fe9-04b1-4a05-a918-dcf0f792ae1a", "monofuel"), "unset allowlist permits owner");
        check(RachaBridge.isAllowedPlayer("42608fe9-04b1-4a05-a918-dcf0f792ae1a", "42608fe9-04b1-4a05-a918-dcf0f792ae1a", "monofuel"), "exact UUID matches");
        check(!RachaBridge.isAllowedPlayer("42608fe9-04b1-4a05-a918-dcf0f792ae1a", "11111111-2222-3333-4444-555555555555", "coworker"), "other player rejected");
        check(RachaBridge.isAllowedPlayer("monofuel", "11111111-2222-3333-4444-555555555555", "Monofuel"), "case-insensitive name matches");
        check(!RachaBridge.isAllowedPlayer("none", "42608fe9-04b1-4a05-a918-dcf0f792ae1a", "monofuel"), "none disables bridge");

        System.out.println("PASS RachaBridgeTest");
    }
}
