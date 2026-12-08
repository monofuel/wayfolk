package dev.monofuel.wayfolk.client;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.Mc26;
import dev.monofuel.wayfolk.NativeLoader;
import dev.monofuel.wayfolk.client.nim.Query;
import dev.monofuel.wayfolk.client.nim.Wayfolk;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.util.ArrayDeque;
import java.util.HexFormat;
import java.util.List;
import java.util.Objects;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CompletionException;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import net.fabricmc.loader.api.FabricLoader;
import net.minecraft.SharedConstants;
import net.minecraft.client.Minecraft;
import net.minecraft.client.gui.screens.inventory.CraftingScreen;
import net.minecraft.client.gui.screens.inventory.FurnaceScreen;
import net.minecraft.client.player.ClientInput;
import net.minecraft.commands.arguments.EntityAnchorArgument;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.entity.player.Input;
import net.minecraft.world.inventory.ContainerInput;
import net.minecraft.world.item.BlockItem;
import net.minecraft.world.level.GameType;
import net.minecraft.world.phys.BlockHitResult;
import net.minecraft.world.phys.HitResult;
import net.minecraft.world.phys.Vec2;
import net.minecraft.world.phys.Vec3;
import static dev.monofuel.wayfolk.client.nim.Wayfolk.*;

/** Client host for the same Nim/Lua engine, isolated from server companions. */
public final class Autopilot {
    public static final Autopilot INSTANCE = new Autopilot();
    private static final int ACTIVITY_LIMIT = 8;
    private final Minecraft mc = Minecraft.getInstance();
    public final PilotControl control = new PilotControl();
    private final ExecutorService io = Executors.newSingleThreadExecutor(r -> {
        var t = new Thread(r, "Wayfolk Autopilot IO");
        t.setDaemon(true);
        return t;
    });
    private CompletableFuture<Void> loading;
    private boolean nativeReady;
    private PilotWorld bridge;
    private PilotCraft craft;
    private PilotContainer container;
    private String actor = "", worldKey = "", policy = "";
    private int entity;
    private long tick;
    private float appliedYaw, appliedPitch;
    private boolean aimed;
    private Path directory;
    private PilotMonitor view = PilotMonitor.empty();
    private final ArrayDeque<String> activity = new ArrayDeque<>();
    private String notice = "Enter a goal, then choose Let AI play.", draft = "";
    private String fault = "";
    private float forward, strafe;
    private boolean jumping, sneaking;

    private Autopilot() {}

    public String notice() { return notice; }
    public String draft() { return draft; }
    public String context() { return worldKey; }

    boolean aimAt(Vec3 target) {
        if (!control.controlling() || mc.player == null) return false;
        mc.player.lookAt(EntityAnchorArgument.Anchor.EYES, target);
        appliedYaw = mc.player.getYRot();
        appliedPitch = mc.player.getXRot();
        aimed = true;
        return true;
    }

    public void draft(String value) { draft = value; }
    PilotMonitor view() { return view; }
    List<String> recentActivity() { return List.copyOf(activity); }
    public boolean ready() { return nativeReady && !actor.isEmpty(); }

    public String phase() {
        if (!fault.isEmpty()) return "blocked";
        var task = view.task();
        return task != null ? task.phase() : "manual";
    }

    public String detail() {
        if (!fault.isEmpty()) return fault;
        var task = view.task();
        return task != null ? task.detail() : notice;
    }

    public String goal() {
        var task = view.task();
        return task != null ? task.goal() : "No task yet";
    }

    private static String hash(String s) {
        try {
            return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(s.getBytes(StandardCharsets.UTF_8))).substring(0, 24);
        } catch (java.security.NoSuchAlgorithmException e) {
            throw new IllegalStateException(e);
        }
    }

    private void initialize() {
        if (loading != null) return;
        notice = "Loading the isolated Autopilot engine…";
        loading = CompletableFuture.runAsync(() -> {
            try {
                directory = FabricLoader.getInstance().getGameDir().resolve("wayfolk/autopilot").toAbsolutePath().normalize();
                Wayfolk.load(NativeLoader.extract("libwayfolk_autopilot.so").toString());
                try (var stream = Autopilot.class.getResourceAsStream("/assets/wayfolk/autopilot.lua")) {
                    if (stream == null) throw new IOException("Autopilot policy is missing from the JAR");
                    policy = new String(stream.readAllBytes(), StandardCharsets.UTF_8);
                }
            } catch (IOException e) {
                throw new CompletionException(e);
            }
        }, io);
    }

    public void open() {
        initialize();
        mc.gui.setScreen(new AutopilotScreen());
    }

    private void recordActivity(String line) {
        if (line.isBlank()) return;
        activity.addFirst(line);
        if (activity.size() > ACTIVITY_LIMIT) activity.removeLast();
    }

    private void refresh() {
        var latest = PilotMonitor.read(Wayfolk.pilotView(actor));
        Wayfolk.pilotCheckpoint(actor);
        var previousTask = view.task();
        var nextTask = latest.task();
        if (nextTask != null) {
            boolean newTask = previousTask == null || previousTask.id() != nextTask.id();
            if (newTask) activity.clear();
            if (newTask || !Objects.equals(previousTask.phase(), nextTask.phase())
                    || !Objects.equals(previousTask.detail(), nextTask.detail())) {
                recordActivity(nextTask.detail());
            }
        }
        view = latest;
    }

    public void disconnected() {
        if (!ready()) return;
        pause("Disconnected. Your task is saved; Resume explicitly after joining.");
        Wayfolk.removeFolk(actor);
        actor = "";
        worldKey = "";
        writePending();
        activity.clear();
        view = PilotMonitor.empty();
        try {
            io.submit(() -> {}).get(1, TimeUnit.SECONDS);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } catch (ExecutionException | TimeoutException e) {
            notice = "The last checkpoint write is still pending.";
        }
    }

    public void submit(String goal) {
        if (!ready()) { notice = "Autopilot is still loading. Your goal stays in the draft."; return; }
        if (goal.isBlank()) { notice = "Enter a goal first."; return; }
        if (mc.gameMode.getPlayerMode() != GameType.SURVIVAL) { notice = "Autopilot V1 currently requires Survival mode."; return; }
        if (!recoverExplicitly()) return;
        pause("Replacing the current goal.");
        bridge.snapshot(++tick);
        control.handOver();
        String result = Wayfolk.pilotControl(actor, "goal", goal.strip());
        if (!result.equals("ok")) { pause(result); notice = result; return; }
        draft = goal;
        refresh();
        mc.gui.setScreen(new AutopilotOverlayScreen());
    }

    public void resume() {
        if (!ready()) return;
        if (!recoverExplicitly()) return;
        bridge.snapshot(++tick);
        control.handOver();
        String result = Wayfolk.pilotControl(actor, "resume", "");
        if (!result.equals("ok")) { pause(result); notice = result; return; }
        refresh();
        mc.gui.setScreen(new AutopilotOverlayScreen());
    }

    public void takeControl() {
        pause("You took control. Your task is saved.");
        mc.execute(() -> {
            var screen = mc.gui.screen();
            if (screen instanceof AutopilotScreen || screen instanceof AutopilotOverlayScreen) mc.gui.setScreen(null);
        });
    }

    public void pause(String why) {
        boolean was = control.controlling();
        control.takeOver();
        forward = strafe = 0;
        jumping = sneaking = false;
        aimed = false;
        if (was && mc.player != null) {
            mc.player.setSprinting(false);
            if (mc.gameMode != null) mc.gameMode.stopDestroyBlock();
        }
        if (ready()) {
            Wayfolk.pilotControl(actor, "pause", why);
            if (craft != null) {
                Wayfolk.queryResult(craft.id(), craft.actor(), PilotWorld.error("You took control during crafting. Check the grid before resuming.").toString());
                craft = null;
            }
            if (container != null) {
                Wayfolk.queryResult(container.id(), container.actor(), PilotWorld.error("You took control during a furnace interaction. Its receipt is retained.").toString());
                container = null;
            }
            refresh();
        }
        notice = why;
    }

    private boolean recoverExplicitly() {
        if (fault.isEmpty()) return true;
        String error = Wayfolk.setPolicy(actor, policy);
        if (!error.isEmpty()) return false;
        fault = "";
        return true;
    }

    public void failSafely(Throwable error) {
        control.takeOver();
        forward = strafe = 0;
        jumping = sneaking = false;
        aimed = false;
        if (mc.gameMode != null) mc.gameMode.stopDestroyBlock();
        fault = "Autopilot stopped safely before it could confirm the next action. Your task is retained; Resume rechecks it.";
        notice = fault;
        recordActivity(fault);
        com.mojang.logging.LogUtils.getLogger().error("Autopilot action stopped", error);
    }

    public void cancel() { pause("Task cancelled."); if (ready()) { Wayfolk.pilotControl(actor, "cancel", ""); refresh(); } }
    public void remember(String text) { if (ready()) { notice = Wayfolk.pilotControl(actor, "remember", text); refresh(); } }
    public void forget(int index) { if (ready()) { notice = Wayfolk.pilotControl(actor, "forget", Integer.toString(index)); refresh(); } }
    public void editNote(int index, String text) { if (ready()) { notice = Wayfolk.pilotControl(actor, "edit", index + "\n" + text); refresh(); } }

    public void transcript(String text) {
        draft = text;
        notice = "Voice draft ready. Review it and choose Let AI play.";
        if (!(mc.gui.screen() instanceof AutopilotScreen)) open();
    }

    private void writePending() {
        for (int i = 0; i < 16 && Wayfolk.pendingWrites() > 0; i++) {
            var write = JsonParser.parseString(Wayfolk.takeWrite()).getAsJsonObject();
            Path path = Path.of(write.get("path").getAsString()).toAbsolutePath().normalize();
            if (!path.startsWith(directory)) throw new IllegalStateException("Autopilot write escaped its data directory");
            String contents = write.get("contents").getAsString();
            io.execute(() -> {
                try {
                    Files.createDirectories(path.getParent());
                    Path temporary = Files.createTempFile(path.getParent(), ".pilot-", ".tmp");
                    Files.writeString(temporary, contents, StandardCharsets.UTF_8);
                    Files.move(temporary, path, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
                } catch (IOException e) {
                    mc.execute(() -> notice = "Autopilot could not save its notes. Keep this session open until storage is available.");
                }
            });
        }
    }

    public void beforeTick() {}

    public void tick() {
        if (loading == null) return;
        if (!nativeReady) {
            if (!loading.isDone()) return;
            try {
                loading.join();
                Wayfolk.start(directory.resolve("lua").toString());
                Wayfolk.setMinecraftVersion(SharedConstants.getCurrentVersion().name());
                nativeReady = true;
                bridge = new PilotWorld(mc);
                bridge.bind();
                notice = "Autopilot ready. You have control.";
            } catch (CompletionException | LinkageError e) {
                notice = "Autopilot could not load: " + e.getCause();
                return;
            }
        }
        if (mc.player == null || mc.level == null || mc.gameMode == null) {
            disconnected();
            return;
        }
        String server = mc.getCurrentServer() != null ? mc.getCurrentServer().ip
            : mc.getSingleplayerServer() != null ? "local:" + mc.getSingleplayerServer().getWorldData().getLevelName() : "unknown";
        String key = server + "|" + mc.level.dimension().identifier() + "|" + mc.player.getUUID();
        if (!key.equals(worldKey) || mc.player.getId() != entity || actor.isEmpty()) {
            if (!actor.isEmpty()) { pause("World or player changed. You have control."); Wayfolk.removeFolk(actor); writePending(); }
            activity.clear();
            view = PilotMonitor.empty();
            worldKey = key;
            entity = mc.player.getId();
            actor = "Pilot_" + hash(key);
            Wayfolk.addFolk(actor, entity);
            String error = Wayfolk.setPolicy(actor, policy);
            if (!error.isEmpty()) { notice = "Autopilot policy could not load: " + error; actor = ""; return; }
            bridge.snapshot(++tick);
            Wayfolk.tick();
            pause("You have control. Choose a goal or Resume.");
        }
        var currentScreen = mc.gui.screen();
        boolean ownedMenu = craft != null && craft.ownsScreen && currentScreen instanceof CraftingScreen
            || container != null && container.ownsScreen && currentScreen instanceof FurnaceScreen;
        if (control.controlling() && (!mc.player.isAlive() || mc.isPaused() || mc.player.getHealth() < 6 || mc.gameMode.getPlayerMode() != GameType.SURVIVAL)) {
            pause("Autopilot paused for safety. You have control.");
        }
        boolean pilotUi = currentScreen instanceof AutopilotScreen || currentScreen instanceof AutopilotOverlayScreen;
        if (control.controlling() && currentScreen != null && !ownedMenu && !pilotUi) pause("A screen is open. You have control.");
        if (control.controlling() && currentScreen == null) mc.gui.setScreen(new AutopilotOverlayScreen());
        bridge.snapshot(++tick);
        if (craft != null && control.controlling()) {
            JsonObject result = craft.tick(tick);
            if (result != null) {
                Wayfolk.queryResult(craft.id(), craft.actor(), result.toString());
                if (result.get("ok").getAsBoolean()) {
                    recordActivity("Crafted " + result.get("count").getAsInt() + " × " + craft.output().replace('_', ' ') + ".");
                }
                craft = null;
            }
            bridge.snapshot(tick);
        }
        if (container != null && control.controlling()) {
            JsonObject result = container.tick(tick);
            if (result != null) { Wayfolk.queryResult(container.id(), container.actor(), result.toString()); container = null; }
            bridge.snapshot(tick);
        }
        for (int i = 0; i < 2 && Wayfolk.pendingQueries() > 0; i++) {
            try (Query q = Wayfolk.takeQuery()) {
                String result;
                if (!control.controlling()) result = PilotWorld.error("Autopilot is paused; no action was issued.").toString();
                else if (q.getKind().equals("craft")) {
                    if (craft != null || container != null) result = PilotWorld.error("A menu interaction is already pending.").toString();
                    else { craft = new PilotCraft(mc, q.getId(), q.getFolk(), JsonParser.parseString(q.getName()).getAsJsonObject(), tick); continue; }
                } else if (q.getKind().equals("interact")) {
                    if (craft != null || container != null) result = PilotWorld.error("A menu interaction is already pending.").toString();
                    else { container = new PilotContainer(mc, q.getId(), q.getFolk(), JsonParser.parseString(q.getName()).getAsJsonObject(), tick); continue; }
                } else result = bridge.query(q.getKind(), q.getName(), (int) q.getRadius());
                Wayfolk.queryResult(q.getId(), q.getFolk(), result);
            } catch (RuntimeException e) {
                pause("The observation changed unexpectedly. Your goal is retained; Resume to recheck.");
            }
        }
        Wayfolk.tick();
        var signals = JsonParser.parseString(Wayfolk.devSignals()).getAsJsonObject();
        if (control.controlling() && signals.has(actor) && signals.getAsJsonObject(actor).has("runtime_failure")) {
            failSafely(new IllegalStateException("Autopilot policy execution failed"));
        }
        for (int i = 0; i < 16 && Wayfolk.pendingLogs() > 0; i++) com.mojang.logging.LogUtils.getLogger().debug("Autopilot: {}", Wayfolk.takeLog());
        refresh();
        if (control.controlling() && (phase().equals("done") || phase().equals("blocked") || phase().equals("cancelled"))) {
            String detail = detail();
            control.takeOver();
            forward = strafe = 0;
            jumping = sneaking = false;
            mc.gameMode.stopDestroyBlock();
            notice = detail;
        }
        if (control.controlling()) apply();
        writePending();
    }

    private void apply() {
        var p = mc.player;
        var a = bridge.actions;
        forward = a.getFloat((int) ACTION_FORWARD);
        strafe = a.getFloat((int) ACTION_STRAFE);
        jumping = a.get((int) ACTION_JUMP) != 0;
        sneaking = a.get((int) ACTION_SNEAK) != 0;
        if (craft != null || container != null) { forward = strafe = 0; jumping = sneaking = false; }
        appliedYaw = a.getFloat((int) ACTION_YAW);
        appliedPitch = a.getFloat((int) ACTION_PITCH);
        if (!Float.isFinite(appliedYaw) || !Float.isFinite(appliedPitch)) { pause("Autopilot returned an invalid view direction."); return; }
        p.setYRot(appliedYaw);
        p.setXRot(appliedPitch);
        aimed = true;
        p.setSprinting(false);
        int slot = a.get((int) ACTION_SELECT_SLOT);
        if (slot >= 0 && slot < 9) p.getInventory().setSelectedSlot(slot);
        int from = a.get((int) ACTION_SWAP_FROM), to = a.get((int) ACTION_SWAP_TO);
        if (craft == null && container == null && from >= 0 && from < 36 && to >= 0 && to < 9 && p.containerMenu == p.inventoryMenu) {
            var source = p.getInventory().getItem(from);
            var destination = p.getInventory().getItem(to);
            if (!PilotWorld.custom(source) && !PilotWorld.custom(destination)) {
                mc.gameMode.handleContainerInput(0, from < 9 ? 36 + from : from, to, ContainerInput.SWAP, p);
            }
        }
        var hit = p.pick(Math.min(4.5, p.blockInteractionRange()), 1, false);
        if (craft == null && container == null && a.get((int) ACTION_MINE) != 0 && hit instanceof BlockHitResult block && hit.getType() == HitResult.Type.BLOCK) {
            mc.gameMode.continueDestroyBlock(block.getBlockPos(), block.getDirection());
            Mc26.swingHand(p, InteractionHand.MAIN_HAND);
        } else {
            mc.gameMode.stopDestroyBlock();
        }
        if (craft == null && container == null && a.get((int) ACTION_USE) != 0 && hit instanceof BlockHitResult block && hit.getType() == HitResult.Type.BLOCK) {
            var held = p.getMainHandItem();
            if (!PilotWorld.custom(held) && held.getItem() instanceof BlockItem) {
                mc.gameMode.useItemOn(p, InteractionHand.MAIN_HAND, block);
                Mc26.swingHand(p, InteractionHand.MAIN_HAND);
            }
        }
    }

    public void movement(ClientInput input) {
        if (!control.controlling()) return;
        input.keyPresses = new Input(forward > 0, forward < 0, strafe > 0, strafe < 0, jumping, sneaking, false);
        input.moveVector = new Vec2(strafe, forward);
    }
}
