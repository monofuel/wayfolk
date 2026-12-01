package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.Wayfolk;
import java.util.HashSet;
import java.util.Set;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.PacketSendListener;
import net.minecraft.network.chat.Component;
import net.minecraft.network.protocol.Packet;
import net.minecraft.network.protocol.game.ClientboundSystemChatPacket;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.Container;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Owned-bot lifecycle with isolated bots and clearly tagged, non-operator test
 * players ("wft" names). No real humans or main-world files are involved.
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class OwnedLifecycleTests {
    private static final String QUIET = "function update() end";

    /** A fixture connection that keeps the system chat a test player receives. */
    private static final class Witness extends FolkConnection {
        final java.util.List<String> lines = new java.util.concurrent.CopyOnWriteArrayList<>();
        @Override public void send(Packet<?> packet) { record(packet); }
        @Override public void send(Packet<?> packet, PacketSendListener listener) { record(packet); }
        private void record(Packet<?> packet) {
            if (packet instanceof ClientboundSystemChatPacket chat) lines.add(chat.content().getString());
        }
        boolean saw(String text) { return lines.stream().anyMatch(line -> line.contains(text)); }
    }

    private static ServerPlayer human(MinecraftServer server, String name) {
        return human(server, name, new FolkConnection());
    }

    private static ServerPlayer human(MinecraftServer server, String name, FolkConnection connection) {
        var player = new ServerPlayer(server, server.overworld(), new GameProfile(UUID.randomUUID(), name));
        server.getPlayerList().placeNewPlayer(connection, player);
        return player;
    }

    private static int run(MinecraftServer server, String command) {
        return server.getCommands().performPrefixedCommand(server.createCommandSourceStack(), command);
    }

    private static String authority(String bot, ServerPlayer player) {
        return dev.monofuel.wayfolk.nim.Wayfolk.authority(bot, player.getUUID().toString());
    }

    private static long present(MinecraftServer server, UUID uuid) {
        return server.getPlayerList().getPlayers().stream().filter(p -> p.getUUID().equals(uuid)).count();
    }

    private static void quiet(GameTestHelper h, String bot) {
        String error = dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(bot, QUIET);
        h.assertTrue(error.isEmpty(), "policy for " + bot + ": " + error);
    }

    /** The same shutdown and startup steps as a server restart, using the normal restore. */
    private static void coldRestart(MinecraftServer server, String defaultName) {
        ReloadCoordinator.stop();
        Folks.despawnAll(server);
        Folks.attach(server);
        ReloadCoordinator.start();
        Folks.restore(server, defaultName);
    }

    private static void checkSecond(GameTestHelper h, MinecraftServer server, String second, String alias, UUID uuid, String owner) {
        FolkPlayer folk = Folks.get(second);
        h.assertTrue(folk != null && folk.identityName().equals(second), "owned bot did not return under its identity");
        h.assertTrue(folk.getUUID().equals(uuid) && present(server, uuid) == 1, "owned bot changed UUID or was spawned twice");
        h.assertTrue(folk.getGameProfile().getName().equals(alias), "owned bot lost its chosen name");
        h.assertTrue(folk.getItemBySlot(EquipmentSlot.CHEST).is(Items.IRON_CHESTPLATE), "owned bot lost its armor");
        boolean blade = false;
        for (ItemStack stack : folk.getInventory().items) blade |= stack.is(Items.IRON_SWORD) && stack.getHoverName().getString().equals("R5 Blade");
        h.assertTrue(blade, "owned bot lost its named tool");
        h.assertTrue("kept-second".equals(WayfolkTests.lua(second, "memory.get('r5_marker')")), "owned bot lost its memory");
        h.assertTrue(alias.equals(WayfolkTests.lua(second, "memory.get('display_name')")), "native state lost the chosen name");
        h.assertTrue("owner".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(second, owner)), "owned bot lost its owner");
    }

    @GameTest(template = "empty16", timeoutTicks = 1200, batch = "owned_bot_cold_restore")
    public static void ownedBotsRestoreOnceAcrossColdStartupRenameAndRespawn(GameTestHelper h) {
        MinecraftServer server = h.getLevel().getServer();
        String suffix = Long.toString(System.nanoTime() % 1_000_000, 36);
        // The default name stands in for Wayfarer so earlier runs' saves cannot leak in.
        String first = "Wd" + suffix, second = "Ow" + suffix, alias = "Al" + suffix;
        Set<String> known = new HashSet<>();
        ServerPlayer ownerA = human(server, "wftA" + suffix), ownerB = human(server, "wftB" + suffix);
        h.assertTrue(!ownerA.createCommandSourceStack().hasPermission(2), "test player unexpectedly has operator permission");
        h.assertTrue(Folks.spawn(server, first) && Folks.spawn(server, second), "could not spawn the isolated bots");
        quiet(h, first);
        quiet(h, second);
        UUID firstUuid = Folks.get(first).getUUID(), secondUuid = Folks.get(second).getUUID();
        h.startSequence().thenExecuteAfter(2, () -> {
            FolkPlayer folk = Folks.get(second);
            folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
            ItemStack blade = new ItemStack(Items.IRON_SWORD);
            blade.setHoverName(Component.literal("R5 Blade"));
            folk.getInventory().setItem(3, blade);
            folk.chooseName(alias);
            h.assertTrue("".equals(WayfolkTests.lua(first, "memory.set('r5_marker','kept-first') return ''")), "marker not set");
            h.assertTrue("".equals(WayfolkTests.lua(second, "memory.set('r5_marker','kept-second') return ''")), "marker not set");
            h.assertTrue(run(server, "wayfolk owner " + first + " " + ownerA.getGameProfile().getName()) == 1, "owner A not accepted");
            h.assertTrue(run(server, "wayfolk owner " + alias + " " + ownerB.getGameProfile().getName()) == 1, "owner B not accepted by alias");
        }).thenWaitUntil(() -> {
            h.assertTrue("owner".equals(authority(first, ownerA)), "first owner not saved");
            h.assertTrue("owner".equals(authority(second, ownerB)), "second owner not saved under the stable identity");
        }).thenExecute(() -> {
            String owned = dev.monofuel.wayfolk.nim.Wayfolk.ownedBots();
            h.assertTrue(("\n" + owned + "\n").contains("\n" + first + "\n") && ("\n" + owned + "\n").contains("\n" + second + "\n"),
                "durable owned identities are missing: " + owned);
            coldRestart(server, first);
            // A repeated startup restore must not add another copy of either bot.
            Folks.restore(server, first);
            for (String name : Folks.names()) known.add(name);
            for (String name : known) {
                if (name.equals(first) || name.equals(second)) quiet(h, name);
                else Folks.despawn(server, name);  // owned bots left by other runs; restored, not ours
            }
            h.assertTrue(present(server, firstUuid) == 1 && Folks.get(first).getUUID().equals(firstUuid), "default bot not restored exactly once");
            h.assertTrue(present(server, secondUuid) == 1, "owned bot not restored exactly once");
        }).thenExecuteAfter(2, () -> {
            // Native state is readable once the restored bots have a snapshot.
            h.assertTrue("kept-first".equals(WayfolkTests.lua(first, "memory.get('r5_marker')")),
                "default bot lost its memory: " + WayfolkTests.lua(first, "memory.get('r5_marker')"));
            h.assertTrue("owner".equals(authority(first, ownerA)), "default bot lost its owner");
            checkSecond(h, server, second, alias, secondUuid, ownerB.getUUID().toString());
            // Administrative respawn by the chosen name resolves the original identity.
            h.assertTrue(run(server, "wayfolk despawn " + alias) == 1 && present(server, secondUuid) == 0, "alias despawn failed");
            h.assertTrue(run(server, "wayfolk spawn " + alias) == 1, "alias respawn failed");
            quiet(h, second);
        }).thenExecuteAfter(2, () -> {
            checkSecond(h, server, second, alias, secondUuid, ownerB.getUUID().toString());
            h.assertTrue(run(server, "wayfolk owner " + first + " clear") == 1 && run(server, "wayfolk owner " + second + " clear") == 1,
                "owner clear not accepted");
        }).thenWaitUntil(() -> {
            h.assertTrue("unowned".equals(authority(first, ownerA)) && "unowned".equals(authority(second, ownerB)), "owner clear not saved");
        }).thenExecute(() -> {
            Folks.despawn(server, first);
            Folks.despawn(server, second);
            server.getPlayerList().remove(ownerA);
            server.getPlayerList().remove(ownerB);
        }).thenSucceed();
    }

    /**
     * The default policy without model calls. A chat's route is answered as a
     * task and its action with the next scripted choice, synchronously inside
     * the native chat event, so authority still comes from the server-supplied
     * sender UUID. Other decisions (homestead planning) stay unanswered.
     */
    private static String noModelPolicy() {
        try {
            return java.nio.file.Files.readString(java.nio.file.Path.of(Wayfolk.luaDir()).resolve("policy.lua"))
                + "\ntest_decisions={}\n"
                + "decide=function(key)\n"
                + "  if key:match('^chat_route:') then on_decision(key,'task') return true end\n"
                + "  local planned=key:match('^intent:') and test_decisions[1]\n"
                + "  if planned then table.remove(test_decisions,1); on_decision(key,planned.choice,planned.details) end\n"
                + "  return true\n"
                + "end\n";
        } catch (java.io.IOException e) {
            throw new IllegalStateException("default policy is unavailable", e);
        }
    }

    /** A fixture player's public chat through the server chat entry point, with its scripted interpretation. */
    private static void chat(GameTestHelper h, String bot, ServerPlayer player, String text, String choice, String details) {
        h.assertTrue("".equals(WayfolkTests.lua(bot, "test_decisions[#test_decisions+1]={choice='" + choice + "',details=" + details + "} return ''")),
            "could not script the decision");
        ReloadCoordinator.chat(player.getId(), player.getGameProfile().getName(), text, player.getUUID().toString());
    }

    private static String lastRequest(String bot, String field) {
        return WayfolkTests.lua(bot, "local r=memory.get('requests') or {} local v=r[#r] if not v then return 'none' end return tostring(" + field + ")");
    }

    private static String request(String bot, int index, String field) {
        return WayfolkTests.lua(bot, "local r=memory.get('requests') or {} for _,v in ipairs(r) do if v.id==" + index
            + " then return tostring(" + field + ") end end return 'missing'");
    }

    /** Status, actor and partial counts of the nine copied stopped crafts, in id order. */
    private static String stoppedHistory(String bot) {
        return WayfolkTests.lua(bot, "local s={} for _,v in ipairs(memory.get('requests') or {}) do if v.id>800 and v.id<=809 then "
            + "s[#s+1]=v.status..':'..tostring(v.actor)..':'..v.outputs[1].delivered..'/'..v.outputs[1].carriedAtStop end end return table.concat(s,',')");
    }

    private static String expectedHistory(ServerPlayer delegate) {
        StringBuilder s = new StringBuilder();
        for (int i = 1; i <= 9; i++) s.append(i > 1 ? "," : "").append("parked:").append(delegate.getUUID()).append(':').append(i).append('/').append(i);
        return s.toString();
    }

    @GameTest(template = "empty16", timeoutTicks = 8000, batch = "owned_revoked_craft_receipts")
    public static void revokedBusyCraftKeepsReceiptsWhileOwnerWorkProceedsAcrossReload(GameTestHelper h) {
        WayfolkTests.floor(h);
        MinecraftServer server = h.getLevel().getServer();
        String suffix = Long.toString(System.nanoTime() % 1_000_000, 36);
        BlockPos metalsAt = new BlockPos(5, 1, 3), woodAt = new BlockPos(7, 1, 3), stoneAt = new BlockPos(9, 1, 3);
        for (BlockPos at : new BlockPos[]{metalsAt, woodAt, stoneAt}) h.setBlock(at, Blocks.CHEST);
        ((Container) h.getBlockEntity(metalsAt)).setItem(0, new ItemStack(Items.COAL, 4));
        ((Container) h.getBlockEntity(woodAt)).setItem(0, new ItemStack(Items.STICK, 4));
        // Torch storage has room for exactly eight more, so a sixteen-torch
        // order delivers part of its crafted output and carries the rest.
        Container stone = (Container) h.getBlockEntity(stoneAt);
        stone.setItem(0, new ItemStack(Items.TORCH, 56));
        for (int i = 1; i < stone.getContainerSize(); i++) stone.setItem(i, new ItemStack(Items.COBBLESTONE, 64));
        String bot = WayfolkTests.spawn(h, new BlockPos(5, 1, 4), noModelPolicy());
        Folks.get(bot).getInventory().setItem(0, new ItemStack(Items.TORCH, 4));
        Witness delegateChat = new Witness();
        ServerPlayer owner = human(server, "wftO" + suffix), delegate = human(server, "wftD" + suffix, delegateChat);
        String[] ids = new String[2];
        h.startSequence().thenExecuteAfter(2, () -> {
            WayfolkTests.lua(bot, WayfolkTests.chestRegistration(h, "metals", metalsAt) + WayfolkTests.chestRegistration(h, "wood", woodAt)
                + WayfolkTests.chestRegistration(h, "stone", stoneAt) + "return ''");
            h.assertTrue(run(server, "wayfolk owner " + bot + " " + owner.getGameProfile().getName()) == 1, "owner command not accepted");
        }).thenWaitUntil(() -> h.assertTrue("owner".equals(authority(bot, owner)), "owner not saved"))
        .thenExecute(() -> chat(h, bot, owner, "let " + delegate.getGameProfile().getName() + " give you tasks",
            "grant_commands", "{name='" + delegate.getGameProfile().getName() + "'}"))
        .thenWaitUntil(() -> h.assertTrue("delegate".equals(authority(bot, delegate)), "delegate grant not saved"))
        .thenExecute(() -> chat(h, bot, delegate, "please craft sixteen torches", "craft_items", "{items={{item='torch',count=16}}}"))
        .thenWaitUntil(() -> h.assertTrue(delegate.getUUID().toString().equals(lastRequest(bot, "v.actor")), "the delegate's request was not accepted"))
        .thenExecute(() -> ids[0] = lastRequest(bot, "v.id"))
        .thenWaitUntil(() -> {
            int delivered = Integer.parseInt(request(bot, Integer.parseInt(ids[0]), "v.outputs[1].delivered"));
            h.assertTrue(WayfolkTests.count(bot, Items.TORCH) > 4 || delivered > 0, "the delegate's craft has not produced torches yet");
        }).thenExecute(() -> {
            // Revoke while that crafting job is busy; it finishes its current
            // attempt, then is set aside instead of continuing.
            h.assertTrue(!"parked".equals(request(bot, Integer.parseInt(ids[0]), "v.status")), "request parked before revocation");
            chat(h, bot, owner, "stop taking orders from " + delegate.getGameProfile().getName(),
                "revoke_commands", "{name='" + delegate.getGameProfile().getName() + "'}");
        }).thenWaitUntil(() -> {
            h.assertTrue("none".equals(authority(bot, delegate)), "revocation not saved");
            h.assertTrue("parked".equals(request(bot, Integer.parseInt(ids[0]), "v.status")), "the delegate's craft was not set aside");
            h.assertTrue("true".equals(WayfolkTests.lua(bot, "return tostring(memory.get('__transfer')==nil)")), "a delivery is still pending");
            h.assertTrue(delegateChat.saw("so I've stopped working on 16 torches"), "the delegate was not told truthfully that started work stopped");
        }).thenExecute(() -> {
            int id = Integer.parseInt(ids[0]);
            h.assertTrue("8".equals(request(bot, id, "v.outputs[1].delivered")), "partial delivery receipt changed: " + request(bot, id, "v.outputs[1].delivered"));
            h.assertTrue("8".equals(request(bot, id, "v.outputs[1].carriedAtStop")), "carried crafted output was not reconciled: " + request(bot, id, "v.outputs[1].carriedAtStop"));
            h.assertTrue("0".equals(WayfolkTests.lua(bot, "return tostring(storage.requestedOutstanding('torch'))")), "the stopped craft still reserves torches");
            h.assertTrue(WayfolkTests.count(bot, Items.TORCH) + WayfolkTests.stored(h, stoneAt, Items.TORCH) == 76, "torches were lost or duplicated");
            h.assertTrue(WayfolkTests.stored(h, metalsAt, Items.COAL) + WayfolkTests.count(bot, Items.COAL) == 0
                && WayfolkTests.stored(h, woodAt, Items.STICK) + WayfolkTests.count(bot, Items.STICK) == 0, "wrong torch material use");
            // Nine earlier stopped crafts from the same delegate, copied from this
            // receipt with their own partial counts, join it as unfinished history.
            WayfolkTests.lua(bot, "local r=memory.get('requests') local src for _,v in ipairs(r) do if v.id==" + id + " then src=v end end "
                + "for i=1,9 do local c={} for k,v in pairs(src) do c[k]=v end c.id=800+i c.outputs={{item='torch',count=16,delivered=i,"
                + "craftTarget=src.outputs[1].craftTarget,planDelivered=0,carriedAtStop=i}} r[#r+1]=c end memory.set('requests',r) return ''");
            h.assertTrue(stoppedHistory(bot).equals(expectedHistory(delegate)), "stopped history fixture: " + stoppedHistory(bot));
            ((Container) h.getBlockEntity(woodAt)).setItem(5, new ItemStack(Items.OAK_LOG, 1));
            chat(h, bot, owner, "please craft four oak planks", "craft_items", "{items={{item='oak_planks',count=4}}}");
        }).thenWaitUntil(() -> h.assertTrue(owner.getUUID().toString().equals(lastRequest(bot, "v.actor")), "the owner's new request was not accepted"))
        .thenExecute(() -> {
            ids[1] = lastRequest(bot, "v.id");
            h.assertTrue(!ids[1].equals(ids[0]), "the owner's request reused the stopped request");
        }).thenWaitUntil(() -> h.assertTrue("done".equals(request(bot, Integer.parseInt(ids[1]), "v.status")), "the owner's craft did not finish"))
        .thenExecute(() -> {
            h.assertTrue(WayfolkTests.stored(h, woodAt, Items.OAK_PLANKS) == 4 && WayfolkTests.stored(h, woodAt, Items.OAK_LOG) == 0,
                "the owner's planks were not delivered from the supplied log");
            h.assertTrue(stoppedHistory(bot).equals(expectedHistory(delegate)), "the owner's request retired stopped work: " + stoppedHistory(bot));
            ReloadCoordinator.stop();
            Folks.attach(server);
            ReloadCoordinator.start();
            String error = dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(bot, noModelPolicy());
            h.assertTrue(error.isEmpty(), "cold policy restoration: " + error);
        }).thenExecuteAfter(200, () -> {
            int id = Integer.parseInt(ids[0]);
            h.assertTrue("parked,8,8".equals(request(bot, id, "v.status..','..v.outputs[1].delivered..','..v.outputs[1].carriedAtStop")),
                "the stopped request's record changed across reload");
            h.assertTrue(stoppedHistory(bot).equals(expectedHistory(delegate)), "stopped history changed across reload: " + stoppedHistory(bot));
            h.assertTrue("done".equals(request(bot, Integer.parseInt(ids[1]), "v.status")), "the owner's request changed across reload");
            h.assertTrue("0".equals(WayfolkTests.lua(bot, "return tostring(storage.requestedOutstanding('torch'))")), "the reservation returned after reload");
            h.assertTrue(!WayfolkTests.lua(bot, "local j=memory.get('__job') return tostring(j and j.payload and j.payload.id)").equals(ids[0]),
                "the revoked request was replayed");
            h.assertTrue(WayfolkTests.count(bot, Items.TORCH) + WayfolkTests.stored(h, stoneAt, Items.TORCH) == 76, "torches changed across reload");
            h.assertTrue(WayfolkTests.count(bot, Items.OAK_PLANKS) + WayfolkTests.stored(h, woodAt, Items.OAK_PLANKS) == 4, "planks changed across reload");
            h.assertTrue(run(server, "wayfolk owner " + bot + " clear") == 1, "owner clear not accepted");
        }).thenWaitUntil(() -> h.assertTrue("unowned".equals(authority(bot, owner)), "owner clear not saved"))
        .thenExecute(() -> {
            WayfolkTests.despawn(h, bot);
            server.getPlayerList().remove(owner);
            server.getPlayerList().remove(delegate);
        }).thenSucceed();
    }
}
