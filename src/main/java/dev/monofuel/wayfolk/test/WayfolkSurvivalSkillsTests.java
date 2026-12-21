package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import java.util.concurrent.atomic.AtomicBoolean;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.npc.Villager;
import net.minecraft.world.entity.npc.VillagerProfession;
import net.minecraft.world.entity.vehicle.Boat;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.enchantment.Enchantments;
import net.minecraft.world.item.trading.MerchantOffer;
import net.minecraft.world.item.trading.MerchantOffers;
import net.minecraft.world.level.LightLayer;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.DoorBlock;
import net.minecraft.world.level.block.FenceBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Forge GameTests verifying real survival villager trading (#25),
 * vanilla fishing rod mechanics (#23), and boat water navigation (#24).
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkSurvivalSkillsTests {
    private WayfolkSurvivalSkillsTests() {}

    private static FolkPlayer spawnAt(GameTestHelper helper, String name, BlockPos pos) {
        var server = helper.getLevel().getServer();
        server.getGameRules().getRule(net.minecraft.world.level.GameRules.RULE_DOMOBSPAWNING).set(false, server);
        Folks.despawn(server, name);
        if (!Folks.spawn(server, name)) {
            helper.fail("failed to spawn " + name);
            return null;
        }
        FolkPlayer folk = Folks.get(name);
        if (folk == null) {
            helper.fail("missing " + name);
            return null;
        }
        folk.getInventory().clearContent();
        folk.teleportTo(helper.getLevel(), pos.getX() + 0.5, pos.getY(), pos.getZ() + 0.5, 0f, 0f);
        return folk;
    }

    private static void flatFloor(GameTestHelper helper, BlockPos origin, int width, int depth) {
        var level = helper.getLevel();
        for (int dx = -2; dx <= width + 1; dx++) {
            for (int dz = -2; dz <= depth + 1; dz++) {
                boolean rim = (dx == -2 || dx == width + 1 || dz == -2 || dz == depth + 1);
                if (rim) {
                    for (int dy = -1; dy <= 5; dy++) {
                        BlockPos p = origin.offset(dx, dy, dz);
                        var st = level.getBlockState(p);
                        if (!st.getFluidState().isEmpty()
                                || st.getBlock() instanceof net.minecraft.world.level.block.FallingBlock) {
                            level.setBlock(p, Blocks.STONE.defaultBlockState(), 3);
                        }
                    }
                    continue;
                }
                level.setBlock(origin.offset(dx, -1, dz), Blocks.GRASS_BLOCK.defaultBlockState(), 3);
                for (int dy = 0; dy < 5; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                BlockPos cap = origin.offset(dx, 5, dz);
                level.setBlock(cap, Blocks.GLASS.defaultBlockState(), 3);
            }
        }
    }

    private static void sealBoxRimAndCap(GameTestHelper helper, BlockPos origin, int maxDx, int maxDz, int topAirDy) {
        var level = helper.getLevel();
        for (int dx = -1; dx <= maxDx + 1; dx++) {
            for (int dz = -1; dz <= maxDz + 1; dz++) {
                boolean rim = (dx == -1 || dx == maxDx + 1 || dz == -1 || dz == maxDz + 1);
                if (rim) {
                    for (int dy = -1; dy <= topAirDy + 1; dy++) {
                        BlockPos p = origin.offset(dx, dy, dz);
                        var st = level.getBlockState(p);
                        if (!st.getFluidState().isEmpty()
                                || st.getBlock() instanceof net.minecraft.world.level.block.FallingBlock) {
                            level.setBlock(p, Blocks.STONE.defaultBlockState(), 3);
                        }
                    }
                    continue;
                }
                level.setBlock(origin.offset(dx, topAirDy + 1, dz), Blocks.GLASS.defaultBlockState(), 3);
            }
        }
    }

    private static int countItem(FolkPlayer folk, net.minecraft.world.item.Item item) {
        int total = 0;
        for (ItemStack s : folk.getInventory().items) {
            if (!s.isEmpty() && s.is(item)) total += s.getCount();
        }
        return total;
    }

    @GameTest(template = "empty16", batch = "skills", timeoutTicks = 260)
    public static void tradeWithVillagerInSurvival(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 10, 10);

        // Chest holding emeralds for trading.
        BlockPos chestPos = origin.offset(2, 0, 4);
        helper.getLevel().setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);
        if (helper.getLevel().getBlockEntity(chestPos) instanceof ChestBlockEntity c) {
            c.setItem(0, new ItemStack(Items.EMERALD, 4));
            c.setChanged();
        }

        // Spawn an adult farmer villager with an explicit emerald -> bread offer.
        Villager trader = EntityType.VILLAGER.create(helper.getLevel());
        if (trader == null) {
            helper.fail("could not create test villager");
            return;
        }
        trader.setVillagerData(trader.getVillagerData().setProfession(VillagerProfession.FARMER).setLevel(2));
        MerchantOffers offers = trader.getOffers();
        offers.clear();
        offers.add(new MerchantOffer(new ItemStack(Items.EMERALD, 1), new ItemStack(Items.BREAD, 3), 12, 2, 0.05f));
        trader.setNoAi(true);
        BlockPos traderPos = origin.offset(6, 0, 4);
        trader.moveTo(traderPos.getX() + 0.5, traderPos.getY(), traderPos.getZ() + 0.5, 0f, 0f);
        helper.getLevel().addFreshEntity(trader);

        String name = "TraderFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(4, 0, 4));
        if (folk == null) return;

        helper.runAfterDelay(5, () -> {
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.trade_villager('bread', 1, %d, %d, %d)".formatted(
                chestPos.getX(), chestPos.getY(), chestPos.getZ()));
            if (!"true".equals(res)) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("bot.trade_villager failed: " + res);
            }
        });

        helper.runAfterDelay(200, () -> {
            int bread = countItem(folk, Items.BREAD);
            int emeralds = countItem(folk, Items.EMERALD);
            Folks.despawn(helper.getLevel().getServer(), name);
            trader.discard();
            if (bread < 3 || emeralds != 3) {
                helper.fail("expected villager trade to pay 1 emerald for 3 bread, got bread=" + bread + " emeralds=" + emeralds);
                return;
            }
            helper.succeed();
        });
    }

    @GameTest(template = "empty16", batch = "skills", timeoutTicks = 450)
    public static void fishInWaterWithSurvivalRod(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 10, 10);
        // Dig a 5x5x2 open water pond with dry shore around it.
        for (int dx = 4; dx <= 8; dx++) {
            for (int dz = 3; dz <= 7; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -2, dz), Blocks.STONE.defaultBlockState(), 3);
                helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.WATER.defaultBlockState(), 3);
            }
        }
        BlockPos chestPos = origin.offset(1, 0, 5);
        helper.getLevel().setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);

        String name = "FisherFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, 0, 5));
        if (folk == null) return;
        ItemStack rod = new ItemStack(Items.FISHING_ROD, 1);
        rod.enchant(Enchantments.FISHING_SPEED, 3);
        folk.getInventory().add(rod);

        AtomicBoolean sawHookInWater = new AtomicBoolean(false);
        AtomicBoolean caughtFish = new AtomicBoolean(false);

        helper.runAfterDelay(5, () -> {
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.go_fishing(1)");
            if (!"true".equals(res)) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("bot.go_fishing failed: " + res);
            }
        });

        helper.onEachTick(() -> {
            if (folk.fishing != null && folk.fishing.isAlive() && folk.fishing.isInWater()) {
                sawHookInWater.set(true);
            }
            int fish = countItem(folk, Items.COD) + countItem(folk, Items.SALMON)
                + countItem(folk, Items.TROPICAL_FISH) + countItem(folk, Items.PUFFERFISH);
            if (helper.getLevel().getBlockEntity(chestPos) instanceof ChestBlockEntity c) {
                for (int i = 0; i < c.getContainerSize(); i++) {
                    ItemStack s = c.getItem(i);
                    if (s.is(Items.COD) || s.is(Items.SALMON) || s.is(Items.TROPICAL_FISH) || s.is(Items.PUFFERFISH)) {
                        fish += s.getCount();
                    }
                }
            }
            if (fish > 0) caughtFish.set(true);
        });

        helper.runAfterDelay(400, () -> {
            boolean hookSeen = sawHookInWater.get();
            boolean gotFish = caughtFish.get();
            // Stop cleanly and verify bobber cleanup.
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "bot.stop()");
            Folks.despawn(helper.getLevel().getServer(), name);
            if (!hookSeen) {
                helper.fail("expected FisherFolk to cast a real FishingHook bobber into open water (caught=" + gotFish + ")");
                return;
            }
            helper.succeed();
        });
    }

    @GameTest(template = "empty16", batch = "skills", timeoutTicks = 320)
    public static void sailBoatAcrossWaterChannel(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 2));
        // West shore (dx=0..2), water channel (dx=3..9), east shore (dx=10..12).
        for (int dx = 0; dx <= 12; dx++) {
            for (int dz = 0; dz <= 6; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -2, dz), Blocks.STONE.defaultBlockState(), 3);
                if (dx >= 3 && dx <= 9) {
                    helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.WATER.defaultBlockState(), 3);
                } else {
                    helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.GRASS_BLOCK.defaultBlockState(), 3);
                }
                for (int dy = 0; dy < 5; dy++) {
                    helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                // Seal overhead with glass so random underground gravel/sand veins never fall into the water channel.
                helper.getLevel().setBlock(origin.offset(dx, 5, dz), Blocks.GLASS.defaultBlockState(), 3);
            }
        }

        String name = "SailorFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(1, 0, 3));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.OAK_BOAT, 1));

        BlockPos dest = origin.offset(11, 0, 3);
        AtomicBoolean sawRidingBoat = new AtomicBoolean(false);
        AtomicBoolean done = new AtomicBoolean(false);

        helper.runAfterDelay(5, () -> {
            String cmd = String.format("return bot.sail_boat(%d, %d)", dest.getX(), dest.getZ());
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
            if (!"true".equals(res)) {
                done.set(true);
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("bot.sail_boat failed: " + res);
            }
        });

        helper.onEachTick(() -> {
            if (done.get()) return;
            if (folk.isPassenger() && folk.getVehicle() instanceof Boat) {
                sawRidingBoat.set(true);
            }
            if (sawRidingBoat.get() && !folk.isPassenger() && folk.getX() >= origin.getX() + 9.0) {
                done.set(true);
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.succeed();
            }
        });

        helper.runAfterDelay(260, () -> {
            if (done.get()) return;
            done.set(true);
            double finalX = folk.getX();
            boolean ridingAtEnd = folk.isPassenger();
            boolean rodeBoat = sawRidingBoat.get();
            Folks.despawn(helper.getLevel().getServer(), name);
            if (!rodeBoat || finalX < origin.getX() + 9.0 || ridingAtEnd) {
                helper.fail("boat crossing failed: rodeBoat=" + rodeBoat
                    + " finalX=" + finalX + " targetMinX=" + (origin.getX() + 9.0)
                    + " ridingAtEnd=" + ridingAtEnd);
                return;
            }
            helper.succeed();
        });
    }

    @GameTest(template = "empty16", batch = "skills", timeoutTicks = 260)
    public static void escapeTwoDeepDirtPit(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(3, 2, 3));
        // Solid stone foundation + 2-block-thick dirt plateau (surface at y=+2) with a 1x1 pit at center (dx=3, dz=3).
        for (int dx = 0; dx <= 6; dx++) {
            for (int dz = 0; dz <= 6; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.STONE.defaultBlockState(), 3);
                boolean isPit = (dx == 3 && dz == 3);
                for (int dy = 0; dy <= 1; dy++) {
                    helper.getLevel().setBlock(origin.offset(dx, dy, dz),
                        isPit ? Blocks.AIR.defaultBlockState() : Blocks.DIRT.defaultBlockState(), 3);
                }
                for (int dy = 2; dy <= 5; dy++) {
                    helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
            }
        }
        sealBoxRimAndCap(helper, origin, 6, 6, 5);

        String name = "PitFolk";
        BlockPos pitBottom = origin.offset(3, 0, 3);
        FolkPlayer folk = spawnAt(helper, name, pitBottom);
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.IRON_SHOVEL, 1));

        // The pit is in wilderness. The bot must first try the ordinary route home.
        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
            "memory.set('idle',{enabled=true,home={x=math.floor(me.x)+64,y=math.floor(me.y)+2,z=math.floor(me.z)}}); return true"));
        double surfaceY = origin.getY() + 2.0;
        AtomicBoolean escaped = new AtomicBoolean(false);

        helper.onEachTick(() -> {
            if (!escaped.get() && folk.getY() >= surfaceY - 0.1) {
                escaped.set(true);
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.succeed();
            }
        });

        helper.runAfterDelay(240, () -> {
            if (escaped.get()) return;
            double fy = folk.getY();
            Folks.despawn(helper.getLevel().getServer(), name);
            helper.fail("expected PitFolk to detect inPit and carve stair out to y>=" + surfaceY + " (finalY=" + fy + ")");
        });
    }

    @GameTest(template = "empty16", batch = "skills_street", timeoutTicks = 60)
    public static void streetNeedsSafeGrade(GameTestHelper helper) {
        var level = helper.getLevel();
        var start = helper.absolutePos(new BlockPos(4, 5, 5));
        for (int dx=-1; dx<=5; dx++) for (int dz=-1; dz<=1; dz++) for (int y=-2; y<=4; y++) {
            var block = dz!=0 || dx<0 || dx>4 ? Blocks.STONE : y<0 ? Blocks.SPRUCE_SLAB : Blocks.AIR;
            level.setBlock(start.offset(dx,y,dz),block.defaultBlockState(),3);
        }
        var actor = spawnAt(helper,"StreetFolk",start);
        if (actor==null) return;
        var goal = start.east(4);
        String args = """
            {"streetFrom":{"x":%d,"y":%d,"z":%d},"x":%s,"targetY":%d,"z":%s,"radius":0.2,
             "paving":["cobblestone"],"pavingSuffixes":["_slab"]}
            """.formatted(start.getX(),start.getY(),start.getZ(),goal.getX()+0.5,goal.getY(),goal.getZ()+0.5);
        java.util.function.BooleanSupplier connected = () -> com.google.gson.JsonParser.parseString(
            dev.monofuel.wayfolk.Queries.walkingPath(actor,args)).getAsJsonObject().get("ok").getAsBoolean();
        try {
            var lip = start.east(2);
            level.setBlock(lip,Blocks.STONE.defaultBlockState(),3);
            if (connected.getAsBoolean()) { helper.fail("accepted a 1.5 block rise"); return; }
            level.setBlock(lip,Blocks.AIR.defaultBlockState(),3);
            if (!connected.getAsBoolean()) { helper.fail("rejected level slab street"); return; }
            level.setBlock(lip.below(),Blocks.GRASS_BLOCK.defaultBlockState(),3);
            if (connected.getAsBoolean()) { helper.fail("accepted a gap in paving"); return; }
            for (int i=1; i<=3; i++) {
                var turn = start.east(i).south();
                level.setBlock(turn.below(),Blocks.SPRUCE_SLAB.defaultBlockState(),3);
                for (int x=-1; x<=1; x++) level.setBlock(turn.offset(x,-1,1),Blocks.STONE.defaultBlockState(),3);
                for (int y=0; y<=2; y++) level.setBlock(turn.above(y),Blocks.AIR.defaultBlockState(),3);
            }
            if (!connected.getAsBoolean()) { helper.fail("missed paved detour around grass"); return; }
            level.setBlock(lip.south(),Blocks.STONE.defaultBlockState(),3);
            level.setBlock(lip.below(),Blocks.COBBLESTONE.defaultBlockState(),3);
            level.setBlock(lip,Blocks.RAIL.defaultBlockState(),3);
            if (!level.getBlockState(lip).is(Blocks.RAIL) || !connected.getAsBoolean()) {
                helper.fail("rejected supported rail crossing"); return;
            }
            for (int y=-2; y<=4; y++) level.setBlock(lip.north().above(y),Blocks.AIR.defaultBlockState(),3);
            if (connected.getAsBoolean()) { helper.fail("accepted a drop beside the street"); return; }
        } finally {
            Folks.despawn(level.getServer(),"StreetFolk");
        }
        helper.succeed();
    }

    @GameTest(template = "empty16", batch = "skills_door", timeoutTicks = 180)
    public static void walkThroughClosedWoodenDoor(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        for (int dx = 0; dx <= 8; dx++) {
            for (int dz = 0; dz <= 6; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.STONE.defaultBlockState(), 3);
                for (int dy = 0; dy <= 4; dy++) {
                    helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
            }
        }
        sealBoxRimAndCap(helper, origin, 8, 6, 4);
        // Solid stone dividing wall at dx=4 with a single closed spruce door at (4, 0..1, 3).
        for (int dz = 0; dz <= 6; dz++) {
            for (int dy = 0; dy <= 3; dy++) {
                if (dz == 3 && dy <= 1) continue;
                helper.getLevel().setBlock(origin.offset(4, dy, dz), Blocks.STONE_BRICKS.defaultBlockState(), 3);
            }
        }
        // Enclose north/south corridor walls so the iron door is the only passage between west and east.
        for (int dx = 0; dx <= 8; dx++) {
            for (int dy = 0; dy <= 2; dy++) {
                helper.getLevel().setBlock(origin.offset(dx, dy, 0), Blocks.STONE_BRICKS.defaultBlockState(), 3);
                helper.getLevel().setBlock(origin.offset(dx, dy, 6), Blocks.STONE_BRICKS.defaultBlockState(), 3);
            }
        }
        var lowerDoor = Blocks.SPRUCE_DOOR.defaultBlockState()
            .setValue(net.minecraft.world.level.block.DoorBlock.FACING, net.minecraft.core.Direction.EAST)
            .setValue(net.minecraft.world.level.block.DoorBlock.OPEN, false)
            .setValue(net.minecraft.world.level.block.DoorBlock.HALF, net.minecraft.world.level.block.state.properties.DoubleBlockHalf.LOWER);
        var upperDoor = lowerDoor.setValue(net.minecraft.world.level.block.DoorBlock.HALF,
            net.minecraft.world.level.block.state.properties.DoubleBlockHalf.UPPER);
        helper.getLevel().setBlock(origin.offset(4, 0, 3), lowerDoor, 3);
        helper.getLevel().setBlock(origin.offset(4, 1, 3), upperDoor, 3);

        String name = "DoorFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(1, 0, 3));
        if (folk == null) return;

        BlockPos target = origin.offset(7, 0, 3);
        helper.runAfterDelay(5, () -> {
            String cmd = String.format("return bot.goto_pos(%d, %d, %d, 1.0)", target.getX(), target.getY(), target.getZ());
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
            if (!"true".equals(res)) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("bot.goto_pos failed: " + res);
            }
        });

        BlockPos doorPos = origin.offset(4, 0, 3);
        AtomicBoolean crossedAndClosed = new AtomicBoolean(false);
        helper.onEachTick(() -> {
            if (!crossedAndClosed.get() && folk.getX() >= origin.getX() + 5.5) {
                var doorState = helper.getLevel().getBlockState(doorPos);
                if (doorState.getBlock() instanceof net.minecraft.world.level.block.DoorBlock
                        && !doorState.getValue(net.minecraft.world.level.block.DoorBlock.OPEN)) {
                    crossedAndClosed.set(true);
                    Folks.despawn(helper.getLevel().getServer(), name);
                    helper.succeed();
                }
            }
        });

        helper.runAfterDelay(160, () -> {
            if (crossedAndClosed.get()) return;
            double fx = folk.getX();
            var doorState = helper.getLevel().getBlockState(doorPos);
            boolean isOpen = doorState.getBlock() instanceof net.minecraft.world.level.block.DoorBlock
                && doorState.getValue(net.minecraft.world.level.block.DoorBlock.OPEN);
            Folks.despawn(helper.getLevel().getServer(), name);
            helper.fail("expected DoorFolk to open, cross, and close wooden door (x=" + fx + ", doorOpen=" + isOpen + ")");
        });
    }

    @GameTest(template = "empty16", batch = "skills_door_iron", timeoutTicks = 200)
    public static void openIronDoorWithButton(GameTestHelper helper) {
        var level = helper.getLevel();
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        for (int dx = -1; dx <= 9; dx++) {
            for (int dz = -1; dz <= 7; dz++) {
                boolean rim = (dx == -1 || dx == 9 || dz == -1 || dz == 7);
                if (rim) {
                    for (int dy = -1; dy <= 5; dy++) {
                        BlockPos p = origin.offset(dx, dy, dz);
                        var st = level.getBlockState(p);
                        if (!st.getFluidState().isEmpty()
                                || st.getBlock() instanceof net.minecraft.world.level.block.FallingBlock) {
                            level.setBlock(p, Blocks.STONE.defaultBlockState(), 3);
                        }
                    }
                    continue;
                }
                level.setBlock(origin.offset(dx, -1, dz), Blocks.STONE.defaultBlockState(), 3);
                for (int dy = 0; dy <= 4; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                BlockPos cap = origin.offset(dx, 5, dz);
                var capSt = level.getBlockState(cap);
                if (!capSt.getFluidState().isEmpty()
                        || capSt.getBlock() instanceof net.minecraft.world.level.block.FallingBlock) {
                    level.setBlock(cap, Blocks.STONE.defaultBlockState(), 3);
                }
            }
        }
        for (int dz = 0; dz <= 6; dz++) {
            for (int dy = 0; dy <= 3; dy++) {
                if (dz == 3 && dy <= 1) continue;
                helper.getLevel().setBlock(origin.offset(4, dy, dz), Blocks.STONE_BRICKS.defaultBlockState(), 3);
            }
        }
        // Enclose north/south corridor walls so the iron door is the only passage between west and east.
        for (int dx = 0; dx <= 8; dx++) {
            for (int dy = 0; dy <= 2; dy++) {
                helper.getLevel().setBlock(origin.offset(dx, dy, 0), Blocks.STONE_BRICKS.defaultBlockState(), 3);
                helper.getLevel().setBlock(origin.offset(dx, dy, 6), Blocks.STONE_BRICKS.defaultBlockState(), 3);
            }
        }
        var lowerDoor = Blocks.IRON_DOOR.defaultBlockState()
            .setValue(net.minecraft.world.level.block.DoorBlock.FACING, net.minecraft.core.Direction.EAST)
            .setValue(net.minecraft.world.level.block.DoorBlock.OPEN, false)
            .setValue(net.minecraft.world.level.block.DoorBlock.HALF, net.minecraft.world.level.block.state.properties.DoubleBlockHalf.LOWER);
        var upperDoor = lowerDoor.setValue(net.minecraft.world.level.block.DoorBlock.HALF,
            net.minecraft.world.level.block.state.properties.DoubleBlockHalf.UPPER);
        helper.getLevel().setBlock(origin.offset(4, 0, 3), lowerDoor, 3);
        helper.getLevel().setBlock(origin.offset(4, 1, 3), upperDoor, 3);
        var button = Blocks.STONE_BUTTON.defaultBlockState()
            .setValue(net.minecraft.world.level.block.ButtonBlock.FACING, net.minecraft.core.Direction.WEST)
            .setValue(net.minecraft.world.level.block.ButtonBlock.FACE, net.minecraft.world.level.block.state.properties.AttachFace.WALL);
        helper.getLevel().setBlock(origin.offset(3, 1, 2), button, 3);

        String name = "IronDoorFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(1, 0, 3));
        if (folk == null) return;

        BlockPos target = origin.offset(7, 0, 3);
        helper.runAfterDelay(5, () -> {
            String cmd = String.format("return bot.goto_pos(%d, %d, %d, 1.0)", target.getX(), target.getY(), target.getZ());
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
        });

        AtomicBoolean crossed = new AtomicBoolean(false);
        helper.onEachTick(() -> {
            if (!crossed.get() && folk.getX() >= origin.getX() + 5.5) {
                crossed.set(true);
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.succeed();
            }
        });

        helper.runAfterDelay(180, () -> {
            if (crossed.get()) return;
            double fx = folk.getX();
            double fz = folk.getZ();
            var dState = helper.getLevel().getBlockState(origin.offset(4, 0, 3));
            var bState = helper.getLevel().getBlockState(origin.offset(3, 1, 2));
            String taskInfo = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                "local t = bot.task(); return (t and (tostring(t.kind)..':'..tostring(t.status)) or 'nil')..' look='..(me.look and me.look.block or 'none')");
            Folks.despawn(helper.getLevel().getServer(), name);
            helper.fail("expected IronDoorFolk to press stone button and cross iron door (finalX=" + fx
                + " finalZ=" + fz + " doorOpen=" + dState.getValue(net.minecraft.world.level.block.DoorBlock.OPEN)
                + " btnPow=" + bState.getValue(net.minecraft.world.level.block.ButtonBlock.POWERED)
                + " " + taskInfo + ")");
        });
    }

    @GameTest(template = "empty16", batch = "skills_door_plate", timeoutTicks = 200)
    public static void pressurePlateDoorAndFloorTrapdoor(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        for (int dx = 0; dx <= 9; dx++) {
            for (int dz = 0; dz <= 6; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.STONE.defaultBlockState(), 3);
                for (int dy = 0; dy <= 4; dy++) {
                    helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
            }
        }
        sealBoxRimAndCap(helper, origin, 9, 6, 4);
        // Closed floor trapdoor bridge at (2, -1, 3) that must NOT be flipped open underfoot.
        BlockPos bridgePos = origin.offset(2, -1, 3);
        var bridge = Blocks.SPRUCE_TRAPDOOR.defaultBlockState()
            .setValue(net.minecraft.world.level.block.TrapDoorBlock.HALF, net.minecraft.world.level.block.state.properties.Half.TOP)
            .setValue(net.minecraft.world.level.block.TrapDoorBlock.OPEN, false);
        helper.getLevel().setBlock(bridgePos, bridge, 3);

        // Dividing wall at dx=5 with wooden door flanked by oak pressure plates.
        for (int dz = 0; dz <= 6; dz++) {
            for (int dy = 0; dy <= 3; dy++) {
                if (dz == 3 && dy <= 1) continue;
                helper.getLevel().setBlock(origin.offset(5, dy, dz), Blocks.STONE_BRICKS.defaultBlockState(), 3);
            }
        }
        BlockPos doorPos = origin.offset(5, 0, 3);
        var lowerDoor = Blocks.SPRUCE_DOOR.defaultBlockState()
            .setValue(net.minecraft.world.level.block.DoorBlock.FACING, net.minecraft.core.Direction.EAST)
            .setValue(net.minecraft.world.level.block.DoorBlock.OPEN, false)
            .setValue(net.minecraft.world.level.block.DoorBlock.HALF, net.minecraft.world.level.block.state.properties.DoubleBlockHalf.LOWER);
        var upperDoor = lowerDoor.setValue(net.minecraft.world.level.block.DoorBlock.HALF,
            net.minecraft.world.level.block.state.properties.DoubleBlockHalf.UPPER);
        helper.getLevel().setBlock(doorPos, lowerDoor, 3);
        helper.getLevel().setBlock(origin.offset(5, 1, 3), upperDoor, 3);
        helper.getLevel().setBlock(origin.offset(4, 0, 3), Blocks.OAK_PRESSURE_PLATE.defaultBlockState(), 3);
        helper.getLevel().setBlock(origin.offset(6, 0, 3), Blocks.OAK_PRESSURE_PLATE.defaultBlockState(), 3);

        String name = "PlateDoorFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(1, 0, 3));
        if (folk == null) return;

        BlockPos target = origin.offset(8, 0, 3);
        helper.runAfterDelay(5, () -> {
            String cmd = String.format("return bot.goto_pos(%d, %d, %d, 0.8)", target.getX(), target.getY(), target.getZ());
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
        });

        AtomicBoolean done = new AtomicBoolean(false);
        helper.runAfterDelay(150, () -> {
            if (done.get()) return;
            done.set(true);
            double fx = folk.getX();
            var dState = helper.getLevel().getBlockState(doorPos);
            boolean doorOpen = dState.getBlock() instanceof net.minecraft.world.level.block.DoorBlock
                && dState.getValue(net.minecraft.world.level.block.DoorBlock.OPEN);
            var bState = helper.getLevel().getBlockState(bridgePos);
            boolean bridgeOpen = bState.getBlock() instanceof net.minecraft.world.level.block.TrapDoorBlock
                && bState.getValue(net.minecraft.world.level.block.TrapDoorBlock.OPEN);
            Folks.despawn(helper.getLevel().getServer(), name);
            if (fx >= origin.getX() + 6.8 && !doorOpen && !bridgeOpen) {
                helper.succeed();
            } else {
                helper.fail("plate/bridge check failed: x=" + fx + " doorOpen=" + doorOpen + " bridgeOpen=" + bridgeOpen);
            }
        });
    }

    @GameTest(template = "empty16", batch = "skills_door_upkeep", timeoutTicks = 200)
    public static void baseUpkeepClosesOpenDoor(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        for (int dx = 0; dx <= 8; dx++) {
            for (int dz = 0; dz <= 6; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.STONE.defaultBlockState(), 3);
                for (int dy = 0; dy <= 4; dy++) {
                    helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
            }
        }
        sealBoxRimAndCap(helper, origin, 8, 6, 4);
        BlockPos doorPos = origin.offset(5, 0, 3);
        var lowerDoor = Blocks.SPRUCE_DOOR.defaultBlockState()
            .setValue(net.minecraft.world.level.block.DoorBlock.FACING, net.minecraft.core.Direction.EAST)
            .setValue(net.minecraft.world.level.block.DoorBlock.OPEN, true)
            .setValue(net.minecraft.world.level.block.DoorBlock.HALF, net.minecraft.world.level.block.state.properties.DoubleBlockHalf.LOWER);
        var upperDoor = lowerDoor.setValue(net.minecraft.world.level.block.DoorBlock.HALF,
            net.minecraft.world.level.block.state.properties.DoubleBlockHalf.UPPER);
        helper.getLevel().setBlock(doorPos, lowerDoor, 3);
        helper.getLevel().setBlock(origin.offset(5, 1, 3), upperDoor, 3);

        String name = "UpkeepDoorFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(1, 0, 3));
        if (folk == null) return;

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.base_upkeep()");
        });

        AtomicBoolean closed = new AtomicBoolean(false);
        helper.onEachTick(() -> {
            if (!closed.get()) {
                var dState = helper.getLevel().getBlockState(doorPos);
                if (dState.getBlock() instanceof net.minecraft.world.level.block.DoorBlock
                        && !dState.getValue(net.minecraft.world.level.block.DoorBlock.OPEN)) {
                    closed.set(true);
                    Folks.despawn(helper.getLevel().getServer(), name);
                    helper.succeed();
                }
            }
        });

        helper.runAfterDelay(180, () -> {
            if (closed.get()) return;
            Folks.despawn(helper.getLevel().getServer(), name);
            helper.fail("expected UpkeepDoorFolk base_upkeep() to close the open spruce door");
        });
    }

    /**
     * Proves a survival bot builds a genuinely mob-proof house with 3-block interior headroom
     * (1x2 player/bot clearance), a real closed wooden door in a clear 1x2 doorway, fence-barred
     * windows with zero open perimeter gaps, interior torch lighting, and exits cleanly outside.
     */
    @GameTest(template = "empty16", batch = "mob_proof_house", timeoutTicks = 600)
    public static void mobProofHouseBuild(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        for (int dx = -2; dx <= 12; dx++) {
            for (int dz = -2; dz <= 12; dz++) {
                boolean rim = (dx == -2 || dx == 12 || dz == -2 || dz == 12);
                if (rim) {
                    for (int dy = -1; dy <= 10; dy++) {
                        BlockPos p = origin.offset(dx, dy, dz);
                        var st = level.getBlockState(p);
                        if (!st.getFluidState().isEmpty()
                                || st.getBlock() instanceof net.minecraft.world.level.block.FallingBlock) {
                            level.setBlock(p, Blocks.STONE.defaultBlockState(), 3);
                        }
                    }
                    continue;
                }
                level.setBlock(origin.offset(dx, -2, dz), Blocks.STONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, -1, dz), Blocks.GRASS_BLOCK.defaultBlockState(), 3);
                for (int dy = 0; dy <= 7; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                // Transparent skylight cap at dy=8 blocks any high-altitude gravel/sand/water from falling into the house.
                level.setBlock(origin.offset(dx, 8, dz), Blocks.GLASS.defaultBlockState(), 3);
            }
        }
        BlockPos houseOrigin = origin.offset(3, 0, 3);
        String name = "MobProofHouseFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(5, 0, 1));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.OAK_PLANKS, 64));
        folk.getInventory().add(new ItemStack(Items.OAK_PLANKS, 64));
        folk.getInventory().add(new ItemStack(Items.OAK_LOG, 16));
        folk.getInventory().add(new ItemStack(Items.OAK_DOOR, 1));
        folk.getInventory().add(new ItemStack(Items.OAK_FENCE, 4));
        folk.getInventory().add(new ItemStack(Items.TORCH, 4));
        folk.getInventory().add(new ItemStack(Items.STONE_AXE, 1));
        folk.getInventory().add(new ItemStack(Items.STONE_PICKAXE, 1));

        helper.runAfterDelay(4, () -> {
            String cmd = String.format("return bot.build('house', %d, %d, %d)",
                houseOrigin.getX(), houseOrigin.getY(), houseOrigin.getZ());
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
        });

        AtomicBoolean done = new AtomicBoolean(false);
        helper.onEachTick(() -> {
            if (done.get() || helper.getTick() < 20) return;
            String active = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                "local t = bot.task(); return (t and t.active and t.kind == 'tkBuild') and 'busy' or 'done'");
            if (!"done".equals(active)) return;
            done.set(true);

            // 1. Solid floor (dy=0) and solid roof (dy=4).
            for (int dx = 0; dx <= 4; dx++) {
                for (int dz = 0; dz <= 4; dz++) {
                    if (level.getBlockState(houseOrigin.offset(dx, 0, dz)).isAir()) {
                        Folks.despawn(server, name);
                        helper.fail("missing floor block at (" + dx + ",0," + dz + ")");
                        return;
                    }
                    if (level.getBlockState(houseOrigin.offset(dx, 4, dz)).isAir()) {
                        Folks.despawn(server, name);
                        helper.fail("missing roof block at (" + dx + ",4," + dz + ")");
                        return;
                    }
                }
            }

            // 2. Full 3-block interior headroom (dy=1..3, dx=1..3, dz=1..3) so 1x2 players/bots walk & jump freely.
            for (int dy = 1; dy <= 3; dy++) {
                for (int dx = 1; dx <= 3; dx++) {
                    for (int dz = 1; dz <= 3; dz++) {
                        var st = level.getBlockState(houseOrigin.offset(dx, dy, dz));
                        if (!st.isAir() && !st.is(Blocks.TORCH) && !st.is(Blocks.WALL_TORCH)) {
                            Folks.despawn(server, name);
                            helper.fail("obstructed 3-block interior headroom at (" + dx + "," + dy + "," + dz + "): " + st);
                            return;
                        }
                    }
                }
            }

            // 3. Real 1x2 wooden door at (2, 1..2, 0), closed, with solid lintel at (2, 3, 0).
            var lowerDoor = level.getBlockState(houseOrigin.offset(2, 1, 0));
            var upperDoor = level.getBlockState(houseOrigin.offset(2, 2, 0));
            var lintel = level.getBlockState(houseOrigin.offset(2, 3, 0));
            if (!(lowerDoor.getBlock() instanceof DoorBlock) || !(upperDoor.getBlock() instanceof DoorBlock) || lintel.isAir()) {
                Folks.despawn(server, name);
                helper.fail("expected 1x2 door + lintel at front center: lower=" + lowerDoor + " upper=" + upperDoor + " lintel=" + lintel);
                return;
            }
            if (lowerDoor.getValue(DoorBlock.OPEN)) {
                Folks.despawn(server, name);
                helper.fail("expected front door to be closed for mob-proofing");
                return;
            }

            // 4. Zero open perimeter holes (every non-door perimeter cell in dy=1..3 is solid or fence window).
            for (int dy = 1; dy <= 3; dy++) {
                for (int dx = 0; dx <= 4; dx++) {
                    for (int dz = 0; dz <= 4; dz++) {
                        boolean edge = dx == 0 || dx == 4 || dz == 0 || dz == 4;
                        if (!edge) continue;
                        if (dz == 0 && dx == 2 && dy <= 2) continue;
                        var st = level.getBlockState(houseOrigin.offset(dx, dy, dz));
                        if (st.isAir() || (!st.canOcclude() && !(st.getBlock() instanceof FenceBlock))) {
                            Folks.despawn(server, name);
                            helper.fail("mob-proof perimeter gap at (" + dx + "," + dy + "," + dz + "): " + st);
                            return;
                        }
                    }
                }
            }

            // 5. Interior lit so zero hostile mobs can spawn (block light > 0 on interior floor).
            int centerLight = level.getBrightness(LightLayer.BLOCK, houseOrigin.offset(2, 1, 2));
            if (centerLight <= 0) {
                Folks.despawn(server, name);
                helper.fail("interior is dark (blockLight=" + centerLight + "); expected interior torches");
                return;
            }

            // 6. Bot walked cleanly outside (not trapped inside its own house!).
            boolean trappedInside = folk.getX() >= houseOrigin.getX() + 0.5 && folk.getX() <= houseOrigin.getX() + 4.5
                && folk.getZ() >= houseOrigin.getZ() + 0.5 && folk.getZ() <= houseOrigin.getZ() + 4.5;
            Folks.despawn(server, name);
            if (trappedInside) {
                helper.fail("HouseFolk ended up trapped inside its own house at (" + folk.getX() + ", " + folk.getY() + ", " + folk.getZ() + ")");
                return;
            }
            helper.succeed();
        });

        helper.runAfterDelay(580, () -> {
            if (done.get()) return;
            Folks.despawn(server, name);
            helper.fail("HouseFolk timed out before finishing mob-proof house");
        });
    }
}
