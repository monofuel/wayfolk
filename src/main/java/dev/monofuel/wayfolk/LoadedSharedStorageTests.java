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
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.entity.BlockEntity;
import net.minecraft.world.level.block.state.properties.ChestType;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_storage")
@PrefixGameTestTemplate(false)
public class LoadedSharedStorageTests {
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

    @GameTest(templateNamespace = "wayfolk_exact_food", template = "empty64x16")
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
        h.assertTrue(!read(folk, "inspect", p, binding).has("items"), "replacement leaked through exact slot inspection");
        var transfer = read(folk, "interact", p, """
            ,"action":"transfer","direction":"withdraw","item":"bread","slot":0,"count":17,
            "exactStack":{"block":"chest","count":17,"maxCount":64,"restore":false%s}
            """.formatted(binding));
        h.assertTrue(!transfer.get("ok").getAsBoolean() && transfer.get("error").getAsString().contains("food chest changed")
                    && replacement.getItem(0).getCount() == 17 && folk.getInventory().isEmpty(),
            "the exact operation did not refuse the reachable replacement: " + transfer);
        h.setBlock(at, Blocks.AIR);
        h.succeed();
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

    @GameTest(templateNamespace = "wayfolk_exact_food", template = "empty64x16",
        timeoutTicks = 1200, batch = "requested_food_merge")
    public static void acceptedFoodJobWalksAndVerifiesAnExactMerge(GameTestHelper h) {
        if (!(h.getLevel().getServer() instanceof GameTestServer))
            throw new IllegalStateException("isolated world only");
        for (int x = 0; x < 20; x++) for (int z = 0; z < 12; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            for (int y = 1; y <= 12; y++) {
                boolean boundary = x == 0 || x == 19 || z == 0 || z == 11 || y == 12;
                h.setBlock(x, y, z, boundary ? Blocks.GLASS : Blocks.AIR);
            }
        }
        BlockPos source = new BlockPos(3, 1, 4), target = new BlockPos(13, 1, 4);
        BlockPos neighbor = new BlockPos(16, 1, 4), distant = new BlockPos(40, 1, 4);
        for (BlockPos p : new BlockPos[]{source, target, neighbor, distant}) h.setBlock(p, Blocks.CHEST);
        Container from = (Container) h.getBlockEntity(source);
        Container to = (Container) h.getBlockEntity(target);
        Container neighboringChest = (Container) h.getBlockEntity(neighbor);
        from.setItem(0, new ItemStack(Items.BREAD, 12));
        from.setItem(1, new ItemStack(Items.BREAD, 2));
        to.setItem(3, new ItemStack(Items.BREAD, 40));
        ItemStack custom = new ItemStack(Items.BREAD, 3);
        custom.setHoverName(Component.literal("Keep this bread"));
        from.setItem(5, custom.copy());
        neighboringChest.setItem(0, new ItemStack(Items.BREAD, 5));
        Container distantChest = (Container) h.getBlockEntity(distant);
        distantChest.setItem(0, new ItemStack(Items.BREAD, 7));
        String name = "Food" + Long.toString(System.nanoTime(), 36);
        h.assertTrue(Folks.spawn(h.getLevel().getServer(), name), "could not spawn the food job fixture");
        FolkPlayer folk = Folks.get(name);
        Vec3 start = Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(3, 1, 9)));
        folk.setPos(start.x, start.y, start.z);
        long[] readToken = {0};
        boolean[] queued = {false};
        int[] carriedGeneration = {-1};
        String a = luaPos(h, source), b = luaPos(h, target);
        h.runAfterDelay(3, () -> {
            readToken[0] = dev.monofuel.wayfolk.nim.Wayfolk.devInspect(name, "inspect_storage",
                "{\"item\":\"bread\"}");
        });
        h.onEachTick(() -> {
            if (queued[0] || readToken[0] == 0) return;
            String raw = dev.monofuel.wayfolk.nim.Wayfolk.devInspectResult(readToken[0]);
            if (raw.isEmpty()) return;
            JsonObject observed = JsonParser.parseString(raw).getAsJsonObject();
            h.assertTrue(observed.get("complete").getAsBoolean()
                && observed.getAsJsonObject("counts").get("bread").getAsInt() == 69,
                "the loaded count omitted bread outside the job: " + observed);
            var result = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, """
                local a,b=%s,%s
                memory.set('requests',{{id=1,kind='consolidate_food',status='queued',sender='Alice',locations={a,b}}})
                return true
                """.formatted(a,b));
            h.assertTrue("true".equals(result), "could not queue isolated food job: " + result);
            queued[0] = true;
        });
        h.onEachTick(() -> {
            if (carriedGeneration[0] >= 0 || !queued[0] || !from.getItem(1).isEmpty()
                    || to.getItem(3).getCount() != 40) return;
            int held = folk.getInventory().items.stream().filter(stack -> stack.is(Items.BREAD))
                .mapToInt(ItemStack::getCount).sum();
            h.assertTrue(held == 2 && from.getItem(0).getCount() == 12,
                "the first exact loan did not reach custody with the later food still at its source");
            carriedGeneration[0] = ReloadCoordinator.generation();
            h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"),
                "could not reload with the exact food loan in custody");
        });
        h.succeedWhen(() -> {
            h.assertTrue(carriedGeneration[0] >= 0 && ReloadCoordinator.generation() > carriedGeneration[0]
                && ReloadCoordinator.status().get("phase").getAsString().equals("committed"),
                "the native reload did not commit after the first physical withdrawal");
            String report = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, """
                local r=memory.get('requests')[1];local s=r.consolidation or {}
                return r.status..':'..tostring(s.moved)..':'..tostring(s.freedSlots)..':'..tostring(r.error)..':'..
                  tostring(not next(memory.get('storage') or {}))..':'..tostring(s.sequence)..':'..
                  tostring(s.batch==nil and memory.get('__transfer')==nil)
                """);
            h.assertTrue(report.equals("done:14:2:nil:true:2:true"), "food job did not verify both exact transfers: " + report);
            h.assertTrue(from.getItem(0).isEmpty() && from.getItem(1).isEmpty()
                    && to.getItem(3).is(Items.BREAD) && to.getItem(3).getCount() == 54,
                "actual source and destination disagree with the receipt");
            h.assertTrue(ItemStack.matches(from.getItem(5), custom) && neighboringChest.getItem(0).getCount() == 5
                    && distantChest.getItem(0).getCount() == 7, "custom or out-of-scope bread changed");
            h.assertTrue(folk.position().distanceTo(start) > 4 && folk.getInventory().items.stream().noneMatch(s -> s.is(Items.BREAD)),
                "the bot did not walk the job or still holds its food");
            Folks.despawn(h.getLevel().getServer(), name);
        });
    }

    @GameTest(templateNamespace = "wayfolk_exact_food", template = "empty64x16",
        timeoutTicks = 3000, batch = "requested_food_many_merges")
    public static void acceptedFoodJobFinishesEveryCompatibleStack(GameTestHelper h) {
        if (!(h.getLevel().getServer() instanceof GameTestServer))
            throw new IllegalStateException("isolated world only");
        for (int x = 1; x <= 13; x++) for (int z = 1; z <= 9; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            for (int y = 1; y <= 4; y++) {
                boolean boundary = x == 1 || x == 13 || z == 1 || z == 9 || y == 4;
                h.setBlock(x, y, z, boundary ? Blocks.GLASS : Blocks.AIR);
            }
        }
        var source = new BlockPos(4, 1, 4);
        var target = new BlockPos(9, 1, 4);
        var neighbor = new BlockPos(11, 1, 7);
        for (var pos : new BlockPos[]{source, target, neighbor}) h.setBlock(pos, Blocks.CHEST);
        var from = (Container) h.getBlockEntity(source);
        var to = (Container) h.getBlockEntity(target);
        var outside = (Container) h.getBlockEntity(neighbor);
        for (int slot = 0; slot < 13; slot++) from.setItem(slot, new ItemStack(Items.BAKED_POTATO));
        to.setItem(3, new ItemStack(Items.BAKED_POTATO, 40));
        outside.setItem(0, new ItemStack(Items.BAKED_POTATO, 7));
        var named = new ItemStack(Items.BAKED_POTATO, 3);
        named.setHoverName(Component.literal("Keep these potatoes"));
        from.setItem(26, named.copy());
        var name = "Food" + Long.toString(System.nanoTime(), 36);
        h.assertTrue(Folks.spawn(h.getLevel().getServer(), name), "could not spawn the food job fixture");
        var folk = Folks.get(name);
        var start = Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(4, 1, 7)));
        folk.setPos(start.x, start.y, start.z);
        h.runAfterDelay(3, () -> {
            String result = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, """
                local from,to=%s,%s
                memory.set('requests',{{id=1,kind='consolidate_food',status='queued',sender='Alice',locations={from,to}}})
                return true
                """.formatted(luaPos(h, source), luaPos(h, target)));
            h.assertTrue(result.equals("true"), "could not queue the accepted food request");
        });
        h.onEachTick(() -> {
            String blocker = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, """
                local r=(memory.get('requests') or {})[1]
                return r and r.status=='blocked' and r.error or nil
                """);
            if (!blocker.equals("nil") && !blocker.startsWith("error:"))
                h.fail("original request parked with " + to.getItem(3).getCount() + " in destination: " + blocker);
        });
        h.succeedWhen(() -> {
            String result = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, """
                local r=(memory.get('requests') or {})[1]
                if not r then return '' end
                local s=r.consolidation or {}
                return r.status..':'..tostring(s.moved)..':'..tostring(s.freedSlots)..':'..
                  tostring(s.sequence)..':'..tostring(s.batch==nil and memory.get('__transfer')==nil)
                """);
            h.assertTrue(result.equals("done:13:13:13:true"), "food request did not finish: " + result);
            h.assertTrue(to.getItem(3).is(Items.BAKED_POTATO) && to.getItem(3).getCount() == 53,
                "the original destination lacks the exact thirteen additional potatoes");
            for (int slot = 0; slot < 13; slot++) h.assertTrue(from.getItem(slot).isEmpty(), "food source slot " + slot + " was not freed");
            h.assertTrue(ItemStack.matches(from.getItem(26), named) && outside.getItem(0).getCount() == 7
                && folk.getInventory().items.stream().noneMatch(s -> s.is(Items.BAKED_POTATO)),
                "named or unrequested stock changed, or food remains in custody");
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
