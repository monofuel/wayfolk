package dev.monofuel.wayfolk.test;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Queries;
import dev.monofuel.wayfolk.nim.Wayfolk;
import java.util.List;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.Mob;
import net.minecraft.world.level.ChunkPos;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_discovery")
@PrefixGameTestTemplate(false)
public final class DiscoveryTests {
    record Sites(BlockPos start, BlockPos table, Mob cow, Mob villager, Mob hiddenCow, Mob hiddenVillager) {
        void remove() {
            for (var mob : List.of(cow, villager, hiddenCow, hiddenVillager)) mob.discard();
        }
    }

    static Sites setUp(GameTestHelper h, String name) {
        var level = h.getLevel();
        var start = h.absolutePos(new BlockPos(7, 17, 7));
        for (int dx = -3; dx <= 44; dx++) {
            for (int dz = -9; dz <= 5; dz++) {
                level.setBlockAndUpdate(start.offset(dx, -1, dz), Blocks.STONE.defaultBlockState());
                for (int dy = 0; dy <= 2; dy++) {
                    level.setBlockAndUpdate(start.offset(dx, dy, dz), Blocks.AIR.defaultBlockState());
                }
            }
        }
        // Keep the negative controls nearby but behind a real opaque wall.
        for (int dx = -3; dx <= 6; dx++) {
            for (int dy = 0; dy <= 3; dy++) {
                level.setBlockAndUpdate(start.offset(dx, dy, -3), Blocks.STONE.defaultBlockState());
            }
        }
        var table = start.offset(34, 0, 4);
        level.setBlockAndUpdate(table, Blocks.CRAFTING_TABLE.defaultBlockState());
        h.assertTrue(Folks.spawn(level.getServer(), name), "could not spawn discovery companion");
        var spot = Vec3.atBottomCenterOf(start);
        Folks.get(name).teleportTo(level, spot.x, spot.y, spot.z, 0, 0);
        return new Sites(start, table, spawn(h, EntityType.COW, start.offset(33, 0, 1)),
            spawn(h, EntityType.VILLAGER, start.offset(38, 0, 3)),
            spawn(h, EntityType.COW, start.offset(0, 0, -7)),
            spawn(h, EntityType.VILLAGER, start.offset(2, 0, -7)));
    }

    private static Mob spawn(GameTestHelper h, EntityType<? extends Mob> type, BlockPos cell) {
        var entity = type.create(h.getLevel());
        entity.setNoAi(true);
        entity.setNoGravity(true);
        entity.setInvulnerable(true);
        var spot = Vec3.atBottomCenterOf(cell);
        entity.moveTo(spot.x, spot.y, spot.z, 0, 0);
        h.getLevel().addFreshEntity(entity);
        return entity;
    }

    static void checkSight(GameTestHelper h, String name, Sites sites) {
        var folk = Folks.get(name);
        h.assertTrue(folk.distanceTo(sites.cow) > 24 && folk.hasLineOfSight(sites.cow), "far cow is not visible from " + folk.blockPosition() + " to " + sites.cow.blockPosition());
        h.assertTrue(sites.villager.isAlive() && folk.distanceTo(sites.villager) > 24 && folk.hasLineOfSight(sites.villager),
            "far villager is not visible from " + folk.blockPosition() + " to " + sites.villager.blockPosition());
        h.assertTrue(!folk.hasLineOfSight(sites.hiddenCow) && !folk.hasLineOfSight(sites.hiddenVillager),
            "opaque control entities are visible");
    }

    @GameTest(template = "empty16", timeoutTicks = 360)
    public static void distinguishesCurrentSightFromLocalAndPartialSearches(GameTestHelper h) {
        var name = "ScopeProbe";
        var sites = setUp(h, name);
        var remoteBell = sites.start.offset(1600, 0, 0);
        var bellChunk = new net.minecraft.world.level.ChunkPos(remoteBell);
        var unloaded = new net.minecraft.world.level.ChunkPos(sites.start.offset(1536, 0, 0));
        h.getLevel().setChunkForced(bellChunk.x, bellChunk.z, true);
        h.getLevel().getChunk(bellChunk.x, bellChunk.z);
        h.getLevel().setBlockAndUpdate(remoteBell.below(), Blocks.STONE.defaultBlockState());
        h.getLevel().setBlockAndUpdate(remoteBell, Blocks.BELL.defaultBlockState());
        long[] ids = new long[5];
        String[] replies = new String[ids.length];
        boolean[] crowded = {false};
        var extra = new java.util.ArrayList<Mob>();
        h.runAfterDelay(10, () -> {
            checkSight(h, name, sites);
            h.assertTrue(h.getLevel().getChunkSource().getChunkNow(unloaded.x, unloaded.z) == null,
                "unloaded control chunk was already loaded");
            ids[0] = Wayfolk.devInspect(name, "inspect_livestock", "{\"scope\":\"nearby\"}");
            ids[1] = Wayfolk.devInspect(name, "inspect_villagers", "{\"scope\":\"nearby\"}");
            ids[2] = Wayfolk.devInspect(name, "inspect_livestock", "{}");
            ids[3] = Wayfolk.devInspect(name, "inspect_villagers", "{}");
            WayfolkTests.lua(name, """
                function update() end
                results={}
                function on_query(id,r) results[id]=r end
                localCheck=query.findBlocks('crafting_table',24)
                wideCheck=query.findBlocks('crafting_table',64)
                discoverCheck=query.findBlocks('crafting_table',0)
                partialCheck=query.findBlocks('crafting_table',1600)
                herdCheck=query.livestock()
                herdDiscovery=query.livestock(true)
                traderDiscovery=query.villagers(true)
                distantBlock=query.inspect(%d,%d,%d)
                """.formatted(remoteBell.getX(), remoteBell.getY(), remoteBell.getZ()));
        });
        h.succeedWhen(() -> {
            for (int i = 0; i < 4; i++) receive(h, ids, replies, i);
            h.assertTrue(json(replies[0]).getAsJsonArray("animals").isEmpty()
                && json(replies[1]).getAsJsonArray("villagers").isEmpty(), "local check reported a distant or hidden entity");
            checkOnly(h, json(replies[2]), "animals", sites.cow);
            checkOnly(h, json(replies[3]), "villagers", sites.villager);
            h.assertTrue(!json(replies[3]).get("offers_known").getAsBoolean()
                && sites.villager instanceof net.minecraft.world.entity.npc.Villager v && v.getTradingPlayer() == null,
                "passive discovery opened trading");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local function tableFound(r)
                  for _,p in ipairs(r) do
                    if p.x==%d and p.y==%d and p.z==%d then return true end
                  end
                  return false
                end
                local localRead, wide, discovery, partial = results[localCheck], results[wideCheck], results[discoverCheck], results[partialCheck]
                local localHerd, herd, traders = results[herdCheck], results[herdDiscovery], results[traderDiscovery]
                local acrossGap = results[distantBlock]
                if not (localRead and wide and discovery and partial and localHerd and herd and traders and acrossGap) then return false end
                return #localRead==0 and tableFound(wide) and tableFound(discovery) and not partial.complete
                  and #localHerd.animals==1 and not localHerd.animals[1].visible
                  and #herd.animals==1 and herd.animals[1].visible and herd.animals[1].distance>24
                  and #traders.villagers==1 and traders.villagers[1].distance>24
                  and acrossGap.ok and acrossGap.block=="bell" and acrossGap.visibilityKnown==false and acrossGap.visible==false
                """.formatted(sites.table.getX(), sites.table.getY(), sites.table.getZ()))),
                "same-skill block, herd and trader lookups did not preserve their scope");
            h.assertTrue(h.getLevel().getChunkSource().getChunkNow(unloaded.x, unloaded.z) == null,
                "discovery caused the absent chunk to load");
            if (!crowded[0]) {
                crowded[0] = true;
                for (int i = 0; i < 17; i++) extra.add(spawn(h, EntityType.SHEEP, sites.start.offset(28 + i % 6, 0, i % 3)));
                ids[4] = Wayfolk.devInspect(name, "inspect_livestock", "{}");
            }
            receive(h, ids, replies, 4);
            var capped = json(replies[4]);
            h.assertTrue(capped.get("truncated").getAsBoolean() && !capped.get("complete").getAsBoolean()
                && capped.getAsJsonArray("animals").size() == 16, "partial herd results were described as complete");
            h.getLevel().setChunkForced(bellChunk.x, bellChunk.z, false);
            extra.forEach(Mob::discard);
            sites.remove();
            WayfolkTests.despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 480, batch = "unloaded_entity_sight_gap")
    public static void trackedEntitiesAcrossAnUnloadedGapAreUnknownUntilSightOpens(GameTestHelper h) {
        var level = h.getLevel();
        var isolated = h.absolutePos(new BlockPos(7, 1, 7)).east(4096);
        var start = new BlockPos(isolated.getX(), 128, isolated.getZ());
        var cowCell = start.east(96);
        var traderCell = cowCell.south();
        var gap = new ChunkPos(start.east(48));
        var forced = new java.util.LinkedHashSet<ChunkPos>();
        java.util.function.Consumer<BlockPos> loadForFixture = cell -> {
            var chunk = new ChunkPos(cell);
            if (forced.add(chunk)) {
                level.setChunkForced(chunk.x, chunk.z, true);
                level.getChunk(chunk.x, chunk.z);
            }
        };
        loadForFixture.accept(start);
        loadForFixture.accept(cowCell);
        level.setBlockAndUpdate(start.below(), Blocks.STONE.defaultBlockState());
        Mob[] animals = {null, null};
        var name = "UnloadedSight";
        h.assertTrue(Folks.spawn(level.getServer(), name), "could not spawn the unloaded-gap observer");
        var eyeBase = Vec3.atBottomCenterOf(start);
        var folk = Folks.get(name);
        folk.teleportTo(level, eyeBase.x, eyeBase.y, eyeBase.z, 0, 0);
        folk.setNoGravity(true);
        WayfolkTests.lua(name, "function update() end");
        long[] ids = new long[4];
        String[] replies = new String[ids.length];
        h.succeedWhen(() -> {
            if (ids[0] == 0) {
                h.assertTrue(folk.isAlive() && folk.distanceToSqr(eyeBase) < .04, "the observer left the test viewpoint");
                h.assertTrue(level.isPositionEntityTicking(cowCell), "the far chunk has not begun ticking entities");
                if (animals[0] == null) {
                    animals[0] = spawn(h, EntityType.COW, cowCell);
                    animals[1] = spawn(h, EntityType.VILLAGER, traderCell);
                }
                h.assertTrue(level.getEntity(animals[0].getUUID()) == animals[0]
                    && level.getEntity(animals[1].getUUID()) == animals[1], "the far entities are not tracked yet");
                for (var animal : animals) {
                    h.assertTrue(folk.distanceTo(animal) > 24 && folk.distanceTo(animal) < 128,
                        "the tracked animal moved outside the intended sight test: " + animal.position());
                    h.assertTrue(!Queries.loadedSightPath(level, folk.getEyePosition(), animal.getEyePosition()),
                        "the sight ray missed the unloaded gap");
                }
                h.assertTrue(level.getChunkSource().getChunkNow(gap.x, gap.z) == null,
                    "the intervening chunk must be absent before the sight query");
                ids[0] = Wayfolk.devInspect(name, "inspect_livestock", "{}");
                ids[1] = Wayfolk.devInspect(name, "inspect_villagers", "{}");
            }
            receive(h, ids, replies, 0);
            receive(h, ids, replies, 1);
            if (ids[2] == 0) {
                checkUnknownSight(h, json(replies[0]), "animals");
                checkUnknownSight(h, json(replies[1]), "villagers");
                h.assertTrue(level.getChunkSource().getChunkNow(gap.x, gap.z) == null,
                    "entity observation loaded the intervening chunk");
                for (int dx = 16; dx < 96; dx += 16) loadForFixture.accept(start.east(dx));
                h.assertTrue(folk.hasLineOfSight(animals[0]) && folk.hasLineOfSight(animals[1]),
                    "the loaded test ray is obstructed");
                ids[2] = Wayfolk.devInspect(name, "inspect_livestock", "{}");
                ids[3] = Wayfolk.devInspect(name, "inspect_villagers", "{}");
            }
            receive(h, ids, replies, 2);
            receive(h, ids, replies, 3);
            checkOnly(h, json(replies[2]), "animals", animals[0]);
            checkOnly(h, json(replies[3]), "villagers", animals[1]);
            h.assertTrue(json(replies[2]).get("complete").getAsBoolean() && json(replies[3]).get("complete").getAsBoolean(),
                "the now-observable sight line was still marked incomplete");
            for (var animal : animals) animal.discard();
            WayfolkTests.despawn(h, name);
            for (var chunk : forced) level.setChunkForced(chunk.x, chunk.z, false);
        });
    }

    private static void checkUnknownSight(GameTestHelper h, JsonObject result, String key) {
        h.assertTrue(result.get("ok").getAsBoolean() && result.getAsJsonArray(key).isEmpty()
            && !result.get("complete").getAsBoolean() && !result.get("truncated").getAsBoolean(),
            "the " + key + " behind an unloaded gap must remain unconfirmed: " + result);
    }

    private static JsonObject json(String result) {
        return JsonParser.parseString(result).getAsJsonObject();
    }

    private static void receive(GameTestHelper h, long[] ids, String[] replies, int i) {
        h.assertTrue(ids[i] != 0, "query has not been sent: " + i);
        if (replies[i] == null || replies[i].isEmpty()) replies[i] = Wayfolk.devInspectResult(ids[i]);
        h.assertTrue(!replies[i].isEmpty(), "query is pending: " + i);
    }

    private static void checkOnly(GameTestHelper h, JsonObject result, String key, Mob expected) {
        var rows = result.getAsJsonArray(key);
        h.assertTrue(result.get("ok").getAsBoolean() && !result.has("radius")
            && rows.size() == 1 && rows.get(0).getAsJsonObject().get("uuid").getAsString().equals(expected.getUUID().toString()),
            "wider visible " + key + " did not match the real sight line");
    }
}
