package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.nbt.ListTag;
import net.minecraft.network.PacketSendListener;
import net.minecraft.network.chat.Component;
import net.minecraft.network.protocol.Packet;
import net.minecraft.network.protocol.game.ClientboundPlayerInfoUpdatePacket;
import net.minecraft.network.protocol.game.ClientboundSystemChatPacket;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.server.players.UserWhiteListEntry;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class NamingTests {
    private static final class Witness extends FolkConnection {
        final List<Packet<?>> packets = new ArrayList<>();
        @Override public void send(Packet<?> packet) { packets.add(packet); }
        @Override public void send(Packet<?> packet, PacketSendListener listener) { packets.add(packet); }
    }

    @GameTest(template="empty16", timeoutTicks=120, batch="naming")
    public static void chosenNameRetainsIdentityAndVanillaPrivateMessages(GameTestHelper h) {
        var server=h.getLevel().getServer();
        String suffix=Long.toString(System.nanoTime()%1_000_000,36);
        String identity="Name"+suffix, chosen="Rowan"+suffix;
        h.assertTrue(Folks.spawn(server,identity),"could not create naming fixture");
        var bot=Folks.get(identity);
        UUID uuid=bot.getUUID();
        int entityId=bot.getId();
        var position=h.absolutePos(new net.minecraft.core.BlockPos(2,3,2));
        bot.teleportTo(position.getX()+0.5,position.getY(),position.getZ()+0.5);
        bot.setNoGravity(true);
        ItemStack compass=new ItemStack(Items.COMPASS);
        compass.setHoverName(Component.literal("KEEP-IDENTITY"));
        bot.getInventory().clearContent();
        bot.getInventory().setItem(0,compass);
        bot.getInventory().setItem(1,new ItemStack(Items.CHEST,3));
        ListTag inventory=bot.getInventory().save(new ListTag());
        var witness=new Witness();
        var human=new ServerPlayer(server,h.getLevel(),new GameProfile(UUID.randomUUID(),"Human"+suffix));
        server.getPlayerList().placeNewPlayer(witness,human);
        GameProfile reserved=new GameProfile(UUID.randomUUID(),"Reserved"+suffix);
        server.getPlayerList().getWhiteList().add(new UserWhiteListEntry(reserved));
        String error=dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(identity,
            "function update() tasks.step() end; function on_chat(id,sender,text,key,recipient) local rows=memory.get('name_whispers') or {}; "
            +"rows[#rows+1]={text=text,recipient=recipient}; memory.set('name_whispers',rows) end");
        h.assertTrue(error.isEmpty(),error);
        h.startSequence().thenExecuteAfter(2,()->{
            String started=dev.monofuel.wayfolk.nim.Wayfolk.evalLua(identity,
                "memory.set('naming_marker','kept'); memory.set('requests',{{id=313,kind='craft',status='blocked',retryAt=900000000}}); "
                +"jobs.register('name_fixture',function() local r=assert(chooseOwnName('"+chosen+"')); memory.set('display_name',r.name); return true end); jobs.start('name_fixture',{})");
            h.assertTrue(!started.startsWith("error:"),started);
        }).thenWaitUntil(()->h.assertTrue(chosen.equals(bot.getGameProfile().getName()),"name query has not completed"))
            .thenExecute(()->{
                h.assertTrue(bot.getUUID().equals(uuid) && bot.getId()==entityId,"rename replaced the server identity");
                h.assertTrue(bot.identityName().equals(identity) && Folks.get(identity)==bot && Folks.get(chosen)==bot,"stable or presented lookup lost the bot");
                h.assertTrue(server.getPlayerList().getPlayerByName(chosen)==bot,"vanilla lookup does not recognize the chosen name");
                h.assertTrue(bot.getDisplayName().getString().contains(chosen),"display name stayed stale");
                h.assertTrue(bot.getInventory().save(new ListTag()).equals(inventory),"rename changed inventory or item NBT");
                h.assertTrue(bot.position().distanceToSqr(position.getX()+0.5,position.getY(),position.getZ()+0.5)<0.0001,"rename moved the bot");
                h.assertTrue("kept".equals(dev.monofuel.wayfolk.nim.Wayfolk.evalLua(identity,"memory.get('naming_marker')")),"rename changed native memory");
                h.assertTrue("313".equals(dev.monofuel.wayfolk.nim.Wayfolk.evalLua(identity,"memory.get('requests')[1].id")),"rename lost a pending request");
                h.assertTrue(witness.packets.stream().anyMatch(p->p instanceof ClientboundPlayerInfoUpdatePacket info
                    && info.entries().stream().anyMatch(e->e.profile().getId().equals(uuid) && e.profile().getName().equals(chosen))),"client profile update missing or UUID changed");
                CompoundTag saved=bot.saveWithoutId(new CompoundTag());
                var restored=new FolkPlayer(server,h.getLevel(),new GameProfile(uuid,identity));
                restored.load(saved);
                h.assertTrue(restored.getGameProfile().getName().equals(chosen) && restored.getUUID().equals(uuid),"name/UUID did not survive player NBT reload");
                h.assertTrue(restored.getInventory().save(new ListTag()).equals(inventory),"NBT name restore changed inventory");
                for(String invalid:new String[]{"bad name","12345678901234567",human.getGameProfile().getName(),reserved.getName()}) {
                    boolean rejected=false;
                    try { bot.chooseName(invalid); } catch(IllegalArgumentException expected) { rejected=true; }
                    h.assertTrue(rejected && bot.getGameProfile().getName().equals(chosen),"invalid/colliding name changed the bot: "+invalid);
                }
                int packets=witness.packets.size();
                bot.chooseName(chosen);
                h.assertTrue(witness.packets.size()==packets,"idempotent name replay sent a second client reset");
                for(String alias:new String[]{"tell","msg","w"}) {
                    int result=server.getCommands().performPrefixedCommand(human.createCommandSourceStack(),alias+" "+chosen+" named-secret-"+alias);
                    h.assertTrue(result==1,"private command failed with current name: "+alias);
                }
                Folks.broadcastChat(server,bot,"NAMED-CHAT");
                h.assertTrue(witness.packets.stream().anyMatch(p->p instanceof ClientboundSystemChatPacket chat
                    && chat.content().getString().contains(chosen) && chat.content().getString().contains("NAMED-CHAT")),"chat did not use the chosen name");
                server.getCommands().performPrefixedCommand(human.createCommandSourceStack().withPermission(2),"wayfolk list");
                h.assertTrue(witness.packets.stream().anyMatch(p->p instanceof ClientboundSystemChatPacket chat
                    && chat.content().getString().contains("Folks:") && chat.content().getString().contains(chosen)),"bot listing did not use the chosen name");
            }).thenExecuteAfter(3,()->{
                try {
                    h.assertTrue("3".equals(dev.monofuel.wayfolk.nim.Wayfolk.evalLua(identity,"#memory.get('name_whispers')")),"renamed private messages lost native routing");
                    h.assertTrue("true".equals(dev.monofuel.wayfolk.nim.Wayfolk.evalLua(identity,
                        "for _,v in ipairs(memory.get('name_whispers')) do if v.recipient~='"+human.getUUID()+"' then return false end end; return true")),"rename changed private ownership");
                } finally {
                    server.getPlayerList().getWhiteList().remove(reserved);
                    server.getPlayerList().remove(human);
                    Folks.despawn(server,chosen);
                }
            }).thenExecuteAfter(3,()->{
                h.assertTrue(Folks.spawn(server,chosen),"could not respawn by the chosen name");
                var resumed=Folks.get(chosen);
                h.assertTrue(resumed.identityName().equals(identity) && resumed.getUUID().equals(uuid),"respawn by nickname created a new identity");
                h.assertTrue(resumed.getInventory().save(new ListTag()).equals(inventory),"respawn by nickname lost inventory");
            }).thenExecuteAfter(2,()->{
                try {
                    String marker=dev.monofuel.wayfolk.nim.Wayfolk.evalLua(identity,"memory.get('naming_marker')");
                    h.assertTrue("kept".equals(marker),"respawn memory check: "+marker);
                } finally { Folks.despawn(server,chosen); }
            }).thenSucceed();
    }
}
