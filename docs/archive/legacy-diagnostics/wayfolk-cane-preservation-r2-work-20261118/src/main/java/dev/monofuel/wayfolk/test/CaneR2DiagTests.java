package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.LightLayer;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.CropBlock;
import net.minecraft.world.level.block.FarmBlock;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraftforge.common.MinecraftForge;
import net.minecraftforge.event.entity.EntityJoinLevelEvent;
import net.minecraftforge.event.level.BlockEvent;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

/**
 * Diagnostics for wheat loss in the requested sugar-cane case: passive world
 * observation of the original case and a vanilla-only farmland update.
 */
@GameTestHolder("wayfolk_cane_r2")
@PrefixGameTestTemplate(false)
public class CaneR2DiagTests {
    private static final Logger LOG = LoggerFactory.getLogger("WayfolkCaneR2");
    private static final Set<BlockPos> WATCHED = ConcurrentHashMap.newKeySet();
    private static boolean listening;

    private static void listen() {
        if (listening) return;
        listening = true;
        MinecraftForge.EVENT_BUS.addListener((EntityJoinLevelEvent e) -> {
            if (e.getLevel().isClientSide() || !(e.getEntity() instanceof ItemEntity item)) return;
            ItemStack stack = item.getItem();
            if (!stack.is(Items.WHEAT_SEEDS) && !stack.is(Items.WHEAT)) return;
            for (BlockPos at : WATCHED) {
                if (item.position().distanceToSqr(at.getX() + 0.5, at.getY() + 0.5, at.getZ() + 0.5) <= 2.25) {
                    LOG.warn("crop drop at watched {}: {} x{} gameTime={}", at, stack.getItem(), stack.getCount(), e.getLevel().getGameTime(), new Throwable("drop origin"));
                }
            }
        });
        MinecraftForge.EVENT_BUS.addListener((BlockEvent.BreakEvent e) -> {
            for (BlockPos at : WATCHED) if (e.getPos().distManhattan(at) <= 1)
                LOG.warn("break event near watched {}: pos={} state={} player={}", at, e.getPos(), e.getState(), e.getPlayer().getGameProfile().getName(), new Throwable("break origin"));
        });
        MinecraftForge.EVENT_BUS.addListener((BlockEvent.FarmlandTrampleEvent e) -> {
            for (BlockPos at : WATCHED) if (e.getPos().distManhattan(at) <= 1)
                LOG.warn("trample event near watched {}: pos={} entity={} fall={}", at, e.getPos(), e.getEntity(), e.getFallDistance(), new Throwable("trample origin"));
        });
    }

    private static String light(GameTestHelper h, BlockPos rel) {
        var level = h.getLevel();
        BlockPos at = h.absolutePos(rel);
        BlockState crop = level.getBlockState(at);
        return "raw=" + level.getRawBrightness(at, 0) + " sky=" + level.getBrightness(LightLayer.SKY, at)
            + " block=" + level.getBrightness(LightLayer.BLOCK, at) + " seeSky=" + level.canSeeSky(at)
            + " wheatCanSurvive=" + Blocks.WHEAT.defaultBlockState().canSurvive(level, at)
            + " crop=" + crop + " soil=" + level.getBlockState(at.below());
    }

    /** Logs wheat, soil, light and bot state every tick the observation changes. */
    private static void observe(GameTestHelper h, String tag) {
        listen();
        BlockPos crop = new BlockPos(8, 1, 6);
        WATCHED.add(h.absolutePos(crop));
        String[] last = {""};
        boolean[] missing = {false}, seen = {false};
        h.onEachTick(() -> {
            try {
                var level = h.getLevel();
                BlockPos at = h.absolutePos(crop);
                BlockState wheat = level.getBlockState(at), soil = level.getBlockState(at.below());
                String bots = "";
                for (String name : Folks.names().toArray(new String[0])) {
                    FolkPlayer folk = Folks.get(name);
                    if (folk == null || folk.serverLevel() != level || folk.position().distanceToSqr(at.getX(), at.getY(), at.getZ()) > 400) continue;
                    bots += name + "@" + h.relativeVec(folk.position()) + " fall=" + folk.fallDistance + " ground=" + folk.onGround()
                        + " neutral=" + folk.inputsNeutral() + " hand=" + folk.getMainHandItem().getItem() + "; ";
                }
                String state = wheat + " | " + soil + " | raw=" + level.getRawBrightness(at, 0) + " seeSky=" + level.canSeeSky(at);
                if (!state.equals(last[0])) {
                    LOG.info("[{}] t={} gameTime={} {} | bots: {}", tag, h.getTick(), level.getGameTime(), state, bots);
                    last[0] = state;
                }
                if (wheat.is(Blocks.WHEAT)) seen[0] = true;
                if (seen[0] && !missing[0] && !wheat.is(Blocks.WHEAT)) {
                    missing[0] = true;
                    LOG.warn("[{}] FIRST MISSING wheat t={} gameTime={} soil={} {} | bots: {}", tag, h.getTick(), level.getGameTime(), soil, light(h, crop), bots);
                }
            } catch (RuntimeException e) {
                LOG.error("[{}] observer failed", tag, e);
            }
        });
    }

    /** The original fixture's crop cells, copied from the unchanged requested-cane case. */
    private static void originalCropCells(GameTestHelper h) {
        WayfolkTests.floor(h); h.setBlock(5,1,3,Blocks.CHEST);
        h.setBlock(9,0,6,Blocks.WATER);
        h.setBlock(10,-1,6,Blocks.STONE); h.setBlock(10,0,6,Blocks.SAND);
        h.setBlock(9,0,7,Blocks.GRASS_BLOCK); h.setBlock(9,0,5,Blocks.DIRT);
        h.setBlock(8,0,6,Blocks.FARMLAND);
    }

    private static void plantWheat(GameTestHelper h) {
        h.setBlock(8,1,6,Blocks.WHEAT.defaultBlockState().setValue(CropBlock.AGE,4));
        h.setBlock(10,1,6,Blocks.SNOW);
        h.setBlock(9,1,7,Blocks.SNOW.defaultBlockState().setValue(net.minecraft.world.level.block.SnowLayerBlock.LAYERS,5));
        h.setBlock(13,1,6,Blocks.SNOW.defaultBlockState().setValue(net.minecraft.world.level.block.SnowLayerBlock.LAYERS,8));
    }

    /** Runs the exact vanilla farmland random tick that ServerLevel.tickChunk would run. */
    private static void vanillaFarmlandTick(GameTestHelper h, String tag) {
        var level = h.getLevel();
        BlockPos soil = h.absolutePos(new BlockPos(8,0,6));
        LOG.info("[{}] before farmland tick: moisture={} {}", tag, level.getBlockState(soil).getValue(FarmBlock.MOISTURE), light(h, new BlockPos(8,1,6)));
        level.getBlockState(soil).randomTick(level, soil, level.random);
        LOG.info("[{}] after farmland tick: soil={} {}", tag, level.getBlockState(soil), light(h, new BlockPos(8,1,6)));
    }

    @GameTest(template = "empty16", timeoutTicks = 200, batch = "cane_r2_vanilla_dark")
    public static void darkOriginalFixtureVanillaFarmlandTick(GameTestHelper h) {
        listen();
        originalCropCells(h); plantWheat(h);
        WATCHED.add(h.absolutePos(new BlockPos(8,1,6)));
        h.startSequence().thenExecuteAfter(20, () -> {
            vanillaFarmlandTick(h, "dark");
            h.assertBlockPresent(Blocks.FARMLAND, new BlockPos(8,0,6));
            h.assertTrue(h.getBlockState(new BlockPos(8,0,6)).getValue(FarmBlock.MOISTURE) == 7, "farmland did not hydrate");
            h.assertBlockPresent(Blocks.AIR, new BlockPos(8,1,6));
        }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 200, batch = "cane_r2_vanilla_lit")
    public static void litFixtureVanillaFarmlandTick(GameTestHelper h) {
        listen();
        originalCropCells(h); h.setBlock(7,0,6,Blocks.GLOWSTONE);
        WATCHED.add(h.absolutePos(new BlockPos(8,1,6)));
        h.startSequence()
            .thenWaitUntil(() -> h.assertTrue(h.getLevel().getRawBrightness(h.absolutePos(new BlockPos(8,1,6)), 0) >= 8, "light pending"))
            .thenExecute(() -> plantWheat(h))
            .thenExecuteAfter(20, () -> {
                vanillaFarmlandTick(h, "lit");
                h.assertTrue(h.getBlockState(new BlockPos(8,0,6)).getValue(FarmBlock.MOISTURE) == 7, "farmland did not hydrate");
                h.assertBlockPresent(Blocks.WHEAT, new BlockPos(8,1,6));
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 4000, batch = "cane_r2_observed_1", required = false)
    public static void observedOriginal1(GameTestHelper h) { observe(h, "obs1"); WayfolkTests.requestedSugarCanePlantsSharedSuppliesAcrossReload(h); }
    @GameTest(template = "empty16", timeoutTicks = 4000, batch = "cane_r2_observed_2", required = false)
    public static void observedOriginal2(GameTestHelper h) { observe(h, "obs2"); WayfolkTests.requestedSugarCanePlantsSharedSuppliesAcrossReload(h); }
    @GameTest(template = "empty16", timeoutTicks = 4000, batch = "cane_r2_observed_3", required = false)
    public static void observedOriginal3(GameTestHelper h) { observe(h, "obs3"); WayfolkTests.requestedSugarCanePlantsSharedSuppliesAcrossReload(h); }
    @GameTest(template = "empty16", timeoutTicks = 4000, batch = "cane_r2_observed_4", required = false)
    public static void observedOriginal4(GameTestHelper h) { observe(h, "obs4"); WayfolkTests.requestedSugarCanePlantsSharedSuppliesAcrossReload(h); }
    @GameTest(template = "empty16", timeoutTicks = 4000, batch = "cane_r2_observed_5", required = false)
    public static void observedOriginal5(GameTestHelper h) { observe(h, "obs5"); WayfolkTests.requestedSugarCanePlantsSharedSuppliesAcrossReload(h); }
    @GameTest(template = "empty16", timeoutTicks = 4000, batch = "cane_r2_observed_6", required = false)
    public static void observedOriginal6(GameTestHelper h) { observe(h, "obs6"); WayfolkTests.requestedSugarCanePlantsSharedSuppliesAcrossReload(h); }
    @GameTest(template = "empty16", timeoutTicks = 4000, batch = "cane_r2_observed_7", required = false)
    public static void observedOriginal7(GameTestHelper h) { observe(h, "obs7"); WayfolkTests.requestedSugarCanePlantsSharedSuppliesAcrossReload(h); }
    @GameTest(template = "empty16", timeoutTicks = 4000, batch = "cane_r2_observed_8", required = false)
    public static void observedOriginal8(GameTestHelper h) { observe(h, "obs8"); WayfolkTests.requestedSugarCanePlantsSharedSuppliesAcrossReload(h); }
}
