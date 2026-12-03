package dev.monofuel.wayfolk.test;

import java.util.UUID;
import net.minecraft.gametest.framework.GameTestHelper;

/** Observes one private Stay in an isolated test. The installed callbacks still handle every input. */
final class CompanionStopTrace {
    private static final int OBSERVATION_TICKS = 300;
    private long terminalAt = -1;
    private boolean observedStay;

    static CompanionStopTrace install(GameTestHelper helper, String bot, UUID owner) {
        String installed = WayfolkTests.lua(bot, """
            local owner = '%s'
            local originalChat, originalDecision = assert(on_chat), assert(on_decision)
            local stopKey, decisionDepth, recordedStay = nil, 0, false
            local function trace(fields)
              log('Stop trace: ' .. fields .. ' policyTick=' .. tick)
            end
            function on_chat(sender, name, text, messageKey, recipient, actor)
              local watched = text == 'Stay.' and actor == owner and recipient == owner
              originalChat(sender, name, text, messageKey, recipient, actor)
              if not watched then return end
              for _, chat in ipairs(memory.get('pending_chats') or {}) do
                if chat.messageKey == messageKey and chat.actor == actor and chat.recipient == recipient then
                  stopKey = chat.key
                  break
                end
              end
              trace('event=policy_received enqueued=' .. tostring(stopKey ~= nil))
            end
            function on_decision(key, choice, details)
              local routeKey = stopKey and stopKey:gsub('^intent:', 'chat_route:')
              local watched = stopKey ~= nil and (key == stopKey or key == routeKey)
              if watched then
                local action = type(choice) == 'string' and #choice <= 48 and choice:match('^[a-z_]+$') and choice or 'none'
                trace('event=decision stage=' .. (key == routeKey and 'route' or 'action')
                  .. ' source=' .. (decisionDepth == 0 and 'callback' or 'derived') .. ' choice=' .. action)
              end
              local before = memory.get('mode')
              decisionDepth = decisionDepth + 1
              originalDecision(key, choice, details)
              decisionDepth = decisionDepth - 1
              if watched and not recordedStay and before ~= 'stay' and memory.get('mode') == 'stay' then
                recordedStay = true
                trace('event=stay_applied')
              end
            end
            return true
            """.formatted(owner));
        helper.assertTrue("true".equals(installed), "could not install the passive Stay observer");
        return new CompanionStopTrace();
    }

    void commandAccepted(GameTestHelper helper, int remainingLogs) {
        event(helper, "event=command_accepted logs=" + remainingLogs + " delivered=0");
    }

    void observeMode(GameTestHelper helper, boolean staying) {
        if (staying && !observedStay) {
            observedStay = true;
            event(helper, "event=stay_observed");
        }
    }

    void stopVerified(GameTestHelper helper, String requestStatus, int remainingLogs) {
        event(helper, "event=stop_verified status=" + requestStatus + " logs=" + remainingLogs + " delivered=0");
    }

    boolean completedDespiteStop(GameTestHelper helper, boolean done, int stored, int carried, int deadline) {
        if (terminalAt < 0) {
            if (!done) return false;
            terminalAt = helper.getTick();
            event(helper, "event=request_done delivered=" + stored + " carried=" + carried
                + " stay=" + observedStay);
        }
        // The outcome has already failed. Leave the actor untouched briefly to
        // observe whether the existing decision arrives after delivery.
        if (observedStay || helper.getTick() >= Math.min(terminalAt + OBSERVATION_TICKS, deadline - 1L)) {
            event(helper, "event=observation_end stay=" + observedStay);
            helper.fail("the original craft completed despite the stop");
        }
        return true;
    }

    private static void event(GameTestHelper helper, String fields) {
        System.out.println("Stop trace: " + fields + " serverTick=" + helper.getLevel().getServer().getTickCount()
            + " testTick=" + helper.getTick());
    }
}
