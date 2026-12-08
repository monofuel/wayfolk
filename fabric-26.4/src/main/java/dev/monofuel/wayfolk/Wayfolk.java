package dev.monofuel.wayfolk;

import com.google.gson.JsonParser;
import com.mojang.brigadier.CommandDispatcher;
import com.mojang.brigadier.builder.LiteralArgumentBuilder;
import com.mojang.logging.LogUtils;
import net.fabricmc.api.ModInitializer;
import net.fabricmc.fabric.api.command.v2.CommandRegistrationCallback;
import net.fabricmc.fabric.api.event.lifecycle.v1.ServerLifecycleEvents;
import net.fabricmc.fabric.api.event.lifecycle.v1.ServerTickEvents;
import net.fabricmc.fabric.api.event.player.PlayerBlockBreakEvents;
import net.fabricmc.fabric.api.message.v1.ServerMessageEvents;
import net.fabricmc.fabric.api.networking.v1.ServerPlayConnectionEvents;
import net.fabricmc.loader.api.FabricLoader;
import net.minecraft.commands.CommandSourceStack;
import net.minecraft.commands.Commands;
import net.minecraft.commands.arguments.EntityArgument;
import net.minecraft.commands.arguments.StringArgument;
import net.minecraft.network.chat.Component;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerPlayer;
import org.slf4j.Logger;

public class Wayfolk implements ModInitializer {
    public static final String MODID = "wayfolk";
    public static final String DEFAULT_FOLK = "Wayfarer";
    private static final Logger LOGGER = LogUtils.getLogger();

    public static String luaDir() {
        return FabricLoader.getInstance().getGameDir().resolve("wayfolk").resolve("lua").toAbsolutePath().toString();
    }

    @Override
    public void onInitialize() {
        LOGGER.info("Hello world from wayfolk (Fabric 26.4)!");
        NativeLoader.load();
        LOGGER.info(dev.monofuel.wayfolk.nim.Wayfolk.helloWorld());
        DevMcp.start();

        ServerLifecycleEvents.SERVER_STARTED.register(this::onServerStarted);
        ServerLifecycleEvents.SERVER_STOPPING.register(this::onServerStopping);
        ServerTickEvents.START_SERVER_TICK.register(server -> BuildingEdits.flush());
        ServerTickEvents.END_SERVER_TICK.register(this::onServerTick);
        ServerPlayConnectionEvents.JOIN.register((handler, sender, server) -> onPlayerJoined(handler.player));
        ServerMessageEvents.CHAT_MESSAGE.register((message, sender, params) -> onChat(sender, message.signedContent()));
        CommandRegistrationCallback.EVENT.register((dispatcher, registryAccess, environment) -> onRegisterCommands(dispatcher));
        PlayerBlockBreakEvents.AFTER.register((world, player, pos, state, blockEntity) -> BuildingEdits.onBreak(world, player, pos));
    }

    private void onServerStarted(MinecraftServer server) {
        Folks.attach(server);
        ReloadCoordinator.start();
        DevMcp.worldStarted(server);
        if (DevMode.api()) {
            DevApi.start(server);
        }
        logTickBridgeCost();
        Voice.start();
        if (!(server instanceof net.minecraft.gametest.framework.GameTestServer)) {
            Folks.restore(server, DEFAULT_FOLK);
        }
        RemoteBots.start(server);
    }

    private void onServerStopping(MinecraftServer server) {
        RemoteBots.stop();
        DevMcp.worldStopped();
        DevApi.stop();
        Voice.stop();
        LOGGER.info("wayfolk: bridge {}", Bridge.stats());
        ReloadCoordinator.stop();
        Folks.despawnAll(server);
    }

    private void onServerTick(MinecraftServer server) {
        BuildingEdits.flush();
        try {
            DevMode.tick(server);
            RemoteBots.tick(server);
            Folks.tick(server);
            Voice.tick(server);
            DevMcp.tick(server);
            if (server.getTickCount() % 20 == 0) DevApi.updateStatus();
        } catch (RuntimeException e) {
            DevMcp.failure("server tick", e.getMessage());
            LOGGER.error("wayfolk: tick failed", e);
        }
    }

    private void onPlayerJoined(ServerPlayer player) {
        if (player instanceof FolkPlayer) {
            return;
        }
        try {
            String name = player.getGameProfile().name();
            ReloadCoordinator.playerJoined(player.getId(), name, player.getUUID().toString());
            if (Folks.authenticatedHuman(player.level().getServer(), player)) {
                Folks.onboard(player.level().getServer(), player);
            }
        } catch (RuntimeException e) {
            LOGGER.error("wayfolk: playerJoined failed", e);
        }
    }

    private void onChat(ServerPlayer player, String rawText) {
        if (Folks.isFolk(player)) {
            return;
        }
        try {
            String username = player.getGameProfile().name();
            DevLog.info("chat <" + username + "> " + rawText);
            DevMcp.humanChat(player.getId(), username, rawText);
            ReloadCoordinator.chat(player.getId(), username, rawText, player.getUUID().toString());
        } catch (RuntimeException e) {
            LOGGER.error("wayfolk: chat forwarding failed", e);
        }
    }

    private void onRegisterCommands(CommandDispatcher<CommandSourceStack> dispatcher) {
        // Pairing is open to every authenticated player for their own bot or a
        // bot whose owner allows them; every other subcommand stays operator-only.
        dispatcher.register(Commands.literal("wayfolk")
            .then(Commands.literal("pair")
                .then(Commands.argument("code", StringArgument.word())
                    .executes(ctx -> pair(ctx.getSource(), StringArgument.getString(ctx, "code"), ""))
                    .then(Commands.argument("bot", StringArgument.word())
                        .executes(ctx -> pair(ctx.getSource(), StringArgument.getString(ctx, "code"),
                            StringArgument.getString(ctx, "bot"))))))
            .then(Commands.literal("unpair")
                .executes(ctx -> unpair(ctx.getSource())))
            .then(admin("owner")
                .then(Commands.argument("bot", StringArgument.word())
                    .then(Commands.literal("clear")
                        .executes(ctx -> clearOwner(ctx.getSource(), StringArgument.getString(ctx, "bot"))))
                    .then(Commands.argument("player", EntityArgument.player())
                        .executes(ctx -> assignOwner(ctx.getSource(), StringArgument.getString(ctx, "bot"),
                            EntityArgument.getPlayer(ctx, "player"))))))
            .then(admin("spawn")
                .then(Commands.argument("name", StringArgument.word())
                    .executes(ctx -> spawn(ctx.getSource(), StringArgument.getString(ctx, "name")))))
            .then(admin("despawn")
                .then(Commands.argument("name", StringArgument.word())
                    .executes(ctx -> despawn(ctx.getSource(), StringArgument.getString(ctx, "name")))))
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
        return Commands.literal(name).requires(Commands.hasPermission(
            new net.minecraft.server.permissions.PermissionCheck.Require(net.minecraft.server.permissions.Permissions.COMMANDS_GAMEMASTER)));
    }

    private static int pair(CommandSourceStack source, String code, String botName) throws com.mojang.brigadier.exceptions.CommandSyntaxException {
        ServerPlayer player = source.getPlayerOrException();
        if (player instanceof FolkPlayer) {
            source.sendFailure(Component.literal("Bots cannot pair voice sessions."));
            return 0;
        }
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
        ServerPlayer player = source.getPlayerOrException();
        if (player instanceof FolkPlayer) {
            source.sendFailure(Component.literal("Bots cannot unpair voice sessions."));
            return 0;
        }
        long ended = Voice.unpair(player);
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
            owner.getUUID().toString(), owner.getGameProfile().name());
        return ownerResult(source, result);
    }

    private static int clearOwner(CommandSourceStack source, String botName) {
        if (ReloadCoordinator.detached()) {
            source.sendFailure(Component.literal("Wayfolk is reloading; try again in a moment."));
            return 0;
        }
        String bot = botIdentity(botName);
        String json = dev.monofuel.wayfolk.nim.Wayfolk.clearOwner(bot);
        if (JsonParser.parseString(json).getAsJsonObject().get("ok").getAsBoolean()) {
            long ended = Voice.endBot(bot, "This bot no longer has an owner, so this voice session ended.");
            if (ended > 0) DevLog.info("voice: ended " + ended + " session(s) for " + bot + " after its owner was cleared");
        }
        return ownerResult(source, json);
    }

    private static final java.util.Map<Long, CommandSourceStack> OWNER_COMMANDS = new java.util.HashMap<>();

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
            Folks.names().stream().map(name -> Folks.get(name).getGameProfile().name()).toList());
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
