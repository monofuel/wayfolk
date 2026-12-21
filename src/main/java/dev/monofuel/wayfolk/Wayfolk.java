package dev.monofuel.wayfolk;

import com.mojang.brigadier.arguments.StringArgumentType;
import com.mojang.brigadier.builder.LiteralArgumentBuilder;
import com.google.gson.JsonParser;
import net.minecraft.commands.arguments.EntityArgument;
import net.minecraft.server.level.ServerPlayer;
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
        HostileSpawns.register();
        NativeLoader.load();
        LOGGER.info(dev.monofuel.wayfolk.nim.Wayfolk.helloWorld());
        DevMcp.start();
        MinecraftForge.EVENT_BUS.register(this);
    }

    @SubscribeEvent
    public void onServerStarted(ServerStartedEvent event) {
        Folks.attach(event.getServer());
        ReloadCoordinator.start();
        DevMcp.worldStarted(event.getServer());
        if (DevMode.api()) {
            DevApi.start(event.getServer());
        }
        logTickBridgeCost();
        Voice.start();
        if (!(event.getServer() instanceof net.minecraft.gametest.framework.GameTestServer)) {
            Folks.restore(event.getServer(), DEFAULT_FOLK);
        }
        RemoteBots.start(event.getServer());
    }

    @SubscribeEvent
    public void onServerStopping(ServerStoppingEvent event) {
        RemoteBots.stop();
        DevMcp.worldStopped();
        DevApi.stop();
        Voice.stop();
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
            RemoteBots.tick(event.getServer());
            Folks.tick(event.getServer());
            Voice.tick(event.getServer());
            DevMcp.tick(event.getServer());
            if (event.getServer().getTickCount() % 20 == 0) DevApi.updateStatus();
        } catch (RuntimeException e) {
            DevMcp.failure("server tick", e.getMessage());
            LOGGER.error("wayfolk: tick failed", e);
        }
    }

    @SubscribeEvent
    public void onPlayerJoined(PlayerEvent.PlayerLoggedInEvent event) {
        if (event.getEntity() instanceof FolkPlayer) {
            return;
        }
        try {
            ReloadCoordinator.playerJoined(event.getEntity().getId(),
                event.getEntity().getGameProfile().getName(), event.getEntity().getUUID().toString());
            if (event.getEntity() instanceof ServerPlayer player && Folks.authenticatedHuman(player.server, player)) {
                Folks.onboard(player.server, player);
            }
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
            DevMcp.humanChat(event.getPlayer().getId(), event.getUsername(), event.getRawText());
            var botNames = Folks.names();
            if (botNames.size() == 1) {
                String id = botNames.iterator().next();
                FolkPlayer targetFolk = Folks.get(id);
                Folks.markThinking(event.getPlayer().server, event.getPlayer().getUUID(), id,
                    targetFolk != null ? targetFolk.getGameProfile().getName() : id);
            } else {
                String low = event.getRawText().toLowerCase(java.util.Locale.ROOT);
                for (String id : botNames) {
                    FolkPlayer targetFolk = Folks.get(id);
                    String disp = targetFolk != null ? targetFolk.getGameProfile().getName() : id;
                    if (low.contains(id.toLowerCase(java.util.Locale.ROOT)) || low.contains(disp.toLowerCase(java.util.Locale.ROOT))) {
                        Folks.markThinking(event.getPlayer().server, event.getPlayer().getUUID(), id, disp);
                        break;
                    }
                }
            }
            ReloadCoordinator.chat(event.getPlayer().getId(), event.getUsername(), event.getRawText(), event.getPlayer().getUUID().toString());
        } catch (RuntimeException e) {
            LOGGER.error("wayfolk: chat forwarding failed", e);
        }
    }

    @SubscribeEvent
    public void onRegisterCommands(RegisterCommandsEvent event) {
        // Pairing is open to every authenticated player for their own bot or a
        // bot whose owner allows them; every other subcommand stays operator-only.
        event.getDispatcher().register(Commands.literal("wayfolk")
            .then(Commands.literal("pair")
                .requires(source -> source.getEntity() instanceof ServerPlayer player && !(player instanceof FolkPlayer))
                .then(Commands.argument("code", StringArgumentType.word())
                    .executes(ctx -> pair(ctx.getSource(), StringArgumentType.getString(ctx, "code"), ""))
                    .then(Commands.argument("bot", StringArgumentType.word())
                        .executes(ctx -> pair(ctx.getSource(), StringArgumentType.getString(ctx, "code"),
                            StringArgumentType.getString(ctx, "bot"))))))
            .then(Commands.literal("unpair")
                .requires(source -> source.getEntity() instanceof ServerPlayer player && !(player instanceof FolkPlayer))
                .executes(ctx -> unpair(ctx.getSource())))
            .then(admin("owner")
                .then(Commands.argument("bot", StringArgumentType.word())
                    .then(Commands.literal("clear")
                        .executes(ctx -> clearOwner(ctx.getSource(), StringArgumentType.getString(ctx, "bot"))))
                    .then(Commands.argument("player", EntityArgument.player())
                        .executes(ctx -> assignOwner(ctx.getSource(), StringArgumentType.getString(ctx, "bot"),
                            EntityArgument.getPlayer(ctx, "player"))))))
            .then(admin("spawn")
                .then(Commands.argument("name", StringArgumentType.word())
                    .executes(ctx -> spawn(ctx.getSource(), StringArgumentType.getString(ctx, "name")))))
            .then(admin("despawn")
                .then(Commands.argument("name", StringArgumentType.word())
                    .executes(ctx -> despawn(ctx.getSource(), StringArgumentType.getString(ctx, "name")))))
            .then(admin("list")
                .executes(ctx -> list(ctx.getSource())))
            .then(admin("dev")
                .then(Commands.literal("status").executes(ctx -> devControl(ctx.getSource(), "status")))
                .then(Commands.literal("pause").executes(ctx -> devControl(ctx.getSource(), "pause")))
                .then(Commands.literal("resume").executes(ctx -> devControl(ctx.getSource(), "resume"))))
            .then(admin("reload-native")
                .executes(ctx -> {
                    String result = DevMode.reload(ctx.getSource().getServer());
                    ctx.getSource().sendSuccess(() -> Component.literal(result), false);
                    return 1;
                }))
            .then(admin("stats")
                .executes(ctx -> {
                    ctx.getSource().sendSuccess(() -> Component.literal(Bridge.stats()), false);
                    return 1;
                })));
    }

    private static LiteralArgumentBuilder<CommandSourceStack> admin(String name) {
        return Commands.literal(name).requires(source -> source.hasPermission(2));
    }

    private static int pair(CommandSourceStack source, String code, String botName) throws com.mojang.brigadier.exceptions.CommandSyntaxException {
        ServerPlayer player = source.getPlayerOrException();
        if (ReloadCoordinator.detached()) {
            source.sendFailure(Component.literal("Wayfolk is reloading; try again in a moment."));
            return 0;
        }
        var target = JsonParser.parseString(dev.monofuel.wayfolk.nim.Wayfolk.voiceTarget(player.getUUID().toString(),
            botName.isEmpty() ? "" : botIdentity(botName))).getAsJsonObject();
        if (!target.get("ok").getAsBoolean()) {
            source.sendFailure(Component.literal(target.get("message").getAsString()));
            return 0;
        }
        String message = Voice.pair(code, player, target.get("bot").getAsString());
        source.sendSuccess(() -> Component.literal(message), false);
        return 1;
    }

    private static int unpair(CommandSourceStack source) throws com.mojang.brigadier.exceptions.CommandSyntaxException {
        long ended = Voice.unpair(source.getPlayerOrException());
        source.sendSuccess(() -> Component.literal(ended == 0 ? "No voice browsers were paired." : "Ended " + ended + " voice session(s)."), false);
        return (int) ended;
    }

    private static String botIdentity(String name) {
        FolkPlayer folk = Folks.get(name);
        return folk != null ? folk.identityName() : name;
    }

    private static int assignOwner(CommandSourceStack source, String botName, ServerPlayer owner) {
        if (owner instanceof FolkPlayer || ReloadCoordinator.detached()) {
            source.sendFailure(Component.literal(owner instanceof FolkPlayer ? "Bots cannot own bots." : "Wayfolk is reloading; try again in a moment."));
            return 0;
        }
        String bot = botIdentity(botName);
        FolkPlayer folk = Folks.get(bot);
        String result = dev.monofuel.wayfolk.nim.Wayfolk.assignOwner(bot, folk != null ? folk.getUUID().toString() : "",
            owner.getUUID().toString(), owner.getGameProfile().getName());
        return ownerResult(source, result);
    }

    private static int clearOwner(CommandSourceStack source, String botName) {
        if (ReloadCoordinator.detached()) {
            source.sendFailure(Component.literal("Wayfolk is reloading; try again in a moment."));
            return 0;
        }
        String bot = botIdentity(botName);
        String json = dev.monofuel.wayfolk.nim.Wayfolk.clearOwner(bot);
        // Voice needs an owner or delegate, so clearing revokes paired browsers
        // at once rather than leaving them on an open, unowned bot.
        if (JsonParser.parseString(json).getAsJsonObject().get("ok").getAsBoolean()) {
            long ended = Voice.endBot(bot, "This bot no longer has an owner, so this voice session ended.");
            if (ended > 0) DevLog.info("voice: ended " + ended + " session(s) for " + bot + " after its owner was cleared");
        }
        return ownerResult(source, json);
    }

    private static final java.util.Map<Long, CommandSourceStack> OWNER_COMMANDS = new java.util.HashMap<>();

    /** Reports ownership commands whose durable write has finished. */
    static void ownershipResults() {
        for (String json = dev.monofuel.wayfolk.nim.Wayfolk.takeOwnershipResult(); !json.isEmpty();
                json = dev.monofuel.wayfolk.nim.Wayfolk.takeOwnershipResult()) {
            var result = JsonParser.parseString(json).getAsJsonObject();
            CommandSourceStack source = OWNER_COMMANDS.remove(result.get("ticket").getAsLong());
            String message = result.get("message").getAsString();
            DevLog.info("ownership: " + message);
            if (source == null) continue;
            if (result.get("ok").getAsBoolean()) source.sendSuccess(() -> Component.literal(message), true);
            else source.sendFailure(Component.literal(message));
        }
    }

    private static int ownerResult(CommandSourceStack source, String json) {
        var result = JsonParser.parseString(json).getAsJsonObject();
        if (result.get("pending").getAsBoolean()) {
            OWNER_COMMANDS.put(result.get("ticket").getAsLong(), source);
            return 1;
        }
        String message = result.get("message").getAsString();
        if (!result.get("ok").getAsBoolean()) {
            source.sendFailure(Component.literal(message));
            return 0;
        }
        source.sendSuccess(() -> Component.literal(message), true);
        return 1;
    }

    private static int spawn(CommandSourceStack source, String name) {
        if (!Folks.spawn(source.getServer(), name)) {
            source.sendFailure(Component.literal("A player named " + name + " is already here"));
            return 0;
        }
        source.sendSuccess(() -> Component.literal("Spawned " + name), true);
        return 1;
    }

    private static int devControl(CommandSourceStack source, String action) {
        source.sendSuccess(() -> Component.literal(DevMcp.control(action)), false);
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
        String names = Folks.names().isEmpty() ? "none" : String.join(", ",
            Folks.names().stream().map(name -> Folks.get(name).getGameProfile().getName()).toList());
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
