package dev.monofuel.wayfolk.mixin;

import dev.monofuel.wayfolk.client.AutopilotEvents;
import net.minecraft.client.KeyboardHandler;
import net.minecraft.client.input.KeyEvent;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

@Mixin(KeyboardHandler.class)
public class KeyboardHandlerMixin {
    @Inject(method = "keyPress", at = @At("HEAD"))
    private void wayfolk$onKeyPress(long window, int action, KeyEvent event, CallbackInfo ci) {
        AutopilotEvents.onKeyPress(action, event);
    }
}
