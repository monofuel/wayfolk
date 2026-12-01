package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import java.util.UUID;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_owner_presence")
@PrefixGameTestTemplate(false)
public final class OwnerPresenceTests {
    private static ServerPlayer human(MinecraftServer server, UUID uuid, String name) {
        ServerPlayer player = new ServerPlayer(server, server.overworld(), new GameProfile(uuid, name));
        server.getPlayerList().placeNewPlayer(new FolkConnection(), player);
        return player;
    }

    private static void quiet(GameTestHelper h, String name) {
        h.assertTrue(dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name, "function update() end").isEmpty(), "fixture policy failed");
    }

    @GameTest(template="empty16", timeoutTicks=300)
    public static void selectedBotTracksOwnerUuidAndKeepsSavedIdentityAndItems(GameTestHelper h) {
        MinecraftServer server = h.getLevel().getServer();
        String suffix = Long.toString(System.nanoTime() % 1_000_000, 36);
        String bot = "Op" + suffix, always = "Aw" + suffix;
        UUID account = UUID.randomUUID();
        ServerPlayer[] owner = {human(server, account, "wftOwn" + suffix)};
        ServerPlayer otherOwner = human(server, UUID.randomUUID(), "wftElse" + suffix);
        ServerPlayer[] impostor = new ServerPlayer[1];
        String prior = System.getProperty("wayfolk.ownerOnlineOnly");
        System.setProperty("wayfolk.ownerOnlineOnly", bot);
        h.assertTrue(Folks.spawn(server, bot) && Folks.spawn(server, always), "fixture bots failed to join");
        quiet(h, bot); quiet(h, always);
        UUID botUuid = Folks.get(bot).getUUID();
        ItemStack blade = new ItemStack(Items.IRON_SWORD);
        blade.setHoverName(Component.literal("Presence blade"));
        Folks.get(bot).getInventory().setItem(3, blade);
        h.startSequence().thenExecuteAfter(2, () -> {
            h.assertTrue(WayfolkTests.lua(bot, "memory.set('presence_marker','kept') return ''").isEmpty(), "fixture memory was not initialized");
            server.getCommands().performPrefixedCommand(server.createCommandSourceStack(), "wayfolk owner " + bot + " " + owner[0].getGameProfile().getName());
            server.getCommands().performPrefixedCommand(server.createCommandSourceStack(), "wayfolk owner " + always + " " + otherOwner.getGameProfile().getName());
        }).thenWaitUntil(() -> {
            h.assertTrue("owner".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(bot, account.toString())), "owner save pending");
            h.assertTrue("owner".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(always, otherOwner.getUUID().toString())), "other owner save pending");
        }).thenExecute(() -> {
            Folks.reconcileOwnerPresence(server);
            h.assertTrue(Folks.get(bot) != null, "present owner's bot was removed");
            String name = owner[0].getGameProfile().getName();
            server.getPlayerList().remove(owner[0]);
            server.getPlayerList().remove(otherOwner);
            impostor[0] = human(server, UUID.randomUUID(), name);
            Folks.reconcileOwnerPresence(server);
            h.assertTrue(Folks.get(bot) == null, "same display name incorrectly kept the bot online");
            h.assertTrue(Folks.get(always) != null, "unselected bot was removed");
            Folks.restore(server, always);
            h.assertTrue(Folks.get(bot) == null, "startup restore spawned a restricted bot without its owner");
            server.getPlayerList().remove(impostor[0]);
            owner[0] = human(server, account, "wftBack" + suffix);
            Folks.onboard(server, owner[0]);
        }).thenWaitUntil(() -> h.assertTrue(Folks.get(bot) != null, "owner reconnect did not restore the bot"))
        .thenExecute(() -> {
            quiet(h, bot);
            FolkPlayer restored = Folks.get(bot);
            h.assertTrue(restored.getUUID().equals(botUuid), "reconnect changed bot identity");
            ItemStack kept = restored.getInventory().getItem(3);
            h.assertTrue(kept.is(Items.IRON_SWORD) && kept.getHoverName().getString().equals("Presence blade"), "reconnect lost custom inventory");
            h.assertTrue(WayfolkTests.lua(bot, "memory.get('presence_marker')").equals("kept"), "reconnect lost memory");
            Folks.onboard(server, owner[0]);
            Folks.reconcileOwnerPresence(server);
            h.assertTrue(server.getPlayerList().getPlayers().stream().filter(p -> p.getUUID().equals(botUuid)).count() == 1, "duplicate bot on reconnect");
            if (prior == null) System.clearProperty("wayfolk.ownerOnlineOnly");
            else System.setProperty("wayfolk.ownerOnlineOnly", prior);
            Folks.despawn(server, bot); Folks.despawn(server, always);
            server.getPlayerList().remove(owner[0]);
        }).thenSucceed();
    }
}
