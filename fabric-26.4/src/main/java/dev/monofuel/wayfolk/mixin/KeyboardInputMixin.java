package dev.monofuel.wayfolk.mixin;

import dev.monofuel.wayfolk.client.Autopilot;
import net.minecraft.client.player.KeyboardInput;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

@Mixin(KeyboardInput.class)
public class KeyboardInputMixin {
    @Inject(method = "tick", at = @At("TAIL"))
    private void wayfolk$applyAutopilotInput(CallbackInfo ci) {
        Autopilot.INSTANCE.movement((KeyboardInput) (Object) this);
    }
}
