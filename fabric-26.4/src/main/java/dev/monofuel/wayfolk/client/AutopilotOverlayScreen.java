package dev.monofuel.wayfolk.client;

import net.minecraft.client.gui.GuiGraphicsExtractor;
import net.minecraft.client.gui.components.Button;
import net.minecraft.client.gui.screens.Screen;
import net.minecraft.client.input.KeyEvent;
import net.minecraft.network.chat.Component;

/** Live controls with a free cursor; clicks outside the panel never hit the world. */
final class AutopilotOverlayScreen extends Screen {
    private int left, top, panelWidth;

    AutopilotOverlayScreen() {
        super(Component.literal("Autopilot controls"));
    }

    @Override
    protected void init() {
        panelWidth = Math.min(310, width - 16);
        left = 8;
        top = 8;
        int button = (panelWidth - 24) / 3;
        addRenderableWidget(Button.builder(Component.literal("Monitor"), b -> Autopilot.INSTANCE.open())
            .bounds(left + 8, top + 72, button, 20).build());
        addRenderableWidget(Button.builder(Component.literal("Take control"), b -> Autopilot.INSTANCE.takeControl())
            .bounds(left + 12 + button, top + 72, button, 20).build());
        addRenderableWidget(Button.builder(Component.literal("Cancel task"), b -> Autopilot.INSTANCE.cancel())
            .bounds(left + 16 + button * 2, top + 72, button, 20).build());
    }

    @Override
    public void extractRenderState(GuiGraphicsExtractor g) {
        var pilot = Autopilot.INSTANCE;
        g.fill(left, top, left + panelWidth, top + 98, 0xe0162430);
        g.fill(left, top, left + panelWidth, top + 2, 0xff66dfc2);
        g.text(font, "AUTOPILOT · " + pilot.phase().toUpperCase(java.util.Locale.ROOT), left + 8, top + 9, 0xff66dfc2, false);
        int y = top + 24;
        for (var line : font.split(Component.literal(pilot.detail()), panelWidth - 16)) {
            if (y > top + 52) break;
            g.text(font, line, left + 8, y, 0xffe0eaf1, false);
            y += 10;
        }
        g.text(font, "Free cursor · " + AutopilotEvents.TAKEOVER.getTranslatedKeyMessage().getString() + " take control",
            left + 8, top + 58, 0xffa9becd, false);
        super.extractRenderState(g);
    }

    @Override
    public boolean keyPressed(KeyEvent event) {
        if (AutopilotEvents.MONITOR.matches(event)) { Autopilot.INSTANCE.open(); return true; }
        if (AutopilotEvents.TALK.matches(event)) { PilotSpeech.INSTANCE.start(); return true; }
        return super.keyPressed(event);
    }

    @Override
    public boolean keyReleased(KeyEvent event) {
        if (AutopilotEvents.TALK.matches(event)) { PilotSpeech.INSTANCE.stop(); return true; }
        return super.keyReleased(event);
    }

    @Override
    public void onClose() {
        Autopilot.INSTANCE.takeControl();
    }

    @Override
    public boolean isPauseScreen() {
        return false;
    }
}
