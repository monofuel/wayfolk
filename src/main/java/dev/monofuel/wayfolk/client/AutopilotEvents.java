package dev.monofuel.wayfolk.client;

import com.mojang.blaze3d.platform.InputConstants;
import net.minecraft.client.*;
import net.minecraft.network.chat.Component;
import net.minecraftforge.api.distmarker.Dist;
import net.minecraftforge.client.event.*;
import net.minecraftforge.event.TickEvent;
import net.minecraftforge.eventbus.api.SubscribeEvent;
import net.minecraftforge.fml.common.Mod;
import org.lwjgl.glfw.GLFW;
import static net.minecraft.commands.Commands.literal;

/** Client distribution only: dedicated server never links Minecraft GUI code. */
@Mod.EventBusSubscriber(modid="wayfolk",value=Dist.CLIENT,bus=Mod.EventBusSubscriber.Bus.FORGE)
public final class AutopilotEvents {
    static final KeyMapping MONITOR=new KeyMapping("key.wayfolk.autopilot",InputConstants.Type.KEYSYM,GLFW.GLFW_KEY_G,"key.categories.wayfolk");
    static final KeyMapping TAKEOVER=new KeyMapping("key.wayfolk.takeover",InputConstants.Type.KEYSYM,GLFW.GLFW_KEY_F8,"key.categories.wayfolk");
    static final KeyMapping TALK=new KeyMapping("key.wayfolk.talk",InputConstants.Type.KEYSYM,GLFW.GLFW_KEY_V,"key.categories.wayfolk");
    private AutopilotEvents() {}
    @SubscribeEvent public static void command(RegisterClientCommandsEvent e) {
        e.getDispatcher().register(literal("autopilot").executes(c->{Autopilot.INSTANCE.pause("Monitor opened. You have control.");Autopilot.INSTANCE.open();return 1;}));
    }
    @SubscribeEvent public static void tick(TickEvent.ClientTickEvent e) {
        var p=Autopilot.INSTANCE;
        if(e.phase==TickEvent.Phase.START) { p.beforeTick(); return; }
        while(TAKEOVER.consumeClick()) p.pause("You took control.");
        if(Minecraft.getInstance().player!=null) {
            while(MONITOR.consumeClick()) { p.pause("Monitor opened. You have control."); p.open(); }
        }
        try { p.tick(); }
        catch(RuntimeException|LinkageError error) { p.failSafely(error); }
    }
    @SubscribeEvent public static void input(MovementInputUpdateEvent e) {
        if(e.getEntity()==Minecraft.getInstance().player) Autopilot.INSTANCE.movement(e.getInput());
    }
    @SubscribeEvent public static void logout(ClientPlayerNetworkEvent.LoggingOut e) {
        PilotSpeech.INSTANCE.stop();
        Autopilot.INSTANCE.disconnected();
    }
    @SubscribeEvent public static void key(InputEvent.Key e) {
        var mc=Minecraft.getInstance(); if(mc.player==null) return;
        var key=InputConstants.getKey(e.getKey(),e.getScanCode());
        if(TAKEOVER.isActiveAndMatches(key) && e.getAction()==GLFW.GLFW_PRESS) Autopilot.INSTANCE.pause("You took control.");
        if(mc.screen!=null) return;
        if(TALK.isActiveAndMatches(key)) {
            if(e.getAction()==GLFW.GLFW_PRESS) PilotSpeech.INSTANCE.start();
            if(e.getAction()==GLFW.GLFW_RELEASE) PilotSpeech.INSTANCE.stop();
            return;
        }
        if(e.getAction()!=GLFW.GLFW_RELEASE && !MONITOR.isActiveAndMatches(key)) Autopilot.INSTANCE.pause("Keyboard input. You have control.");
    }
    @SubscribeEvent public static void mouse(InputEvent.MouseButton.Pre e) {
        if(Minecraft.getInstance().screen==null && e.getAction()==GLFW.GLFW_PRESS) Autopilot.INSTANCE.pause("Mouse input. You have control.");
    }
    @SubscribeEvent public static void scroll(InputEvent.MouseScrollingEvent e) {
        if(Minecraft.getInstance().screen==null) Autopilot.INSTANCE.pause("Hotbar input. You have control.");
    }
    @SubscribeEvent public static void hud(RenderGuiEvent.Post e) {
        var mc=Minecraft.getInstance(); var p=Autopilot.INSTANCE;
        if(mc.player==null || mc.screen!=null || !p.ready()) return;
        int w=Math.min(310,mc.getWindow().getGuiScaledWidth()-16);
        var g=e.getGuiGraphics();
        g.fill(8,8,8+w,52,0xd0142631);
        g.fill(8,8,10,52,p.control.controlling()?0xff66dfc2:0xff8fa5b7);
        g.drawString(mc.font,p.control.controlling()?"AUTOPILOT · "+p.phase().toUpperCase():"YOU HAVE CONTROL · "+MONITOR.getTranslatedKeyMessage().getString()+" monitor",17,15,0xffe3fff7,false);
        g.drawString(mc.font,mc.font.plainSubstrByWidth(p.detail(),w-18),17,30,0xffbdcedc,false);
        if(p.control.controlling()) g.drawString(mc.font,TAKEOVER.getTranslatedKeyMessage().getString()+" take control",17,43,0xff66dfc2,false);
    }
    @Mod.EventBusSubscriber(modid="wayfolk",value=Dist.CLIENT,bus=Mod.EventBusSubscriber.Bus.MOD)
    public static final class Registration {
        @SubscribeEvent public static void keys(RegisterKeyMappingsEvent e) { e.register(MONITOR);e.register(TAKEOVER);e.register(TALK); }
    }
}
