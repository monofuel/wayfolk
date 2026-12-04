package dev.monofuel.wayfolk;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import com.mojang.authlib.GameProfile;
import java.util.ArrayList;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.network.PacketSendListener;
import net.minecraft.network.protocol.Packet;
import net.minecraft.network.protocol.game.ClientboundSystemChatPacket;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.WallSignBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.entity.BlockEntity;
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraft.world.level.block.state.properties.ChestType;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_storage")
@PrefixGameTestTemplate(false)
public class LoadedSharedStorageTests {
    @GameTest(template = "empty64x16")
    public static void coordinateOnlyTagsDoNotExposeChestContents(GameTestHelper h) {
        var level = h.getLevel();
        var folk = new FolkPlayer(level.getServer(), level, new GameProfile(UUID.randomUUID(), "LegacyProbe"));
        BlockPos at = new BlockPos(3, 1, 4);
        h.setBlock(at, Blocks.CHEST);
        ((Container) h.getBlockEntity(at)).setItem(0, new ItemStack(Items.DIAMOND, 17));
        var shared = read(folk, "inspectSharedStorage", h.absolutePos(at), "");
        h.assertTrue(!shared.has("items"), "a coordinate-only registration exposed an unidentified chest: " + shared);
        h.succeed();
    }

    @GameTest(template = "empty64x16")
    public static void passiveViewCannotOpenUnopenedLoot(GameTestHelper h) {
        var level = h.getLevel();
        BlockPos at = new BlockPos(3, 1, 4);
        h.setBlock(at, Blocks.CHEST);
        var chest = (ChestBlockEntity) h.getBlockEntity(at);
        chest.setLootTable(ResourceLocation.tryParse("minecraft:chests/simple_dungeon"), 42L);
        var passive = FolkPlayer.containerAt(level, h.absolutePos(at));
        if (passive != null) passive.getItem(0);
        h.assertTrue(chest.saveWithoutMetadata().contains("LootTable"), "passive observation generated unopened loot");
        h.succeed();
    }

    @GameTest(template = "empty64x16")
    public static void exactTransferRejectsAnIdenticalLookingReplacement(GameTestHelper h) {
        var level = h.getLevel();
        var folk = new FolkPlayer(level.getServer(), level, new GameProfile(UUID.randomUUID(), "ReplaceProbe"));
        var at = new BlockPos(3, 1, 4);
        var p = h.absolutePos(at);
        h.setBlock(at, Blocks.CHEST);
        var original = (ChestBlockEntity) h.getBlockEntity(at);
        original.setItem(0, new ItemStack(Items.BREAD, 17));
        var id = FolkPlayer.observeStorageId(level, p);
        var reloaded = BlockEntity.loadStatic(p, original.getBlockState(), original.saveWithFullMetadata());
        h.assertTrue(reloaded instanceof ChestBlockEntity, "chest could not be reconstructed from saved block-entity data");
        level.setBlockEntity(reloaded);
        h.assertTrue(id.equals(FolkPlayer.observeStorageId(level, p)), "chest ID changed after NBT save/load");
        var start = Vec3.atBottomCenterOf(h.absolutePos(at.south(2)));
        folk.setPos(start.x, start.y, start.z);
        Vec3 aim = p.getCenter().subtract(folk.getEyePosition());
        float yaw = (float) (Math.toDegrees(Math.atan2(aim.z, aim.x)) - 90);
        folk.setYRot(yaw);
        folk.setYHeadRot(yaw);
        folk.setXRot((float) -Math.toDegrees(Math.atan2(aim.y, aim.horizontalDistance())));
        var hit = Bridge.lookTarget(folk, Bridge.FOLK_REACH);
        h.assertTrue(hit != null && hit.getBlockPos().equals(p), "fixture chest is not actually in sight and reach");
        String binding = binding(id);
        var guarded = read(folk,"inspect",p,binding);
        h.assertTrue(guarded.has("items"), "original registered chest was not visible to guarded inspection: " + guarded);
        h.setBlock(at, Blocks.AIR);
        h.setBlock(at, Blocks.CHEST);
        var replacement = (ChestBlockEntity) h.getBlockEntity(at);
        replacement.setItem(0, new ItemStack(Items.BREAD, 17));
        h.assertTrue(!id.equals(FolkPlayer.observeStorageId(level, p)), "replacement inherited the original ID");
        var refused = read(folk, "inspectSharedStorage", p, binding);
        h.assertTrue(!refused.has("items") && "changed_registration".equals(refused.get("status").getAsString()),
            "replacement leaked through the registered stock read: " + refused);
        h.assertTrue(!read(folk, "inspect", p, binding).has("items"), "replacement leaked through exact slot inspection");
        var transfer = read(folk, "interact", p, """
            ,"action":"transfer","direction":"withdraw","item":"bread","slot":0,"count":17,
            "exactStack":{"block":"chest","count":17,"maxCount":64,"restore":false%s}
            """.formatted(binding));
        h.assertTrue(!transfer.get("ok").getAsBoolean() && transfer.get("error").getAsString().contains("food chest changed")
                    && replacement.getItem(0).getCount() == 17 && folk.getInventory().isEmpty(),
            "the exact operation did not refuse the reachable replacement: " + transfer);
        h.succeed();
    }

    @GameTest(template = "empty64x16")
    public static void distantReadChecksLoadedChestsAndRegisteredPeers(GameTestHelper h) {
        if (!(h.getLevel().getServer() instanceof GameTestServer))
            throw new IllegalStateException("isolated world only");
        var level = h.getLevel();
        var folk = new FolkPlayer(level.getServer(), level, new GameProfile(UUID.randomUUID(), "StorageProbe"));
        BlockPos start = h.absolutePos(new BlockPos(4, 1, 5));
        folk.setPos(start.getX() + 0.5, start.getY(), start.getZ() + 0.5);
        BlockPos left = new BlockPos(40, 1, 5), right = left.east(), barrel = new BlockPos(44, 1, 5);
        var chest = Blocks.CHEST.defaultBlockState().setValue(ChestBlock.FACING, Direction.NORTH);
        h.setBlock(left, chest.setValue(ChestBlock.TYPE, ChestType.LEFT));
        h.setBlock(right, chest.setValue(ChestBlock.TYPE, ChestType.RIGHT));
        h.setBlock(barrel, Blocks.BARREL);
        var leftItems = (Container) h.getBlockEntity(left);
        var rightItems = (Container) h.getBlockEntity(right);
        leftItems.setItem(0, new ItemStack(Items.WHEAT, 7));
        rightItems.setItem(0, new ItemStack(Items.WHEAT, 9));
        ((Container) h.getBlockEntity(barrel)).setItem(0, new ItemStack(Items.WHEAT, 64));
        h.setBlock(left.north(), Blocks.OAK_WALL_SIGN.defaultBlockState().setValue(WallSignBlock.FACING, Direction.NORTH));
        var sign = (SignBlockEntity) h.getBlockEntity(left.north());
        sign.setText(sign.getFrontText().setMessage(0, Component.literal("Bulk wheat")), true);
        sign.setText(sign.getBackText().setMessage(0, Component.literal("Private note")), false);

        BlockPos a = h.absolutePos(left), b = h.absolutePos(right), unloaded = a.offset(1_000_000, 0, 0);
        h.assertTrue(a.distSqr(start) > 24 * 24 && level.hasChunkAt(a) && !level.hasChunkAt(unloaded),
            "fixture needs a loaded chest outside observation range and a genuinely unloaded chunk");
        var aId = FolkPlayer.observeStorageId(level, a);
        var bId = FolkPlayer.observeStorageId(level, b);
        String pairGuard = binding(aId) + ",\"sharedPeerIds\":{\"east\":\"" + bId + "\"},\"labelSide\":\"north\"";
        JsonObject shared = read(folk, "inspectSharedStorage", a, pairGuard);
        h.assertTrue(shared.has("items") && shared.getAsJsonArray("items").size() == 2
            && shared.get("containerSlots").getAsInt() == 54 && shared.has("chestPeer"), "distant shared pair was not read: " + shared);
        h.assertTrue(shared.get("chestLabel").getAsString().equals("Bulk wheat") && !shared.toString().contains("Private note"),
            "distant attached front label was not isolated: " + shared);
        JsonObject peer = read(folk, "inspectSharedStorage", b, binding(bId) + ",\"sharedPeerIds\":{\"west\":\"" + aId + "\"}");
        h.assertTrue(shared.get("items").equals(peer.get("items")), "paired inventory differed depending on the queried lid");

        JsonObject unshared = read(folk, "inspectSharedStorage", a, binding(aId));
        h.assertTrue("unshared_peer".equals(unshared.get("status").getAsString()) && !unshared.has("items") && !unshared.has("chestPeer"),
            "reading one registered half returned unregistered peer evidence: " + unshared);
        var rightChest = (ChestBlockEntity) rightItems;
        rightChest.setLootTable(ResourceLocation.tryParse("minecraft:chests/simple_dungeon"), 42L);
        var protectedPeer = read(folk, "inspectSharedStorage", a, pairGuard);
        h.assertTrue("protected".equals(protectedPeer.get("status").getAsString()) && !protectedPeer.has("items")
            && !protectedPeer.has("chestLabel") && FolkPlayer.containerAt(level, a) == null
            && rightChest.saveWithoutMetadata().contains("LootTable"), "registered pairing bypassed unopened loot: " + protectedPeer);
        rightChest.setLootTable(null, 0L);
        JsonObject replaced = read(folk, "inspectSharedStorage", h.absolutePos(barrel), "");
        h.assertTrue("barrel".equals(replaced.get("block").getAsString()) && !replaced.has("items"),
            "replacement container leaked inventory: " + replaced);
        JsonObject absent = read(folk, "inspectSharedStorage", unloaded, "");
        h.assertTrue("unloaded".equals(absent.get("status").getAsString()) && !level.hasChunkAt(unloaded),
            "unloaded remembered chest was not rejected without loading: " + absent);
        h.assertTrue(!read(folk, "inspect", a, "").get("ok").getAsBoolean(), "generic inspect bypassed 24-block guard");
        h.assertTrue(!read(folk, "interact", a, ",\"action\":\"transfer\"").get("ok").getAsBoolean(),
            "a distant gameplay interaction bypassed reach");
        h.assertTrue(leftItems.getItem(0).getCount() == 7 && rightItems.getItem(0).getCount() == 9,
            "the read changed either chest inventory");
        h.setBlock(right, Blocks.AIR);
        h.setBlock(right, chest.setValue(ChestBlock.TYPE, ChestType.RIGHT));
        h.setBlock(left, chest.setValue(ChestBlock.TYPE, ChestType.LEFT));
        ((Container) h.getBlockEntity(right)).setItem(0, new ItemStack(Items.DIAMOND, 19));
        var changedPeer = read(folk, "inspectSharedStorage", a, pairGuard);
        h.assertTrue("changed_peer".equals(changedPeer.get("status").getAsString()) && !changedPeer.has("items")
            && !changedPeer.has("chestPeer") && !changedPeer.has("chestLabel"), "a replacement peer leaked data: " + changedPeer);
        h.succeed();
    }

    @GameTest(template = "empty64x16")
    public static void legacyStockReadDoesNotDiscloseAnUnverifiedHalf(GameTestHelper h) {
        if (!(h.getLevel().getServer() instanceof GameTestServer)) throw new IllegalStateException("isolated world only");
        BlockPos left = new BlockPos(3, 1, 4), right = left.east();
        var chest = Blocks.CHEST.defaultBlockState().setValue(ChestBlock.FACING, Direction.NORTH);
        h.setBlock(left, chest.setValue(ChestBlock.TYPE, ChestType.LEFT));
        h.setBlock(right, chest.setValue(ChestBlock.TYPE, ChestType.RIGHT));
        ((Container) h.getBlockEntity(right)).setItem(0, new ItemStack(Items.DIAMOND, 19));
        String name = "Pair" + Long.toString(System.nanoTime(), 36);
        h.assertTrue(Folks.spawn(h.getLevel().getServer(), name), "could not spawn the stock fixture");
        Vec3 start = Vec3.atBottomCenterOf(h.absolutePos(left.south(2)));
        Folks.get(name).setPos(start.x, start.y, start.z);
        String registered = luaPos(h, left);
        BlockPos unverified = h.absolutePos(right);
        var readTokens = new long[2];
        h.runAfterDelay(3, () -> {
            String result = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, """
                storage.register('food',%s)
                storage.register('wood',{x=%d,y=%d,z=%d})
                return true
                """.formatted(registered, unverified.getX(), unverified.getY(), unverified.getZ()));
            h.assertTrue("true".equals(result), "failed to set up storage registry: " + result);
            for (int i = 0; i < readTokens.length; i++) {
                readTokens[i] = dev.monofuel.wayfolk.nim.Wayfolk.devInspect(name,
                    i == 0 ? "inspect_storage" : "inspect_shared_storage", "{\"category\":\"food\",\"item\":\"diamond\"}");
            }
        });
        var seen = new JsonObject[2];
        h.succeedWhen(() -> {
            for (int i = 0; i < readTokens.length; i++) {
                if (seen[i] == null && readTokens[i] != 0) {
                    String raw = dev.monofuel.wayfolk.nim.Wayfolk.devInspectResult(readTokens[i]);
                    if (!raw.isEmpty()) seen[i] = JsonParser.parseString(raw).getAsJsonObject();
                }
            }
            for (var evidence : seen) {
                h.assertTrue(evidence != null, "waiting on the stock observation");
                h.assertTrue(!evidence.get("complete").getAsBoolean() && evidence.get("counts").isJsonNull()
                    && !evidence.getAsJsonObject("known_counts").has("diamond")
                    && evidence.getAsJsonArray("containers").get(0).getAsJsonObject().get("reason").getAsString().contains("not registered"),
                    "an unverified peer was disclosed or treated as empty: " + evidence);
            }
            Folks.despawn(h.getLevel().getServer(), name);
        });
    }

    @GameTest(template = "empty64x16", timeoutTicks = 200, batch = "ordinary_chest_count")
    public static void stockCountsOrdinaryChestsWithoutRegistration(GameTestHelper h) {
        if (!(h.getLevel().getServer() instanceof GameTestServer)) throw new IllegalStateException("isolated world only");
        BlockPos a = new BlockPos(3, 1, 4), b = a.east(3), c = b.east();
        h.setBlock(a, Blocks.CHEST);
        var pair = Blocks.CHEST.defaultBlockState().setValue(ChestBlock.FACING, Direction.NORTH);
        h.setBlock(b, pair.setValue(ChestBlock.TYPE, ChestType.LEFT));
        h.setBlock(c, pair.setValue(ChestBlock.TYPE, ChestType.RIGHT));
        ((Container) h.getBlockEntity(a)).setItem(0, new ItemStack(Items.WOODEN_PICKAXE));
        ((Container) h.getBlockEntity(b)).setItem(0, new ItemStack(Items.STONE_PICKAXE));
        ((Container) h.getBlockEntity(c)).setItem(0, new ItemStack(Items.IRON_PICKAXE));
        ((Container) h.getBlockEntity(c)).setItem(1, new ItemStack(Items.IRON_AXE));
        ((Container) h.getBlockEntity(a)).setItem(1, new ItemStack(Items.WHEAT_SEEDS, 12));
        ((Container) h.getBlockEntity(c)).setItem(2, new ItemStack(Items.PUMPKIN_SEEDS, 5));
        // Outside ordinary interaction range, but in the bot's loaded chunk.
        BlockPos distant = a.above(28), loot = new BlockPos(10, 1, 4);
        h.setBlock(distant, Blocks.CHEST);
        h.setBlock(distant.above(), Blocks.AIR);
        ((Container) h.getBlockEntity(distant)).setItem(0, new ItemStack(Items.DIAMOND_PICKAXE));
        h.setBlock(loot, Blocks.CHEST);
        var lootChest = (ChestBlockEntity) h.getBlockEntity(loot);
        lootChest.setLootTable(ResourceLocation.tryParse("minecraft:chests/simple_dungeon"), 42L);
        String name = "Stock" + Long.toString(System.nanoTime(), 36);
        h.assertTrue(Folks.spawn(h.getLevel().getServer(), name), "could not spawn stock fixture");
        Vec3 start = Vec3.atBottomCenterOf(h.absolutePos(a.south(2)));
        Folks.get(name).setPos(start.x, start.y, start.z);
        var replies = new ArrayList<String>();
        var connection = new FolkConnection() {
            @Override public void send(Packet<?> packet) {
                if (packet instanceof ClientboundSystemChatPacket chat) replies.add(chat.content().getString());
            }
            @Override public void send(Packet<?> packet, PacketSendListener listener) { send(packet); }
        };
        var server = h.getLevel().getServer();
        var player = new ServerPlayer(server, h.getLevel(), new GameProfile(UUID.randomUUID(), "StockTester"));
        server.getPlayerList().placeNewPlayer(connection, player);
        player.setPos(start.x, start.y, start.z + 1);
        long[] token = {0, 0};
        h.runAfterDelay(3, () -> {
            h.assertTrue(FolkPlayer.containerAt(h.getLevel(),h.absolutePos(distant)) != null,
                "the distant fixture chest is not normally accessible");
            token[0] = dev.monofuel.wayfolk.nim.Wayfolk.devInspect(name, "inspect_chests", "{\"item\":\"pickaxes\"}");
            token[1] = dev.monofuel.wayfolk.nim.Wayfolk.devInspect(name, "inspect_chests", "{\"item\":\"seeds\"}");
            ReloadCoordinator.privateChat(name, player.getId(), player.getGameProfile().getName(),
                "How many pickaxes do we have?", player.getUUID().toString());
        });
        JsonObject[] observed = {null, null};
        boolean[] followedUp = {false};
        h.succeedWhen(() -> {
            h.assertTrue(token[0] != 0, "ordinary chest read did not start");
            for (int i = 0; i < token.length; i++) {
                if (observed[i] == null) {
                    String raw = dev.monofuel.wayfolk.nim.Wayfolk.devInspectResult(token[i]);
                    h.assertTrue(!raw.isEmpty(), "waiting for ordinary chest read");
                    observed[i] = JsonParser.parseString(raw).getAsJsonObject();
                }
            }
            var receipt = observed[0];
            h.assertTrue(receipt.has("known_counts") && receipt.getAsJsonObject("known_counts").get("pickaxes").getAsInt() == 4,
                "expected four pickaxes including distant loaded storage, counting the pair once: " + receipt);
            var seeds = observed[1].getAsJsonObject("known_counts");
            h.assertTrue(seeds != null && seeds.size() == 2 && seeds.has("wheat_seeds") && seeds.has("pumpkin_seeds")
                && seeds.get("wheat_seeds").getAsInt() == 12 && seeds.get("pumpkin_seeds").getAsInt() == 5,
                "the seed group must include both ordinary chests and exclude unrelated items: " + observed[1]);
            h.assertTrue(lootChest.saveWithoutMetadata().contains("LootTable"), "stock read generated unopened loot");
            for (BlockPos p : new BlockPos[]{a,b,c,distant,loot})
                h.assertTrue(!h.getBlockEntity(p).getPersistentData().contains("wayfolk_storage_id"), "stock read marked a chest");
            h.assertTrue(replies.stream().anyMatch(line -> line.endsWith("I found 4 pickaxes: 1 wooden, 1 stone, 1 iron, and 1 diamond.")),
                "no direct stock answer: " + replies);
            h.assertTrue(((Container) h.getBlockEntity(a)).countItem(Items.WOODEN_PICKAXE) == 1
                && ((Container) h.getBlockEntity(c)).countItem(Items.IRON_AXE) == 1, "stock read moved items");
            if (!followedUp[0]) {
                ((Container) h.getBlockEntity(b)).setItem(0, new ItemStack(Items.NETHERITE_PICKAXE));
                followedUp[0] = true;
                ReloadCoordinator.privateChat(name, player.getId(), player.getGameProfile().getName(),
                    "what kind?", player.getUUID().toString());
            }
            h.assertTrue(replies.stream().anyMatch(line -> line.endsWith("I found 1 wooden, 1 iron, 1 diamond, and 1 netherite pickaxes.")),
                "follow-up did not recheck the materials: " + replies);
            server.getPlayerList().remove(player);
            Folks.despawn(h.getLevel().getServer(), name);
        });
    }

    @GameTest(template = "empty64x16", timeoutTicks = 1200)
    public static void acceptedFoodJobWalksAndVerifiesAnExactMerge(GameTestHelper h) {
        if (!(h.getLevel().getServer() instanceof GameTestServer))
            throw new IllegalStateException("isolated world only");
        for (int x = 0; x < 20; x++) for (int z = 0; z < 12; z++) h.setBlock(x, 0, z, Blocks.STONE);
        BlockPos source = new BlockPos(3, 1, 4), target = new BlockPos(13, 1, 4);
        BlockPos unshared = new BlockPos(16, 1, 4), distant = new BlockPos(40, 1, 4);
        for (BlockPos p : new BlockPos[]{source, target, unshared, distant}) h.setBlock(p, Blocks.CHEST);
        Container from = (Container) h.getBlockEntity(source);
        Container to = (Container) h.getBlockEntity(target);
        Container privateChest = (Container) h.getBlockEntity(unshared);
        from.setItem(0, new ItemStack(Items.BREAD, 12));
        to.setItem(3, new ItemStack(Items.BREAD, 40));
        ItemStack custom = new ItemStack(Items.BREAD, 3);
        custom.setHoverName(Component.literal("Keep this bread"));
        from.setItem(5, custom.copy());
        privateChest.setItem(0, new ItemStack(Items.BREAD, 5));
        Container distantChest = (Container) h.getBlockEntity(distant);
        distantChest.setItem(0, new ItemStack(Items.BREAD, 7));
        String name = "Food" + Long.toString(System.nanoTime(), 36);
        h.assertTrue(Folks.spawn(h.getLevel().getServer(), name), "could not spawn the food job fixture");
        FolkPlayer folk = Folks.get(name);
        Vec3 start = Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(3, 1, 9)));
        folk.setPos(start.x, start.y, start.z);
        long[] readToken = {0};
        boolean[] queued = {false};
        String a = luaPos(h, source), b = luaPos(h, target), c = luaPos(h, distant);
        h.runAfterDelay(3, () -> {
            var result = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, """
                local a,b,c=%s,%s,%s
                storage.register('food',a);storage.register('food',b);storage.register('food',c)
                return true
                """.formatted(a,b,c));
            h.assertTrue("true".equals(result), "could not register the shared food chests: " + result);
            readToken[0] = dev.monofuel.wayfolk.nim.Wayfolk.devInspect(name, "inspect_shared_storage",
                "{\"category\":\"food\",\"item\":\"bread\"}");
        });
        h.onEachTick(() -> {
            if (queued[0] || readToken[0] == 0) return;
            String raw = dev.monofuel.wayfolk.nim.Wayfolk.devInspectResult(readToken[0]);
            if (raw.isEmpty()) return;
            JsonObject observed = JsonParser.parseString(raw).getAsJsonObject();
            h.assertTrue(observed.get("complete").getAsBoolean() && observed.get("observed_containers").getAsInt() == 3
                && observed.getAsJsonObject("counts").get("bread").getAsInt() == 62,
                "Nim/Forge observation missed the distant chest or counted private bread: " + observed);
            var result = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, """
                local a,b=%s,%s
                memory.set('requests',{{id=1,kind='consolidate_food',status='queued',sender='Alice',locations={a,b}}})
                return true
                """.formatted(a,b));
            h.assertTrue("true".equals(result), "could not queue isolated food job: " + result);
            queued[0] = true;
        });
        h.succeedWhen(() -> {
            String report = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, """
                local r=memory.get('requests')[1];local s=r.consolidation or {}
                return r.status..':'..tostring(s.moved)..':'..tostring(s.freedSlots)..':'..tostring(r.error)
                """);
            h.assertTrue(report.equals("done:12:1:nil"), "food job did not verify the exact transfer: " + report);
            h.assertTrue(from.getItem(0).isEmpty() && to.getItem(3).is(Items.BREAD) && to.getItem(3).getCount() == 52,
                "actual source and destination disagree with the receipt");
            h.assertTrue(ItemStack.matches(from.getItem(5), custom) && privateChest.getItem(0).getCount() == 5
                    && distantChest.getItem(0).getCount() == 7, "custom or out-of-scope bread changed");
            h.assertTrue(folk.position().distanceTo(start) > 4 && folk.getInventory().items.stream().noneMatch(s -> s.is(Items.BREAD)),
                "the bot did not walk the job or still holds its food");
            Folks.despawn(h.getLevel().getServer(), name);
        });
    }

    private static String luaPos(GameTestHelper h, BlockPos at) {
        BlockPos p = h.absolutePos(at);
        return "{x=%d,y=%d,z=%d,storageId='%s'}".formatted(p.getX(), p.getY(), p.getZ(), FolkPlayer.observeStorageId(h.getLevel(), p));
    }

    private static String binding(UUID id) { return ",\"storageId\":\"" + id + "\""; }

    private static JsonObject read(FolkPlayer folk, String kind, BlockPos at, String extra) {
        String payload = "{\"x\":%d,\"y\":%d,\"z\":%d%s}".formatted(at.getX(), at.getY(), at.getZ(), extra);
        return JsonParser.parseString(folk.worldRequest(kind, payload)).getAsJsonObject();
    }
}
