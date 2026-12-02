package dev.monofuel.wayfolk.client;

import com.mojang.blaze3d.platform.InputConstants;
import net.minecraft.client.gui.GuiGraphics;
import net.minecraft.client.gui.components.Button;
import net.minecraft.client.gui.screens.Screen;
import net.minecraft.network.chat.Component;
import org.lwjgl.glfw.GLFW;

/** Live controls with a free cursor; clicks outside the panel never hit the world. */
final class AutopilotOverlayScreen extends Screen {
    private int left,top,panelWidth;
    AutopilotOverlayScreen() { super(Component.literal("Autopilot controls")); }
    @Override protected void init() {
        panelWidth=Math.min(310,width-16);left=8;top=height-102;
        int button=(panelWidth-24)/3;
        addRenderableWidget(Button.builder(Component.literal("Monitor"),b->Autopilot.INSTANCE.open()).bounds(left+8,top+72,button,20).build());
        addRenderableWidget(Button.builder(Component.literal("Take control"),b->Autopilot.INSTANCE.takeControl()).bounds(left+12+button,top+72,button,20).build());
        addRenderableWidget(Button.builder(Component.literal("Cancel task"),b->Autopilot.INSTANCE.cancel()).bounds(left+16+button*2,top+72,button,20).build());
    }
    @Override public void render(GuiGraphics g,int mouseX,int mouseY,float partial) {
        var pilot=Autopilot.INSTANCE;
        g.fill(left,top,left+panelWidth,top+98,0xe0162430);
        g.fill(left,top,left+panelWidth,top+2,0xff66dfc2);
        g.drawString(font,"AUTOPILOT · "+pilot.phase().toUpperCase(java.util.Locale.ROOT),left+8,top+9,0xff66dfc2,false);
        int y=top+24;
        for(var line:font.split(Component.literal(pilot.detail()),panelWidth-16)) {
            if(y>top+52) break;g.drawString(font,line,left+8,y,0xffe0eaf1,false);y+=10;
        }
        g.drawString(font,"Free cursor · "+AutopilotEvents.TAKEOVER.getTranslatedKeyMessage().getString()+" take control",left+8,top+58,0xffa9becd,false);
        super.render(g,mouseX,mouseY,partial);
    }
    @Override public boolean keyPressed(int key,int scan,int modifiers) {
        if(AutopilotEvents.MONITOR.isActiveAndMatches(InputConstants.getKey(key,scan))) {Autopilot.INSTANCE.open();return true;}
        if(AutopilotEvents.TALK.isActiveAndMatches(InputConstants.getKey(key,scan))) {PilotSpeech.INSTANCE.start();return true;}
        return super.keyPressed(key,scan,modifiers);
    }
    @Override public boolean keyReleased(int key,int scan,int modifiers) {
        if(AutopilotEvents.TALK.isActiveAndMatches(InputConstants.getKey(key,scan))) {PilotSpeech.INSTANCE.stop();return true;}
        return super.keyReleased(key,scan,modifiers);
    }
    @Override public void onClose() { Autopilot.INSTANCE.takeControl(); }
    @Override public boolean isPauseScreen() { return false; }
}
