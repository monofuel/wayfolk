package dev.monofuel.wayfolk.client;

import com.mojang.blaze3d.platform.Window;
import com.mojang.brigadier.arguments.IntegerArgumentType;
import net.minecraft.client.Minecraft;
import net.minecraft.client.gui.GuiGraphics;
import net.minecraft.network.chat.Component;
import net.minecraft.util.Mth;
import net.minecraftforge.api.distmarker.Dist;
import net.minecraftforge.client.event.CustomizeGuiOverlayEvent;
import net.minecraftforge.client.event.RegisterClientCommandsEvent;
import net.minecraftforge.client.event.RenderGuiOverlayEvent;
import net.minecraftforge.client.gui.overlay.VanillaGuiOverlay;
import net.minecraftforge.common.MinecraftForge;
import net.minecraftforge.eventbus.api.SubscribeEvent;
import net.minecraftforge.fml.common.Mod;
import static net.minecraft.commands.Commands.argument;
import static net.minecraft.commands.Commands.literal;

/**
 * Extends vanilla Minecraft's unfocused chat linger time (10s -> 30s default)
 * so longer companion replies stay readable in VR without opening chat.
 * Configurable live via `/wayfolkchat linger <seconds>` (10-120s).
 */
@Mod.EventBusSubscriber(modid = "wayfolk", value = Dist.CLIENT, bus = Mod.EventBusSubscriber.Bus.FORGE)
public final class ChatLingerHud {
    private static final int VANILLA_CHAT_SECONDS = 10;

    private ChatLingerHud() {}

    @SubscribeEvent
    public static void onClientCommands(RegisterClientCommandsEvent event) {
        event.getDispatcher().register(literal("wayfolkchat")
            .then(literal("linger")
                .then(argument("seconds", IntegerArgumentType.integer(10, 120))
                    .executes(c -> {
                        int seconds = IntegerArgumentType.getInteger(c, "seconds");
                        VoiceClient.INSTANCE.setChatLingerSeconds(seconds);
                        c.getSource().sendSuccess(
                            () -> Component.literal("Wayfolk chat linger set to " + seconds + "s."), false);
                        return 1;
                    }))
                .executes(c -> {
                    int current = VoiceClient.INSTANCE.chatLingerSeconds();
                    c.getSource().sendSuccess(
                        () -> Component.literal("Wayfolk chat linger is " + current + "s (vanilla is 10s)."), false);
                    return 1;
                }))
            .executes(c -> {
                int current = VoiceClient.INSTANCE.chatLingerSeconds();
                c.getSource().sendSuccess(
                    () -> Component.literal("Wayfolk chat linger: " + current + "s. Use /wayfolkchat linger <10-120>."), false);
                return 1;
            }));
    }

    @SubscribeEvent
    public static void onRenderChatOverlay(RenderGuiOverlayEvent.Pre event) {
        if (event.getOverlay() != VanillaGuiOverlay.CHAT_PANEL.type()) return;

        int lingerSeconds = VoiceClient.INSTANCE.chatLingerSeconds();
        int extraTicks = Math.max(0, (lingerSeconds - VANILLA_CHAT_SECONDS) * 20);
        if (extraTicks <= 0) return;

        Minecraft mc = Minecraft.getInstance();
        if (mc.options.hideGui || mc.gui == null) return;

        // Replace vanilla CHAT_PANEL render with an identical pass using an older tick
        // reference so ChatComponent keeps unfocused lines opaque for `lingerSeconds - 1s`
        // and fades smoothly during the final second.
        event.setCanceled(true);

        GuiGraphics guiGraphics = event.getGuiGraphics();
        Window window = event.getWindow();
        int screenHeight = window.getGuiScaledHeight();

        mc.getProfiler().push("chat");
        var chatEvent = new CustomizeGuiOverlayEvent.Chat(
            window, guiGraphics, event.getPartialTick(), 0, screenHeight - 40);
        MinecraftForge.EVENT_BUS.post(chatEvent);

        guiGraphics.pose().pushPose();
        double scale = mc.gui.getChat().getScale();
        guiGraphics.pose().translate(
            chatEvent.getPosX(),
            (chatEvent.getPosY() - screenHeight + 40) / scale,
            0.0);

        int mouseX = Mth.floor(mc.mouseHandler.xpos() * (double) window.getGuiScaledWidth()
            / (double) window.getScreenWidth());
        int mouseY = Mth.floor(mc.mouseHandler.ypos() * (double) window.getGuiScaledHeight()
            / (double) window.getScreenHeight());

        mc.gui.getChat().render(guiGraphics, mc.gui.getGuiTicks() - extraTicks, mouseX, mouseY);
        guiGraphics.pose().popPose();
        mc.getProfiler().pop();
    }
}
