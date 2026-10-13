package dev.monofuel.wayfolk;

import com.mojang.brigadier.arguments.StringArgumentType;
import com.mojang.logging.LogUtils;
import net.minecraft.commands.CommandSourceStack;
import net.minecraft.commands.Commands;
import net.minecraft.network.chat.Component;
import net.minecraft.server.MinecraftServer;
import net.minecraftforge.common.MinecraftForge;
import net.minecraftforge.event.RegisterCommandsEvent;
import net.minecraftforge.event.ServerChatEvent;
import net.minecraftforge.event.TickEvent;
import net.minecraftforge.event.entity.player.PlayerEvent;
import net.minecraftforge.event.server.ServerStartedEvent;
import net.minecraftforge.event.server.ServerStoppingEvent;
import net.minecraftforge.eventbus.api.SubscribeEvent;
import net.minecraftforge.fml.common.Mod;
import net.minecraftforge.fml.loading.FMLPaths;
import org.slf4j.Logger;

@Mod(Wayfolk.MODID)
public class Wayfolk {
    public static final String MODID = "wayfolk";
    public static final String DEFAULT_FOLK = "Wayfarer";

    public static String luaDir() {
        return FMLPaths.GAMEDIR.get().resolve("wayfolk").resolve("lua").toAbsolutePath().toString();
    }
    private static final Logger LOGGER = LogUtils.getLogger();

    public Wayfolk() {
        LOGGER.info("Hello world from wayfolk!");
        NativeLoader.load();
        LOGGER.info(dev.monofuel.wayfolk.nim.Wayfolk.helloWorld());
        MinecraftForge.EVENT_BUS.register(this);
    }

    @SubscribeEvent
    public void onServerStarted(ServerStartedEvent event) {
        Folks.attach(event.getServer());
        ReloadCoordinator.start();
        if (DevMode.api()) {
            DevApi.start(event.getServer());
        }
        logTickBridgeCost();
        if (!(event.getServer() instanceof net.minecraft.gametest.framework.GameTestServer)
                && Folks.spawn(event.getServer(), DEFAULT_FOLK)) {
            DevLog.info("spawned " + DEFAULT_FOLK);
        }
    }

    @SubscribeEvent
    public void onServerStopping(ServerStoppingEvent event) {
        DevApi.stop();
        LOGGER.info("wayfolk: bridge {}", Bridge.stats());
        ReloadCoordinator.stop();
        Folks.despawnAll(event.getServer());
    }

    @SubscribeEvent
    public void onServerTick(TickEvent.ServerTickEvent event) {
        if (event.phase != TickEvent.Phase.END) {
            return;
        }
        try {
            DevMode.tick(event.getServer());
            Folks.tick(event.getServer());
            if (event.getServer().getTickCount() % 20 == 0) DevApi.updateStatus();
        } catch (RuntimeException e) {
            LOGGER.error("wayfolk: tick failed", e);
        }
    }

    @SubscribeEvent
    public void onPlayerJoined(PlayerEvent.PlayerLoggedInEvent event) {
        if (event.getEntity() instanceof FolkPlayer) {
            return;
        }
        try {
            ReloadCoordinator.playerJoined(
                event.getEntity().getId(), event.getEntity().getGameProfile().getName());
        } catch (RuntimeException e) {
            LOGGER.error("wayfolk: playerJoined failed", e);
        }
    }

    @SubscribeEvent
    public void onChat(ServerChatEvent event) {
        if (Folks.isFolk(event.getPlayer())) {
            return;
        }
        try {
            DevLog.info("chat <" + event.getUsername() + "> " + event.getRawText());
            ReloadCoordinator.chat(event.getPlayer().getId(), event.getUsername(), event.getRawText());
        } catch (RuntimeException e) {
            LOGGER.error("wayfolk: chat forwarding failed", e);
        }
    }

    @SubscribeEvent
    public void onRegisterCommands(RegisterCommandsEvent event) {
        event.getDispatcher().register(Commands.literal("wayfolk")
            .requires(source -> source.hasPermission(2))
            .then(Commands.literal("spawn")
                .then(Commands.argument("name", StringArgumentType.word())
                    .executes(ctx -> spawn(ctx.getSource(), StringArgumentType.getString(ctx, "name")))))
            .then(Commands.literal("despawn")
                .then(Commands.argument("name", StringArgumentType.word())
                    .executes(ctx -> despawn(ctx.getSource(), StringArgumentType.getString(ctx, "name")))))
            .then(Commands.literal("list")
                .executes(ctx -> list(ctx.getSource())))
            .then(Commands.literal("reload-native")
                .executes(ctx -> {
                    String result = DevMode.reload(ctx.getSource().getServer());
                    ctx.getSource().sendSuccess(() -> Component.literal(result), false);
                    return 1;
                }))
            .then(Commands.literal("stats")
                .executes(ctx -> {
                    ctx.getSource().sendSuccess(() -> Component.literal(Bridge.stats()), false);
                    return 1;
                })));
    }

    private static int spawn(CommandSourceStack source, String name) {
        if (!Folks.spawn(source.getServer(), name)) {
            source.sendFailure(Component.literal("A player named " + name + " is already here"));
            return 0;
        }
        source.sendSuccess(() -> Component.literal("Spawned " + name), true);
        return 1;
    }

    private static int despawn(CommandSourceStack source, String name) {
        if (!Folks.despawn(source.getServer(), name)) {
            source.sendFailure(Component.literal("No folk named " + name));
            return 0;
        }
        source.sendSuccess(() -> Component.literal("Despawned " + name), true);
        return 1;
    }

    private static int list(CommandSourceStack source) {
        String names = Folks.names().isEmpty() ? "none" : String.join(", ", Folks.names());
        source.sendSuccess(() -> Component.literal("Folks: " + names), false);
        return Folks.names().size();
    }

    private static void logTickBridgeCost() {
        int calls = 10_000;
        long start = System.nanoTime();
        long sink = 0;
        for (int i = 0; i < calls; i++) {
            sink += dev.monofuel.wayfolk.nim.Wayfolk.pendingReplies();
        }
        long nanos = System.nanoTime() - start;
        LOGGER.info("wayfolk: pendingReplies() costs {} ns per call ({} calls, sink {})",
            nanos / calls, calls, sink);
    }
}
