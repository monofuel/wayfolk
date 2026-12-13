package dev.monofuel.wayfolk.client;

import com.mojang.blaze3d.systems.RenderSystem;
import com.mojang.brigadier.arguments.StringArgumentType;
import java.lang.ref.WeakReference;
import net.minecraft.ChatFormatting;
import net.minecraft.client.Minecraft;
import net.minecraft.client.gui.GuiGraphics;
import net.minecraft.client.gui.components.Button;
import net.minecraft.client.gui.components.Tooltip;
import net.minecraft.client.gui.screens.PauseScreen;
import net.minecraft.client.gui.screens.inventory.AbstractContainerScreen;
import net.minecraft.client.gui.screens.inventory.CreativeModeInventoryScreen;
import net.minecraft.client.gui.screens.inventory.InventoryScreen;
import net.minecraft.client.multiplayer.ServerData;
import net.minecraft.network.chat.Component;
import net.minecraftforge.api.distmarker.Dist;
import net.minecraftforge.client.event.ClientPlayerNetworkEvent;
import net.minecraftforge.client.event.RegisterClientCommandsEvent;
import net.minecraftforge.client.event.RenderGuiEvent;
import net.minecraftforge.client.event.ScreenEvent;
import net.minecraftforge.event.TickEvent;
import net.minecraftforge.eventbus.api.SubscribeEvent;
import net.minecraftforge.fml.common.Mod;
import static net.minecraft.commands.Commands.argument;
import static net.minecraft.commands.Commands.literal;

/**
 * VR-native voice HUD and inventory controls (client-only):
 * - VRChat-style bottom-left microphone indicator with live voice level meter
 *   and accurate waiting-for-first-token / speaking status.
 * - One-click Mute toggle and Microphone device switcher directly inside the
 *   Inventory screen (and Pause screen) for effortless Vivecraft VR pointer use.
 */
@Mod.EventBusSubscriber(modid = "wayfolk", value = Dist.CLIENT, bus = Mod.EventBusSubscriber.Bus.FORGE)
public final class VoiceHudAndUi {
    private static WeakReference<Button> invMuteButton = new WeakReference<>(null);
    private static WeakReference<Button> invMicButton = new WeakReference<>(null);

    private VoiceHudAndUi() {}

    @SubscribeEvent
    public static void onClientCommands(RegisterClientCommandsEvent event) {
        event.getDispatcher().register(literal("wayfolkvoice")
            .then(literal("mute").executes(c -> {
                VoiceClient.INSTANCE.setMuted(true);
                c.getSource().sendSuccess(() -> Component.literal("Wayfolk voice muted."), false);
                return 1;
            }))
            .then(literal("unmute").executes(c -> {
                VoiceClient.INSTANCE.setMuted(false);
                c.getSource().sendSuccess(() -> Component.literal("Wayfolk voice unmuted."), false);
                return 1;
            }))
            .then(literal("mic").executes(c -> {
                VoiceClient.INSTANCE.cycleMicrophone();
                c.getSource().sendSuccess(() -> Component.literal("Wayfolk mic input: " + VoiceClient.INSTANCE.fullMicName()), false);
                return 1;
            }))
            .then(literal("url").then(argument("baseUrl", StringArgumentType.greedyString()).executes(c -> {
                String url = StringArgumentType.getString(c, "baseUrl");
                VoiceClient.INSTANCE.setVoiceUrlOverride(url);
                c.getSource().sendSuccess(() -> Component.literal("Wayfolk voice URL set to " + url), false);
                return 1;
            })))
            .executes(c -> {
                VoiceClient v = VoiceClient.INSTANCE;
                String msg = "Wayfolk voice: " + v.state()
                    + (v.isMuted() ? " (muted)" : " (live)")
                    + ", mic=" + v.fullMicName()
                    + (v.activeBaseUrl().isEmpty() ? "" : ", url=" + v.activeBaseUrl());
                c.getSource().sendSuccess(() -> Component.literal(msg), false);
                return 1;
            }));
    }

    @SubscribeEvent
    public static void onLogin(ClientPlayerNetworkEvent.LoggingIn event) {
        Minecraft mc = Minecraft.getInstance();
        ServerData data = mc.getCurrentServer();
        String serverIp = data != null ? data.ip : "";
        VoiceClient.INSTANCE.onJoinServer(serverIp);
    }

    @SubscribeEvent
    public static void onLogout(ClientPlayerNetworkEvent.LoggingOut event) {
        VoiceClient.INSTANCE.onDisconnect();
    }

    @SubscribeEvent
    public static void onClientTick(TickEvent.ClientTickEvent event) {
        if (event.phase != TickEvent.Phase.END) return;
        VoiceClient voice = VoiceClient.INSTANCE;
        voice.tickClient();
        while (AutopilotEvents.MUTE_VOICE.consumeClick()) {
            if (voice.isAvailable()) {
                voice.toggleMute();
            }
        }
    }

    @SubscribeEvent
    public static void onScreenInit(ScreenEvent.Init.Post event) {
        VoiceClient voice = VoiceClient.INSTANCE;
        if (!voice.isAvailable()) return;

        var screen = event.getScreen();
        int x;
        int y;
        if (screen instanceof InventoryScreen || screen instanceof CreativeModeInventoryScreen) {
            AbstractContainerScreen<?> container = (AbstractContainerScreen<?>) screen;
            int totalWidth = 84 + 4 + 92;
            x = container.getGuiLeft() + (container.getXSize() - totalWidth) / 2;
            y = Math.min(screen.height - 24, container.getGuiTop() + container.getYSize() + 4);
        } else if (screen instanceof PauseScreen) {
            x = 10;
            y = screen.height - 28;
        } else {
            return;
        }

        Button muteButton = Button.builder(muteLabel(voice), btn -> {
            voice.toggleMute();
            btn.setMessage(muteLabel(voice));
        }).bounds(x, y, 84, 20)
            .tooltip(Tooltip.create(Component.literal("Toggle Wayfolk voice microphone")))
            .build();

        Button micButton = Button.builder(micDeviceLabel(voice), btn -> {
            voice.cycleMicrophone();
            btn.setMessage(micDeviceLabel(voice));
            btn.setTooltip(Tooltip.create(Component.literal("Active mic: " + voice.fullMicName() + " (click to switch)")));
        }).bounds(x + 88, y, 92, 20)
            .tooltip(Tooltip.create(Component.literal("Active mic: " + voice.fullMicName() + " (click to switch)")))
            .build();

        event.addListener(muteButton);
        event.addListener(micButton);
        if (screen instanceof InventoryScreen || screen instanceof CreativeModeInventoryScreen) {
            invMuteButton = new WeakReference<>(muteButton);
            invMicButton = new WeakReference<>(micButton);
        }
    }

    @SubscribeEvent
    public static void onScreenRenderPre(ScreenEvent.Render.Pre event) {
        var screen = event.getScreen();
        if (!(screen instanceof InventoryScreen) && !(screen instanceof CreativeModeInventoryScreen)) return;
        Button mute = invMuteButton.get();
        Button mic = invMicButton.get();
        if (mute == null || mic == null) return;
        AbstractContainerScreen<?> container = (AbstractContainerScreen<?>) screen;
        int totalWidth = 84 + 4 + 92;
        int x = container.getGuiLeft() + (container.getXSize() - totalWidth) / 2;
        int y = Math.min(screen.height - 24, container.getGuiTop() + container.getYSize() + 4);
        mute.setX(x);
        mute.setY(y);
        mic.setX(x + 88);
        mic.setY(y);
    }

    @SubscribeEvent
    public static void onRenderHud(RenderGuiEvent.Post event) {
        Minecraft mc = Minecraft.getInstance();
        if (mc.player == null || mc.options.hideGui) return;
        VoiceClient voice = VoiceClient.INSTANCE;
        if (!voice.isAvailable()) return;

        GuiGraphics g = event.getGuiGraphics();
        // Top-left keeps the voice pill clear of Vivecraft wrist/held items and the chat panel.
        int x = 10;
        int y = 8;

        boolean muted = voice.isMuted();
        boolean paired = voice.isPaired();
        boolean talking = voice.isTalking();
        boolean playing = voice.isPlaying();
        boolean transcribing = voice.isTranscribing();
        long waitMs = voice.waitElapsedMs();
        float level = voice.micLevel();

        String badgeText;
        int accentColor;
        int iconColor;
        int textColor;

        if (!paired) {
            badgeText = voice.statusText().isEmpty() ? "PAIRING..." : voice.statusText();
            accentColor = 0xffffc65c;
            iconColor = 0xffffc65c;
            textColor = 0xffffe5b4;
        } else if (muted) {
            badgeText = "MUTED";
            accentColor = 0xffff5c5c;
            iconColor = 0xffff5c5c;
            textColor = 0xffffb0b0;
        } else if (talking) {
            badgeText = "TALKING";
            accentColor = 0xff3ee885;
            iconColor = 0xff3ee885;
            textColor = 0xffc8ffde;
        } else if (transcribing) {
            badgeText = "TRANSCRIBING...";
            accentColor = 0xff62d4ff;
            iconColor = 0xffa8d8f0;
            textColor = 0xffd2f3ff;
        } else if (waitMs > 0) {
            long sec = waitMs / 1000L;
            String target = voice.waitingTargetName();
            boolean isRacha = "racha".equalsIgnoreCase(target);
            String prefix = isRacha ? "RACHA WAITING" : "WAITING";
            if (sec >= 15) {
                badgeText = prefix + " " + sec + "s (STALLED?)";
                accentColor = 0xffff9f43;
            } else if (sec >= 4) {
                badgeText = prefix + " " + sec + "s...";
                accentColor = isRacha ? 0xffc68cff : 0xff62d4ff;
            } else {
                badgeText = prefix + "...";
                accentColor = isRacha ? 0xffc68cff : 0xff62d4ff;
            }
            iconColor = 0xffd6e6f2;
            textColor = isRacha ? 0xffead6ff : 0xffd2f3ff;
        } else if (playing) {
            String speaker = voice.activeSpeakerName();
            boolean isRacha = "racha".equalsIgnoreCase(speaker);
            String who = speaker.isEmpty() ? "WAYFARER" : speaker.toUpperCase(java.util.Locale.ROOT);
            badgeText = who + " SPEAKING";
            accentColor = isRacha ? 0xffc68cff : 0xff5ce1e6;
            iconColor = 0xffd6e6f2;
            textColor = isRacha ? 0xffead6ff : 0xffd4ffff;
        } else {
            badgeText = "MIC";
            accentColor = 0xff7b94a8;
            iconColor = 0xffd6e6f2;
            textColor = 0xffb8ccd9;
        }

        boolean showBars = paired && !muted;
        int barsWidth = showBars ? 24 : 0;
        int textWidth = mc.font.width(badgeText);
        int pillWidth = 24 + barsWidth + textWidth + 10;
        int pillHeight = 24;

        // Push above HUD depth and disable depth test so 2D overlays/items never Z-fight the pill.
        g.pose().pushPose();
        g.pose().translate(0.0f, 0.0f, 200.0f);
        RenderSystem.disableDepthTest();
        RenderSystem.enableBlend();

        // Subtle VRChat-style pill background + left state stripe
        g.fill(x, y, x + pillWidth, y + pillHeight, 0xc8101a22);
        g.fill(x, y, x + 2, y + pillHeight, accentColor);

        // Pixel-crisp microphone glyph
        drawMicIcon(g, x + 6, y + 5, iconColor, muted);

        // Live 5-bar reactive voice meter
        int textX = x + 24;
        if (showBars) {
            drawLevelBars(g, x + 22, y + 6, level, talking ? 0xff3ee885 : 0xff70b8d8);
            textX += barsWidth;
        }

        g.drawString(mc.font, badgeText, textX, y + 8, textColor, false);
        g.flush();
        RenderSystem.enableDepthTest();
        g.pose().popPose();
    }

    private static void drawMicIcon(GuiGraphics g, int x, int y, int color, boolean muted) {
        // Capsule (4x7)
        g.fill(x + 4, y + 1, x + 8, y + 8, color);
        g.fill(x + 3, y + 2, x + 9, y + 7, color);
        // Cradle U-arc
        g.fill(x + 1, y + 5, x + 2, y + 9, color);
        g.fill(x + 10, y + 5, x + 11, y + 9, color);
        g.fill(x + 2, y + 9, x + 10, y + 10, color);
        // Stem + base
        g.fill(x + 5, y + 10, x + 7, y + 13, color);
        g.fill(x + 3, y + 13, x + 9, y + 14, color);

        // Crisp red mute diagonal slash
        if (muted) {
            int slash = 0xffff3b3b;
            for (int i = 0; i < 12; i++) {
                g.fill(x + i, y + 1 + i, x + i + 2, y + 2 + i, slash);
            }
        }
    }

    private static void drawLevelBars(GuiGraphics g, int x, int y, float level, int activeColor) {
        int maxH = 12;
        int inactiveColor = 0x553b4f5e;
        for (int i = 0; i < 5; i++) {
            int bx = x + i * 4;
            float threshold = (i + 1) / 5.5f;
            int barH = 3 + i * 2;
            int color = level >= threshold ? activeColor : inactiveColor;
            g.fill(bx, y + (maxH - barH), bx + 2, y + maxH, color);
        }
    }

    private static Component muteLabel(VoiceClient voice) {
        if (voice.isMuted()) {
            return Component.literal("Mic: MUTED").withStyle(ChatFormatting.RED);
        }
        return Component.literal("Mic: ON").withStyle(ChatFormatting.GREEN);
    }

    private static Component micDeviceLabel(VoiceClient voice) {
        return Component.literal("In: " + voice.selectedMicLabel());
    }
}
