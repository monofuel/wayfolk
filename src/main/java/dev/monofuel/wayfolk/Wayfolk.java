package dev.monofuel.wayfolk;

import com.mojang.logging.LogUtils;
import net.minecraftforge.common.MinecraftForge;
import net.minecraftforge.event.server.ServerStartingEvent;
import net.minecraftforge.eventbus.api.SubscribeEvent;
import net.minecraftforge.fml.common.Mod;
import org.slf4j.Logger;

@Mod(Wayfolk.MODID)
public class Wayfolk {
    public static final String MODID = "wayfolk";
    private static final Logger LOGGER = LogUtils.getLogger();

    public Wayfolk() {
        LOGGER.info("Hello world from wayfolk!");
        NativeLoader.load();
        LOGGER.info(dev.monofuel.wayfolk.nim.Wayfolk.helloWorld());
        MinecraftForge.EVENT_BUS.register(this);
    }

    @SubscribeEvent
    public void onServerStarting(ServerStartingEvent event) {
        LOGGER.info("wayfolk: server starting");
    }
}
