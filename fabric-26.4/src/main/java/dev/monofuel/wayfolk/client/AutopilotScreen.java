package dev.monofuel.wayfolk.client;

import net.minecraft.client.gui.GuiGraphicsExtractor;
import net.minecraft.client.gui.components.Button;
import net.minecraft.client.gui.components.EditBox;
import net.minecraft.client.gui.screens.Screen;
import net.minecraft.network.chat.Component;

/** Non-pausing monitor. Status comes from the actual native task record. */
final class AutopilotScreen extends Screen {
    private static final int HUD_HEIGHT = 48;
    private final Autopilot pilot = Autopilot.INSTANCE;
    private EditBox entry;
    private int tab, left, top, panelWidth, panelHeight, selectedNote, entryY, scroll, bodyHeight;
    private boolean compact;
    private Button play, resume, record;

    AutopilotScreen() {
        super(Component.literal("Wayfolk Autopilot"));
    }

    @Override
    protected void init() {
        int availableHeight = height - HUD_HEIGHT;
        panelWidth = Math.min(680, width - 20);
        panelHeight = Math.min(380, availableHeight - 12);
        left = (width - panelWidth) / 2;
        top = (availableHeight - panelHeight) / 2;
        compact = panelWidth < 360;
        entryY = top + panelHeight - 72;
        int tabWidth = (panelWidth - 40) / 3;
        for (int i = 0; i < 3; i++) {
            final int page = i;
            String label = new String[]{"Task", "Activity", "Memories"}[i];
            addRenderableWidget(Button.builder(Component.literal(label), b -> { tab = page; scroll = 0; rebuildWidgets(); })
                .bounds(left + 16 + i * (tabWidth + 4), top + 30, tabWidth, 18).build());
        }
        entry = new EditBox(font, left + 16, entryY, panelWidth - 32, 20, Component.literal(tab == 2 ? "Personal note" : "Goal"));
        entry.setMaxLength(tab == 2 ? 300 : 1000);
        if (tab != 2) {
            entry.setValue(pilot.draft());
            entry.setResponder(pilot::draft);
        }
        addRenderableWidget(entry);
        int columns = 4, w = (panelWidth - 32 - (columns - 1) * 6) / columns;
        String[] labels = tab == 2
            ? new String[]{"Remember", "Replace", "Next note", "Forget"}
            : new String[]{compact ? "Start" : "Let AI play", "Resume", "Take over", "Cancel"};
        for (int i = 0; i < 4; i++) {
            final int action = i;
            Button button = addRenderableWidget(Button.builder(Component.literal(labels[i]), b -> action(action))
                .bounds(left + 16 + (i % columns) * (w + 6), entryY + 24, w, 18).build());
            if (i == 0) play = button;
            if (i == 1) resume = button;
        }
        int bottom = top + panelHeight - 24;
        record = addRenderableWidget(Button.builder(Component.literal("Record voice"), b -> {
            if (PilotSpeech.INSTANCE.recording()) PilotSpeech.INSTANCE.stop();
            else PilotSpeech.INSTANCE.start();
        }).bounds(left + 16, bottom, compact ? 125 : 145, 20).build());
        addRenderableWidget(Button.builder(Component.literal("Back to game"), b -> onClose())
            .bounds(left + panelWidth - 141, bottom, 125, 20).build());
        setInitialFocus(entry);
    }

    private void action(int n) {
        if (tab == 2) {
            switch (n) {
                case 0 -> { pilot.remember(entry.getValue()); entry.setValue(""); }
                case 1 -> { pilot.editNote(selectedNote + 1, entry.getValue()); entry.setValue(""); }
                case 2 -> { selectedNote++; scroll = 0; }
                case 3 -> { pilot.forget(selectedNote + 1); selectedNote = 0; scroll = 0; }
            }
        } else {
            switch (n) {
                case 0 -> pilot.submit(entry.getValue());
                case 1 -> pilot.resume();
                case 2 -> pilot.takeControl();
                case 3 -> pilot.cancel();
            }
        }
    }

    private int text(GuiGraphicsExtractor g, String value, int y, int color) {
        for (var line : font.split(Component.literal(value), panelWidth - 44)) {
            g.text(font, line, left + 20, y, color, false);
            y += 12;
        }
        return y + 4;
    }

    @Override
    public void extractRenderState(GuiGraphicsExtractor g) {
        g.fill(0, 0, width, height - HUD_HEIGHT, 0xc20a1119);
        g.fill(left, top, left + panelWidth, top + panelHeight, 0xf0162430);
        g.fill(left, top, left + panelWidth, top + 3, 0xff66dfc2);
        String title = compact ? "WAYFOLK / AI" : "WAYFOLK / AUTOPILOT";
        g.text(font, title, left + 16, top + 14, 0xffe4fff6, false);
        String ownership = pilot.control.controlling() ? "AI CONTROL" : "YOUR CONTROL";
        g.text(font, ownership, left + panelWidth - font.width(ownership) - 16, top + 14, 0xff66dfc2, false);
        int bodyTop = top + 58, bodyBottom = entryY - 18, y = bodyTop - scroll;
        g.enableScissor(left + 16, bodyTop, left + panelWidth - 16, bodyBottom);
        if (tab == 0) {
            y = text(g, pilot.goal(), y, 0xfff4f7fb);
            y = text(g, pilot.phase().toUpperCase(java.util.Locale.ROOT), y, 0xff66dfc2);
            y = text(g, pilot.detail(), y, 0xffc7d4df);
            y = text(g, pilot.control.controlling()
                ? "The AI controls your character; your cursor stays free. " + AutopilotEvents.TAKEOVER.getTranslatedKeyMessage().getString() + " takes control back."
                : "You have control. Choose a new goal or resume a paused task.", y, 0xff9cabb9);
            if (PilotSpeech.INSTANCE.busy()) y = text(g, PilotSpeech.INSTANCE.status(), y, 0xff9cabb9);
        } else if (tab == 1) {
            var activity = pilot.recentActivity();
            if (activity.isEmpty()) y = text(g, "No activity for this goal yet.", y, 0xffc7d4df);
            for (var event : activity) y = text(g, event, y, 0xffd6e0e9);
            var task = pilot.view().task();
            if (task != null && task.structure() != null) {
                y = text(g, "Goal plan", y, 0xff66dfc2);
                var shape = task.structure();
                y = text(g, shape.width() + " × " + shape.depth() + " × " + shape.height() + " " + task.material() + " " + shape.shape(), y, 0xffbdccd9);
                if (task.structurePlan() != null) {
                    var plan = task.structurePlan();
                    y = text(g, plan.placed() + " / " + plan.cells().size() + " placements confirmed", y, 0xffbdccd9);
                }
            } else if (task != null && task.plan() != null) {
                y = text(g, "Goal steps", y, 0xff66dfc2);
                for (var step : task.plan()) {
                    String line = step.count() + " " + step.item();
                    y = text(g, line + (step.confirmed() != null ? " — inventory confirmed" : " — pending"), y, 0xffbdccd9);
                }
            }
        } else {
            y = text(g, "Notes for this player, world and dimension", y, 0xff66dfc2);
            var notes = pilot.view().memories();
            if (!notes.isEmpty()) {
                selectedNote %= notes.size();
                y = text(g, (selectedNote + 1) + " / " + notes.size() + "  " + notes.get(selectedNote), y, 0xffd6e0e9);
            } else {
                y = text(g, "No personal notes yet. Add a useful fact below.", y, 0xffc7d4df);
            }
            y = text(g, pilot.notice(), y, 0xff9cabb9);
        }
        bodyHeight = y + scroll - bodyTop;
        g.disableScissor();
        if (bodyHeight > bodyBottom - bodyTop) {
            int viewport = bodyBottom - bodyTop, thumb = Math.max(8, viewport * viewport / bodyHeight);
            int thumbY = bodyTop + (viewport - thumb) * scroll / Math.max(1, bodyHeight - viewport);
            g.fill(left + panelWidth - 10, bodyTop, left + panelWidth - 8, bodyBottom, 0xff304451);
            g.fill(left + panelWidth - 10, thumbY, left + panelWidth - 8, thumbY + thumb, 0xff66b9aa);
        }
        String label = tab == 2 ? "Personal note" : "Goal";
        g.text(font, font.plainSubstrByWidth(label, panelWidth - 32), left + 16, entryY - 12, 0xffb8cbd9, false);
        play.active = pilot.ready();
        resume.active = pilot.ready();
        record.setMessage(Component.literal(PilotSpeech.INSTANCE.recording() ? "Stop recording"
            : PilotSpeech.INSTANCE.busy() ? "Recognizing…" : "Record voice"));
        record.active = !PilotSpeech.INSTANCE.busy() || PilotSpeech.INSTANCE.recording();
        super.extractRenderState(g);
    }

    @Override
    public boolean mouseScrolled(double x, double y, double scrollX, double scrollY) {
        if (y >= top + 58 && y < entryY - 18) {
            scroll = Math.max(0, Math.min(Math.max(0, bodyHeight - (entryY - 18 - (top + 58))), scroll - (int) (scrollY * 24)));
            return true;
        }
        return super.mouseScrolled(x, y, scrollX, scrollY);
    }

    @Override
    public boolean isPauseScreen() {
        return false;
    }

    @Override
    public void onClose() {
        if (tab != 2) pilot.draft(entry.getValue());
        minecraft.gui.setScreen(pilot.control.controlling() ? new AutopilotOverlayScreen() : null);
    }
}
