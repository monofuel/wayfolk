package dev.monofuel.wayfolk;

import com.destroystokyo.paper.event.server.ServerTickEndEvent;
import com.destroystokyo.paper.event.server.ServerTickStartEvent;
import com.google.gson.JsonParser;
import com.mojang.brigadier.arguments.StringArgumentType;
import com.mojang.brigadier.builder.LiteralArgumentBuilder;
import com.mojang.logging.LogUtils;
import io.papermc.paper.command.brigadier.CommandSourceStack;
import io.papermc.paper.command.brigadier.Commands;
import io.papermc.paper.command.brigadier.argument.ArgumentTypes;
import io.papermc.paper.command.brigadier.argument.resolvers.selector.PlayerSelectorArgumentResolver;
import io.papermc.paper.event.player.AsyncChatEvent;
import io.papermc.paper.plugin.lifecycle.event.types.LifecycleEvents;
import java.nio.file.Path;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import net.kyori.adventure.text.serializer.plain.PlainTextComponentSerializer;
import net.minecraft.core.BlockPos;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import org.bukkit.Bukkit;
import org.bukkit.command.CommandSender;
import org.bukkit.craftbukkit.CraftServer;
import org.bukkit.craftbukkit.CraftWorld;
import org.bukkit.craftbukkit.entity.CraftPlayer;
import org.bukkit.entity.Player;
import org.bukkit.event.EventHandler;
import org.bukkit.event.EventPriority;
import org.bukkit.event.Listener;
import org.bukkit.event.block.BlockBreakEvent;
import org.bukkit.event.block.BlockPlaceEvent;
import org.bukkit.event.player.PlayerJoinEvent;
import org.bukkit.event.server.ServerLoadEvent;
import org.bukkit.plugin.java.JavaPlugin;
import org.slf4j.Logger;

public class Wayfolk extends JavaPlugin implements Listener {
    public static final String MODID = "wayfolk";
    public static final String DEFAULT_FOLK = "Wayfarer";
    private static final Logger LOGGER = LogUtils.getLogger();
    private static volatile Wayfolk instance;
    private static volatile Path gameDirectory = Path.of(".").toAbsolutePath().normalize();
    private boolean started;

    public static Path gameDir() {
        return gameDirectory;
    }

    public static String luaDir() {
        return gameDir().resolve("wayfolk").resolve("lua").toAbsolutePath().toString();
    }

    private MinecraftServer mcServer() {
        return ((CraftServer) getServer()).getServer();
    }

    @Override
    public void onEnable() {
        instance = this;
        gameDirectory = getServer().getWorldContainer().toPath().toAbsolutePath().normalize();
        LOGGER.info("Hello world from wayfolk (Paper 1.21.8)!");
        NativeLoader.load();
        LOGGER.info(dev.monofuel.wayfolk.nim.Wayfolk.helloWorld());
        DevMcp.start();

        getServer().getPluginManager().registerEvents(this, this);
        getLifecycleManager().registerEventHandler(LifecycleEvents.COMMANDS, event ->
            registerCommands(event.registrar()));
    }

    @Override
    public void onDisable() {
        if (!started) return;
        started = false;
        MinecraftServer server = mcServer();
        RemoteBots.stop();
        DevMcp.worldStopped();
        DevApi.stop();
        Voice.stop();
        LOGGER.info("wayfolk: bridge {}", Bridge.stats());
        ReloadCoordinator.stop();
        Folks.despawnAll(server);
        instance = null;
    }

    @EventHandler
    public void onServerLoad(ServerLoadEvent event) {
        if (!started) onServerReady();
    }

    private void onServerReady() {
        started = true;
        MinecraftServer server = mcServer();
        Folks.attach(server);
        ReloadCoordinator.start();
        DevMcp.worldStarted(server);
        if (DevMode.api()) {
            DevApi.start(server);
        }
        logTickBridgeCost();
        Voice.start();
        Folks.restore(server, DEFAULT_FOLK);
        RemoteBots.start(server);
    }

    @EventHandler
    public void onTickStart(ServerTickStartEvent event) {
        if (!started) return;
        BuildingEdits.flush();
    }

    @EventHandler
    public void onTickEnd(ServerTickEndEvent event) {
        if (!started) return;
        MinecraftServer server = mcServer();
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

    @EventHandler(priority = EventPriority.MONITOR)
    public void onPlayerJoin(PlayerJoinEvent event) {
        if (!started) return;
        ServerPlayer player = ((CraftPlayer) event.getPlayer()).getHandle();
        if (player instanceof FolkPlayer) return;
        try {
            String name = player.getGameProfile().getName();
            ReloadCoordinator.playerJoined(player.getId(), name, player.getUUID().toString());
            if (Folks.authenticatedHuman(mcServer(), player)) {
                Folks.onboard(mcServer(), player);
            }
        } catch (RuntimeException e) {
            LOGGER.error("wayfolk: playerJoined failed", e);
        }
    }

    @EventHandler(priority = EventPriority.MONITOR, ignoreCancelled = true)
    public void onAsyncChat(AsyncChatEvent event) {
        if (!started) return;
        Player bukkitPlayer = event.getPlayer();
        String rawText = PlainTextComponentSerializer.plainText().serialize(event.message());
        Bukkit.getScheduler().runTask(this, () -> {
            if (!started || !bukkitPlayer.isOnline()) return;
            ServerPlayer player = ((CraftPlayer) bukkitPlayer).getHandle();
            if (Folks.isFolk(player)) return;
            try {
                String username = player.getGameProfile().getName();
                DevLog.info("chat <" + username + "> " + rawText);
                DevMcp.humanChat(player.getId(), username, rawText);
                ReloadCoordinator.chat(player.getId(), username, rawText, player.getUUID().toString());
            } catch (RuntimeException e) {
                LOGGER.error("wayfolk: chat forwarding failed", e);
            }
        });
    }

    @EventHandler(priority = EventPriority.MONITOR, ignoreCancelled = true)
    public void onBlockBreak(BlockBreakEvent event) {
        if (!started) return;
        ServerLevel level = ((CraftWorld) event.getBlock().getWorld()).getHandle();
        ServerPlayer player = ((CraftPlayer) event.getPlayer()).getHandle();
        BlockPos pos = new BlockPos(event.getBlock().getX(), event.getBlock().getY(), event.getBlock().getZ());
        BuildingEdits.onBreak(level, player, pos);
    }

    @EventHandler(priority = EventPriority.MONITOR, ignoreCancelled = true)
    public void onBlockPlace(BlockPlaceEvent event) {
        if (!started) return;
        ServerLevel level = ((CraftWorld) event.getBlockPlaced().getWorld()).getHandle();
        ServerPlayer player = ((CraftPlayer) event.getPlayer()).getHandle();
        BlockPos pos = new BlockPos(event.getBlockPlaced().getX(), event.getBlockPlaced().getY(), event.getBlockPlaced().getZ());
        BuildingEdits.onPlace(level, player, pos);
    }

    private void registerCommands(Commands commands) {
        commands.register(Commands.literal("wayfolk")
            .then(Commands.literal("pair")
                .then(Commands.argument("code", StringArgumentType.word())
                    .executes(ctx -> pair(ctx.getSource(), StringArgumentType.getString(ctx, "code"), ""))
                    .then(Commands.argument("bot", StringArgumentType.word())
                        .executes(ctx -> pair(ctx.getSource(), StringArgumentType.getString(ctx, "code"),
                            StringArgumentType.getString(ctx, "bot"))))))
            .then(Commands.literal("unpair")
                .executes(ctx -> unpair(ctx.getSource())))
            .then(admin("owner")
                .then(Commands.argument("bot", StringArgumentType.word())
                    .then(Commands.literal("clear")
                        .executes(ctx -> clearOwner(ctx.getSource(), StringArgumentType.getString(ctx, "bot"))))
                    .then(Commands.argument("player", ArgumentTypes.player())
                        .executes(ctx -> {
                            PlayerSelectorArgumentResolver resolver = ctx.getArgument("player", PlayerSelectorArgumentResolver.class);
                            List<Player> resolved = resolver.resolve(ctx.getSource());
                            if (resolved.isEmpty()) {
                                ctx.getSource().getSender().sendPlainMessage("No player matched.");
                                return 0;
                            }
                            return assignOwner(ctx.getSource(), StringArgumentType.getString(ctx, "bot"),
                                ((CraftPlayer) resolved.get(0)).getHandle());
                        }))))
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
                    ctx.getSource().getSender().sendPlainMessage(DevMode.reload(mcServer()));
                    return 1;
                }))
            .then(admin("stats")
                .executes(ctx -> {
                    ctx.getSource().getSender().sendPlainMessage(Bridge.stats());
                    return 1;
                }))
            .build(), "Wayfolk companion controls");
    }

    private static LiteralArgumentBuilder<CommandSourceStack> admin(String name) {
        return Commands.literal(name).requires(source -> source.getSender().isOp());
    }

    private static int pair(CommandSourceStack source, String code, String botName) {
        if (!(source.getSender() instanceof Player bukkitPlayer)) {
            source.getSender().sendPlainMessage("Only players can pair voice sessions.");
            return 0;
        }
        ServerPlayer player = ((CraftPlayer) bukkitPlayer).getHandle();
        if (player instanceof FolkPlayer) {
            source.getSender().sendPlainMessage("Bots cannot pair voice sessions.");
            return 0;
        }
        if (ReloadCoordinator.detached()) {
            source.getSender().sendPlainMessage("Wayfolk is reloading; try again in a moment.");
            return 0;
        }
        var target = JsonParser.parseString(dev.monofuel.wayfolk.nim.Wayfolk.voiceTarget(player.getUUID().toString(),
            botName.isEmpty() ? "" : botIdentity(botName))).getAsJsonObject();
        if (!target.get("ok").getAsBoolean()) {
            source.getSender().sendPlainMessage(target.get("message").getAsString());
            return 0;
        }
        source.getSender().sendPlainMessage(Voice.pair(code, player, target.get("bot").getAsString()));
        return 1;
    }

    private static int unpair(CommandSourceStack source) {
        if (!(source.getSender() instanceof Player bukkitPlayer)) {
            source.getSender().sendPlainMessage("Only players can unpair voice sessions.");
            return 0;
        }
        ServerPlayer player = ((CraftPlayer) bukkitPlayer).getHandle();
        if (player instanceof FolkPlayer) {
            source.getSender().sendPlainMessage("Bots cannot unpair voice sessions.");
            return 0;
        }
        long ended = Voice.unpair(player);
        source.getSender().sendPlainMessage(ended == 0 ? "No voice browsers were paired." : "Ended " + ended + " voice session(s).");
        return (int) ended;
    }

    private static String botIdentity(String name) {
        FolkPlayer folk = Folks.get(name);
        return folk != null ? folk.identityName() : name;
    }

    private static final Map<Long, CommandSender> OWNER_COMMANDS = new HashMap<>();

    static void ownershipResults() {
        for (String json = dev.monofuel.wayfolk.nim.Wayfolk.takeOwnershipResult(); !json.isEmpty();
                json = dev.monofuel.wayfolk.nim.Wayfolk.takeOwnershipResult()) {
            var result = JsonParser.parseString(json).getAsJsonObject();
            CommandSender sender = OWNER_COMMANDS.remove(result.get("ticket").getAsLong());
            String message = result.get("message").getAsString();
            DevLog.info("ownership: " + message);
            if (sender != null) sender.sendPlainMessage(message);
        }
    }

    private static int assignOwner(CommandSourceStack source, String botName, ServerPlayer owner) {
        if (owner instanceof FolkPlayer || ReloadCoordinator.detached()) {
            source.getSender().sendPlainMessage(owner instanceof FolkPlayer ? "Bots cannot own bots." : "Wayfolk is reloading; try again in a moment.");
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
            source.getSender().sendPlainMessage("Wayfolk is reloading; try again in a moment.");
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

    private static int ownerResult(CommandSourceStack source, String json) {
        var result = JsonParser.parseString(json).getAsJsonObject();
        if (result.get("pending").getAsBoolean()) {
            OWNER_COMMANDS.put(result.get("ticket").getAsLong(), source.getSender());
            return 1;
        }
        String message = result.get("message").getAsString();
        source.getSender().sendPlainMessage(message);
        return result.get("ok").getAsBoolean() ? 1 : 0;
    }

    private int spawn(CommandSourceStack source, String name) {
        if (!Folks.spawn(mcServer(), name)) {
            source.getSender().sendPlainMessage("A player named " + name + " is already here");
            return 0;
        }
        source.getSender().sendPlainMessage("Spawned " + name);
        return 1;
    }

    private static int devControl(CommandSourceStack source, String action) {
        source.getSender().sendPlainMessage(DevMcp.control(action));
        return 1;
    }

    private int despawn(CommandSourceStack source, String name) {
        if (!Folks.despawn(mcServer(), name)) {
            source.getSender().sendPlainMessage("No folk named " + name);
            return 0;
        }
        source.getSender().sendPlainMessage("Despawned " + name);
        return 1;
    }

    private static int list(CommandSourceStack source) {
        String names = Folks.names().isEmpty() ? "none" : String.join(", ",
            Folks.names().stream().map(name -> Folks.get(name).getGameProfile().getName()).toList());
        source.getSender().sendPlainMessage("Folks: " + names);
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
