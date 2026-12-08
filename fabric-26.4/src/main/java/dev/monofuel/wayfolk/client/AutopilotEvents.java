package dev.monofuel.wayfolk.client;

import com.mojang.blaze3d.platform.InputConstants;
import net.fabricmc.api.ClientModInitializer;
import net.fabricmc.fabric.api.client.command.v2.ClientCommandRegistrationCallback;
import net.fabricmc.fabric.api.client.command.v2.ClientCommands;
import net.fabricmc.fabric.api.client.event.lifecycle.v1.ClientLifecycleEvents;
import net.fabricmc.fabric.api.client.event.lifecycle.v1.ClientTickEvents;
import net.fabricmc.fabric.api.client.keymapping.v1.KeyMappingHelper;
import net.fabricmc.fabric.api.client.networking.v1.ClientPlayConnectionEvents;
import net.fabricmc.fabric.api.client.rendering.v1.hud.HudElementRegistry;
import net.minecraft.client.KeyMapping;
import net.minecraft.client.Minecraft;
import net.minecraft.client.gui.GuiGraphicsExtractor;
import net.minecraft.client.input.KeyEvent;
import net.minecraft.resources.Identifier;

/** Client entrypoint only: dedicated servers never load client GUI or input code. */
public final class AutopilotEvents implements ClientModInitializer {
    private static final KeyMapping.Category CATEGORY =
        KeyMapping.Category.register(Identifier.fromNamespaceAndPath("wayfolk", "autopilot"));

    static KeyMapping MONITOR;
    static KeyMapping TAKEOVER;
    static KeyMapping TALK;

    @Override
    public void onInitializeClient() {
        MONITOR = KeyMappingHelper.registerKeyMapping(new KeyMapping(
            "key.wayfolk.autopilot", InputConstants.Type.KEYBOARD, InputConstants.KEY_G, CATEGORY));
        TAKEOVER = KeyMappingHelper.registerKeyMapping(new KeyMapping(
            "key.wayfolk.takeover", InputConstants.Type.KEYBOARD, InputConstants.KEY_F8, CATEGORY));
        TALK = KeyMappingHelper.registerKeyMapping(new KeyMapping(
            "key.wayfolk.talk", InputConstants.Type.KEYBOARD, InputConstants.KEY_V, CATEGORY));

        ClientCommandRegistrationCallback.EVENT.register((dispatcher, registryAccess) ->
            dispatcher.register(ClientCommands.literal("autopilot").executes(ctx -> {
                Autopilot.INSTANCE.open();
                return 1;
            })));

        ClientTickEvents.START_CLIENT_TICK.register(client -> Autopilot.INSTANCE.beforeTick());
        ClientTickEvents.END_CLIENT_TICK.register(client -> {
            var p = Autopilot.INSTANCE;
            while (TAKEOVER.consumeClick()) p.takeControl();
            if (client.player != null) {
                while (MONITOR.consumeClick()) p.open();
            }
            try {
                p.tick();
            } catch (RuntimeException | LinkageError error) {
                p.failSafely(error);
            }
        });

        ClientPlayConnectionEvents.DISCONNECT.register((handler, client) -> client.execute(() -> {
            PilotSpeech.INSTANCE.stop();
            Autopilot.INSTANCE.disconnected();
        }));
        ClientLifecycleEvents.CLIENT_STOPPING.register(client -> {
            PilotSpeech.INSTANCE.stop();
            Autopilot.INSTANCE.disconnected();
        });

        HudElementRegistry.addLast(Identifier.fromNamespaceAndPath("wayfolk", "autopilot_hud"),
            AutopilotEvents::extractHud);
    }

    public static void onKeyPress(int action, KeyEvent event) {
        var mc = Minecraft.getInstance();
        if (mc.player == null || TAKEOVER == null || TALK == null) return;
        if (TAKEOVER.matches(event) && action == InputConstants.PRESS) {
            Autopilot.INSTANCE.takeControl();
            return;
        }
        if (mc.gui.screen() != null) return;
        if (TALK.matches(event)) {
            if (action == InputConstants.PRESS) PilotSpeech.INSTANCE.start();
            if (action == InputConstants.RELEASE) PilotSpeech.INSTANCE.stop();
        }
    }

    private static void extractHud(GuiGraphicsExtractor g) {
        var mc = Minecraft.getInstance();
        var p = Autopilot.INSTANCE;
        if (mc.player == null || mc.gui.screen() != null || !p.ready()) return;
        int w = Math.min(310, mc.getWindow().getGuiScaledWidth() - 16);
        g.fill(8, 8, 8 + w, 52, 0xd0142631);
        g.fill(8, 8, 10, 52, p.control.controlling() ? 0xff66dfc2 : 0xff8fa5b7);
        g.text(mc.font,
            p.control.controlling()
                ? "AUTOPILOT · " + p.phase().toUpperCase(java.util.Locale.ROOT)
                : "YOU HAVE CONTROL · " + MONITOR.getTranslatedKeyMessage().getString() + " monitor",
            17, 15, 0xffe3fff7, false);
        g.text(mc.font, mc.font.plainSubstrByWidth(p.detail(), w - 18), 17, 30, 0xffbdcedc, false);
        if (p.control.controlling()) {
            g.text(mc.font, TAKEOVER.getTranslatedKeyMessage().getString() + " take control", 17, 43, 0xff66dfc2, false);
        }
    }
}
