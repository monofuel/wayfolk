package dev.monofuel.wayfolk.test;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Random;
import java.util.Set;
import java.util.UUID;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.storage.LevelResource;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Automatic bot onboarding with isolated, non-operator fixture players whose
 * UUIDs have the real Mojang (version 4) format. The GameTest server does not
 * authenticate clients, so these fixtures enter through the same normal login
 * and `Folks.onboard` path a real join uses after the authentication gate;
 * the gate itself is only checked to refuse them.
 */
@GameTestHolder("wayfolk_onboarding")
@PrefixGameTestTemplate(false)
public final class OnboardingTests {
    private static final String QUIET = "function update() end";

    private static ServerPlayer human(MinecraftServer server, UUID uuid, String name) {
        var player = new ServerPlayer(server, server.overworld(), new GameProfile(uuid, name));
        server.getPlayerList().placeNewPlayer(new FolkConnection(), player);
        return player;
    }

    /** Disconnects a fixture and logs the same account in again, optionally under a new name. */
    private static ServerPlayer reconnect(MinecraftServer server, ServerPlayer player, String name) {
        server.getPlayerList().remove(player);
        return human(server, player.getUUID(), name);
    }

    /** The player's own bot as native ownership reports it, without assigning one. */
    private static JsonObject state(ServerPlayer player) {
        return JsonParser.parseString(dev.monofuel.wayfolk.nim.Wayfolk.onboardOwner(player.getUUID().toString(),
            player.getGameProfile().getName(), "", "")).getAsJsonObject();
    }

    private static String bot(ServerPlayer player) {
        return state(player).get("bot").getAsString();
    }

    private static String authority(String bot, ServerPlayer player) {
        return dev.monofuel.wayfolk.nim.Wayfolk.authority(bot, player.getUUID().toString());
    }

    private static List<String> ownedBots() {
        return Arrays.stream(dev.monofuel.wayfolk.nim.Wayfolk.ownedBots().split("\n")).filter(s -> !s.isEmpty()).toList();
    }

    private static long present(MinecraftServer server, UUID uuid) {
        return server.getPlayerList().getPlayers().stream().filter(p -> p.getUUID().equals(uuid)).count();
    }

    private static int run(MinecraftServer server, String command) {
        return server.getCommands().performPrefixedCommand(server.createCommandSourceStack(), command);
    }

    private static void quiet(GameTestHelper h, String bot) {
        String error = dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(bot, QUIET);
        h.assertTrue(error.isEmpty(), "policy for " + bot + ": " + error);
    }

    private static boolean hasBlade(FolkPlayer folk, String name) {
        for (ItemStack stack : folk.getInventory().items) {
            if (stack.is(Items.IRON_SWORD) && stack.getHoverName().getString().equals(name)) return true;
        }
        return false;
    }

    @GameTest(template = "empty16", timeoutTicks = 3000, batch = "onboarding")
    public static void humansGetOneDurableBotWithSafeNamesAcrossRetriesReconnectsAndRestart(GameTestHelper h) {
        MinecraftServer server = h.getLevel().getServer();
        Random random = new Random();
        StringBuilder letters = new StringBuilder();
        for (int i = 0; i < 3; i++) letters.append((char) ('a' + random.nextInt(26)));
        String s = letters.toString();
        // Default names: the first four characters of the player name plus "farer".
        String treeBot = "T" + s + "farer", treeBot2 = treeBot + "2";
        String heldName = "U" + s + "farer", heldBot2 = heldName + "2";
        String strayBot = "V" + s + "farer", strayBot2 = strayBot + "2";
        String preBot = "Pre" + s, freshBot = "F" + s + "farer", alias = "Al" + s;
        ServerPlayer[] a = {human(server, UUID.randomUUID(), "t" + s + "form")};
        ServerPlayer b = human(server, UUID.randomUUID(), "t" + s + "zz");
        ServerPlayer holder = human(server, UUID.randomUUID(), heldName);
        ServerPlayer c = human(server, UUID.randomUUID(), "u" + s + "cc");
        ServerPlayer d = human(server, UUID.randomUUID(), "v" + s + "dd");
        ServerPlayer e = human(server, UUID.randomUUID(), "p" + s + "ee");
        ServerPlayer[] f = {human(server, UUID.randomUUID(), "f" + s + "ff")};
        h.assertTrue(a[0].getUUID().version() == 4 && !a[0].createCommandSourceStack().hasPermission(2),
            "fixtures must use the real UUID format without operator permission");
        // An existing unowned bot with its own inventory, and a bot provisioned
        // by hand for one player under a name the default rule would not pick.
        h.assertTrue(Folks.spawn(server, strayBot) && Folks.spawn(server, preBot), "could not spawn the existing bots");
        quiet(h, strayBot);
        quiet(h, preBot);
        ItemStack strayBlade = new ItemStack(Items.IRON_SWORD);
        strayBlade.setHoverName(Component.literal("Stray " + s));
        Folks.get(strayBot).getInventory().setItem(4, strayBlade);
        UUID strayUuid = Folks.get(strayBot).getUUID(), preUuid = Folks.get(preBot).getUUID();
        int folksBefore = Folks.names().size();
        Set<String> ownedBefore = new LinkedHashSet<>(ownedBots());
        List<String> ours = List.of(treeBot, treeBot2, heldBot2, strayBot2, preBot, freshBot);
        UUID[] treeUuid = new UUID[1];

        h.startSequence().thenExecuteAfter(2, () -> {
            h.assertTrue(run(server, "wayfolk owner " + preBot + " " + e.getGameProfile().getName()) == 1, "manual owner not accepted");
        }).thenWaitUntil(() -> h.assertTrue("owner".equals(authority(preBot, e)), "manual owner not saved"))
        .thenExecuteAfter(25, () -> {
            // The normal login handler and the periodic scan both ran for every
            // fixture; none passes the authentication gate, so none got a bot.
            for (ServerPlayer p : List.of(a[0], b, holder, c, d, f[0])) {
                h.assertTrue(!Folks.authenticatedHuman(server, p), "an unauthenticated fixture passed the gate");
                h.assertTrue(bot(p).isEmpty(), "a fixture login provisioned a bot: " + bot(p));
            }
            h.assertTrue(!Folks.authenticatedHuman(server, Folks.get(strayBot)), "a bot passed the gate");
            h.assertTrue(Folks.names().size() == folksBefore, "fixture logins spawned a bot");

            // A new player's bot waits for its durable assignment; repeated
            // joins and a reconnect before the save keep the same pending bot.
            Folks.onboard(server, a[0]);
            JsonObject pending = state(a[0]);
            h.assertTrue(pending.get("bot").getAsString().equals(treeBot) && !pending.get("saved").getAsBoolean(),
                "first assignment is not pending: " + pending);
            h.assertTrue(Folks.get(treeBot) == null && "unowned".equals(authority(treeBot, a[0])), "bot joined before its owner was saved");
            Folks.onboard(server, a[0]);
            a[0] = reconnect(server, a[0], a[0].getGameProfile().getName());
            Folks.onboard(server, a[0]);
            h.assertTrue(bot(a[0]).equals(treeBot), "reconnect before the save changed the bot");
            h.assertTrue(ownedBots().stream().filter(treeBot::equals).count() == 1, "repeated joins queued another assignment");
            for (ServerPlayer p : List.of(b, c, d, e)) Folks.onboard(server, p);
            h.assertTrue(bot(e).equals(preBot) && state(e).get("saved").getAsBoolean(), "the provisioned bot was not reused");
        }).thenWaitUntil(() -> {
            for (String name : List.of(treeBot, treeBot2, heldBot2, strayBot2)) {
                h.assertTrue(Folks.get(name) != null, name + " has not joined");
            }
        }).thenExecute(() -> {
            for (String name : List.of(treeBot, treeBot2, heldBot2, strayBot2)) quiet(h, name);
            h.assertTrue(bot(a[0]).equals(treeBot) && bot(b).equals(treeBot2), "colliding default names were not suffixed");
            h.assertTrue(bot(c).equals(heldBot2), "a human player's name was given to a bot");
            h.assertTrue(bot(d).equals(strayBot2), "an existing unowned bot was reused");
            h.assertTrue(bot(e).equals(preBot) && Folks.get("P" + s + "farer") == null, "the provisioned owner got a second bot");
            var owners = new java.util.LinkedHashMap<String, ServerPlayer>();
            owners.put(treeBot, a[0]); owners.put(treeBot2, b); owners.put(heldBot2, c); owners.put(strayBot2, d); owners.put(preBot, e);
            for (var entry : owners.entrySet()) {
                String name = entry.getKey();
                ServerPlayer owner = entry.getValue();
                h.assertTrue("owner".equals(authority(name, owner)), name + " is not owned by its player");
                h.assertTrue(Folks.get(name).getUUID().equals(Folks.uuidFor(name)) && present(server, Folks.get(name).getUUID()) == 1,
                    name + " is not present exactly once under its stable UUID");
                for (ServerPlayer other : List.of(a[0], b, c, d, e)) {
                    if (other != owner) h.assertTrue("none".equals(authority(name, other)), name + " accepts another player");
                }
            }
            h.assertTrue("unowned".equals(authority(strayBot, d)) && hasBlade(Folks.get(strayBot), "Stray " + s)
                && Folks.get(strayBot).getUUID().equals(strayUuid), "the unowned bot changed");
            h.assertTrue(present(server, holder.getUUID()) == 1 && holder.getGameProfile().getName().equals(heldName), "the human changed");
            Set<String> expected = new LinkedHashSet<>(ownedBefore);
            expected.addAll(List.of(preBot, treeBot, treeBot2, heldBot2, strayBot2));
            h.assertTrue(new LinkedHashSet<>(ownedBots()).equals(expected), "unexpected owned bots: " + ownedBots());
            h.assertTrue(Folks.names().size() == folksBefore + 4, "unexpected bot count " + Folks.names().size());

            // Joining again changes nothing.
            for (ServerPlayer p : List.of(a[0], b, c, d, e)) Folks.onboard(server, p);
            h.assertTrue(new LinkedHashSet<>(ownedBots()).equals(expected), "a repeated join queued an assignment");

            // A failed durable write leaves no owner, bot or saved player behind.
            Folks.onboard(server, f[0]);
            h.assertTrue(bot(f[0]).equals(freshBot), "fresh player has no pending bot");
            JsonObject write = JsonParser.parseString(dev.monofuel.wayfolk.nim.Wayfolk.takeWrite()).getAsJsonObject();
            h.assertTrue(write.has("ack") && write.get("ack").getAsString().startsWith("ownership:")
                && write.get("contents").getAsString().contains(freshBot), "the next write is not the pending assignment: " + write);
            dev.monofuel.wayfolk.nim.Wayfolk.writeCompleted(write.get("ack").getAsString(), false, "injected disk failure");
            h.assertTrue(bot(f[0]).isEmpty() && !ownedBots().contains(freshBot), "a failed save kept the assignment");
        }).thenExecuteAfter(40, () -> {
            h.assertTrue(bot(f[0]).isEmpty() && Folks.get(freshBot) == null, "a failed save produced a bot");
            h.assertTrue(!java.nio.file.Files.exists(server.getWorldPath(LevelResource.PLAYER_DATA_DIR)
                .resolve(Folks.uuidFor(freshBot) + ".dat")), "a failed save left player data");
            // Rejoining retries with the same name; nothing was orphaned.
            f[0] = reconnect(server, f[0], f[0].getGameProfile().getName());
            Folks.onboard(server, f[0]);
            h.assertTrue(bot(f[0]).equals(freshBot), "the retry did not reuse the free name: " + bot(f[0]));
        }).thenWaitUntil(() -> h.assertTrue(Folks.get(freshBot) != null, freshBot + " has not joined"))
        .thenExecute(() -> {
            quiet(h, freshBot);
            h.assertTrue("owner".equals(authority(freshBot, f[0])), "retried bot is not owned");
            FolkPlayer tree = Folks.get(treeBot);
            treeUuid[0] = tree.getUUID();
            ItemStack blade = new ItemStack(Items.IRON_SWORD);
            blade.setHoverName(Component.literal("Tree " + s));
            tree.getInventory().setItem(3, blade);
            tree.chooseName(alias);
            h.assertTrue("".equals(WayfolkTests.lua(treeBot, "memory.set('onboard_marker','kept') return ''")), "marker not set");
        }).thenExecuteAfter(2, () -> {
            // A cold restart restores every owned bot once; the owner then
            // rejoins under a new name and keeps the same bot.
            ReloadCoordinator.stop();
            Folks.despawnAll(server);
            Folks.attach(server);
            ReloadCoordinator.start();
            Folks.restore(server, preBot);
            for (String name : new ArrayList<>(Folks.names())) {
                if (ours.contains(name)) quiet(h, name);
                else Folks.despawn(server, name);  // owned bots left by other runs
            }
            a[0] = reconnect(server, a[0], "t" + s + "new");
            for (ServerPlayer p : List.of(a[0], b, c, d, e, f[0])) Folks.onboard(server, p);
        }).thenExecuteAfter(5, () -> {
            h.assertTrue(bot(a[0]).equals(treeBot) && state(a[0]).get("saved").getAsBoolean(), "renamed owner lost the bot");
            FolkPlayer tree = Folks.get(treeBot);
            h.assertTrue(tree != null && tree.getUUID().equals(treeUuid[0]) && present(server, treeUuid[0]) == 1, "bot not restored once");
            h.assertTrue(tree.getGameProfile().getName().equals(alias) && hasBlade(tree, "Tree " + s), "bot lost its name or inventory");
            h.assertTrue("kept".equals(WayfolkTests.lua(treeBot, "memory.get('onboard_marker')")), "bot lost its memory");
            h.assertTrue("owner".equals(authority(treeBot, a[0])), "renamed owner lost authority");
            for (String name : ours) {
                h.assertTrue(Folks.get(name) != null && present(server, Folks.uuidFor(name)) == 1, name + " not restored exactly once");
            }
            h.assertTrue(Folks.get(preBot).getUUID().equals(preUuid) && "owner".equals(authority(preBot, e)), "provisioned bot changed");
            h.assertTrue(Folks.names().size() == ours.size(), "restart added bots: " + Folks.names());
            Set<String> expected = new LinkedHashSet<>(ownedBefore);
            expected.addAll(ours);
            h.assertTrue(new LinkedHashSet<>(ownedBots()).equals(expected), "restart changed ownership: " + ownedBots());
            for (String name : ours) h.assertTrue(run(server, "wayfolk owner " + name + " clear") == 1, "owner clear not accepted");
        }).thenWaitUntil(() -> {
            for (String name : ours) h.assertTrue(!ownedBots().contains(name), name + " owner clear not saved");
        }).thenExecuteAfter(20, () -> {
            for (String name : ours) Folks.despawn(server, name);
            for (ServerPlayer p : List.of(a[0], b, holder, c, d, e, f[0])) server.getPlayerList().remove(p);
        }).thenSucceed();
    }
}
