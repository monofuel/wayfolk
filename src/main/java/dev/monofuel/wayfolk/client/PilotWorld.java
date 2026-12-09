package dev.monofuel.wayfolk.client;

import com.google.gson.*;
import dev.monofuel.wayfolk.BlockHazards;
import dev.monofuel.wayfolk.BlockDiscovery;
import dev.monofuel.wayfolk.PickupSurvey;
import dev.monofuel.wayfolk.Queries;
import dev.monofuel.wayfolk.client.nim.Wayfolk;
import java.nio.*;
import java.util.*;
import net.minecraft.client.Minecraft;
import net.minecraft.core.*;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.level.chunk.ChunkStatus;
import net.minecraft.world.level.chunk.LevelChunk;
import net.minecraft.world.phys.*;
import net.minecraft.world.phys.shapes.CollisionContext;
import static dev.monofuel.wayfolk.client.nim.Wayfolk.*;

/** Converts only locally received world data into the shared skill ABI. */
final class PilotWorld {
    private static final double DROP_RANGE = 12;
    final ByteBuffer world = ByteBuffer.allocateDirect((int) WORLD_BUFFER_SIZE).order(ByteOrder.LITTLE_ENDIAN);
    final ByteBuffer actions = ByteBuffer.allocateDirect((int) ACTION_BUFFER_SIZE).order(ByteOrder.LITTLE_ENDIAN);
    private final Minecraft mc;
    PilotWorld(Minecraft mc) { this.mc=mc; }
    static int at(long offset) { return (int) (FOLKS_OFFSET+offset); }
    static String name(BlockState state) { return BuiltInRegistries.BLOCK.getKey(state.getBlock()).getPath(); }
    static String name(ItemStack stack) { return BuiltInRegistries.ITEM.getKey(stack.getItem()).getPath(); }
    static boolean custom(ItemStack s) {
        return s.hasTag() && !(s.isDamageableItem() && s.getTag().size()==1 && s.getTag().contains("Damage"));
    }
    static <T> String names(net.minecraft.core.Registry<T> registry) {
        var out=new StringBuilder();
        for(int i=0;i<registry.size();i++) { if(i>0) out.append('\n'); out.append(registry.getKey(registry.byId(i))); }
        return out.toString();
    }
    void bind() {
        Wayfolk.bindBuffers(world,world.capacity(),actions,actions.capacity());
        Wayfolk.setNames(0,names(BuiltInRegistries.BLOCK));
        Wayfolk.setNames(1,names(BuiltInRegistries.ITEM));
    }
    BlockState known(BlockPos p) { return mc.level.hasChunkAt(p) ? mc.level.getBlockState(p) : Blocks.BARRIER.defaultBlockState(); }
    private int id(BlockPos p) { var s=known(p); return s.isAir()?0:BuiltInRegistries.BLOCK.getId(s.getBlock()); }
    void snapshot(long tick) {
        var p=mc.player;
        world.putLong((int)HEADER_TICK,tick);
        world.putInt((int)HEADER_FOLK_COUNT,1); world.putInt((int)HEADER_PLAYER_COUNT,0);
        world.putInt(at(FOLK_ENTITY_ID),p.getId());
        world.putDouble(at(FOLK_POS_X),p.getX()); world.putDouble(at(FOLK_POS_Y),p.getY()); world.putDouble(at(FOLK_POS_Z),p.getZ());
        world.putFloat(at(FOLK_VEL_X),(float)p.getDeltaMovement().x); world.putFloat(at(FOLK_VEL_Y),(float)p.getDeltaMovement().y); world.putFloat(at(FOLK_VEL_Z),(float)p.getDeltaMovement().z);
        world.putFloat(at(FOLK_YAW),p.getYRot()); world.putFloat(at(FOLK_PITCH),p.getXRot());
        world.put(at(FOLK_ON_GROUND),(byte)(p.onGround()?1:0)); world.put(at(FOLK_HORIZONTAL_COLLISION),(byte)(p.horizontalCollision?1:0));
        world.putFloat(at(FOLK_HEALTH),p.getHealth()); world.putInt(at(FOLK_SELECTED_SLOT),p.getInventory().selected);
        HitResult hit=p.pick(Math.min(4.5,mc.gameMode.getPickRange()),1,false);
        world.put(at(FOLK_LOOK_HIT),(byte)(hit instanceof BlockHitResult && hit.getType()==HitResult.Type.BLOCK?1:0));
        if(hit instanceof BlockHitResult h) {
            var pos=h.getBlockPos(); world.putInt(at(FOLK_LOOK_X),pos.getX()); world.putInt(at(FOLK_LOOK_Y),pos.getY()); world.putInt(at(FOLK_LOOK_Z),pos.getZ());
            world.putInt(at(FOLK_LOOK_BLOCK),id(pos)); world.put(at(FOLK_LOOK_FACE),(byte)h.getDirection().get3DDataValue());
        }
        for(int i=0;i<36;i++) { var s=p.getInventory().getItem(i); world.putInt(at(FOLK_INVENTORY+i*8),BuiltInRegistries.ITEM.getId(s.getItem())); world.putInt(at(FOLK_INVENTORY+i*8+4),s.getCount()); }
        var drops=mc.level.getEntitiesOfClass(ItemEntity.class,p.getBoundingBox().inflate(DROP_RANGE),e->e.isAlive());
        drops.sort(Comparator.comparingDouble(p::distanceToSqr));
        int count=Math.min((int)MAX_DROPS,drops.size()); world.putInt(at(FOLK_DROP_COUNT),count);
        for(int i=0;i<count;i++) {
            var e=drops.get(i); long base=FOLK_DROPS+i*DROP_SIZE;
            world.putDouble(at(base+DROP_POS_X),e.getX()); world.putDouble(at(base+DROP_POS_Y),e.getY()); world.putDouble(at(base+DROP_POS_Z),e.getZ());
            world.putInt(at(base+DROP_ITEM),BuiltInRegistries.ITEM.getId(e.getItem().getItem())); world.putInt(at(base+DROP_COUNT),e.getItem().getCount());
        }
        world.putInt(at(FOLK_CONTAINER_COUNT),-1);
        var feet=p.blockPosition();
        for(int y=0;y<GRID_HEIGHT;y++) for(int z=0;z<GRID_DEPTH;z++) for(int x=0;x<GRID_WIDTH;x++)
            world.putInt(at(FOLK_GRID+(x+z*GRID_WIDTH+y*GRID_WIDTH*GRID_DEPTH)*4),id(feet.offset(x-4,y-2,z-4)));
        float threatDist=999f, threatDx=0f, threatDz=0f;
        int hostileId=0, threatFlags=0, closeCount=0;
        long tod=mc.level.getDayTime()%24000L;
        boolean overworld=mc.level.dimension()==net.minecraft.world.level.Level.OVERWORLD;
        if(overworld && (mc.level.isThundering() || (tod>=12541L && tod<=23458L))) threatFlags|=16;
        if(p.getOffhandItem().getItem() instanceof net.minecraft.world.item.ShieldItem) threatFlags|=32;
        if(p.isBlocking() || p.isUsingItem()) threatFlags|=64;
        if(!overworld) threatFlags|=128;
        var hostiles=mc.level.getEntitiesOfClass(net.minecraft.world.entity.LivingEntity.class,
            p.getBoundingBox().inflate(16), e->e instanceof net.minecraft.world.entity.monster.Enemy && e.isAlive());
        net.minecraft.world.entity.LivingEntity nearest=null; double best=Double.MAX_VALUE;
        for(var h:hostiles) {
            if(h.hasCustomName()) continue;
            if(h instanceof net.minecraft.world.entity.NeutralMob || h instanceof net.minecraft.world.entity.monster.piglin.Piglin) continue;
            double d2=p.distanceToSqr(h);
            if(d2<=100.0) closeCount++;
            if(h instanceof net.minecraft.world.entity.monster.Creeper c && (c.isIgnited() || c.getSwellDir()>0)) threatFlags|=4;
            if(d2<best) { best=d2; nearest=h; }
        }
        if(nearest!=null) {
            threatDist=(float)Math.sqrt(best);
            threatDx=(float)(nearest.getX()-p.getX());
            threatDz=(float)(nearest.getZ()-p.getZ());
            hostileId=nearest.getId();
            threatFlags|=1;
            if(nearest instanceof net.minecraft.world.entity.monster.Creeper) threatFlags|=2;
        }
        world.putFloat(at(FOLK_THREAT_DIST),threatDist);
        world.putFloat(at(FOLK_THREAT_DX),threatDx);
        world.putFloat(at(FOLK_THREAT_DZ),threatDz);
        world.putInt(at(FOLK_HOSTILE_ID),hostileId);
        world.put(at(FOLK_THREAT_FLAGS),(byte)threatFlags);
        world.put(at(FOLK_THREAT_COUNT),(byte)Math.min(255,closeCount));
    }
    static JsonObject error(String why) { var o=new JsonObject(); o.addProperty("ok",false); o.addProperty("error",why); return o; }
    JsonObject inventory() {
        var out=new JsonObject(); out.addProperty("ok",true); var items=new JsonArray();
        for(int i=0;i<36;i++) {
            var s=mc.player.getInventory().getItem(i); if(s.isEmpty()) continue;
            var e=new JsonObject(); e.addProperty("slot",i); e.addProperty("item",name(s)); e.addProperty("count",s.getCount());
            e.addProperty("custom",custom(s)); e.addProperty("damage",s.getDamageValue()); e.addProperty("maxDamage",s.getMaxDamage()); items.add(e);
        }
        out.add("items",items); return out;
    }
    JsonObject inspect(JsonObject args) {
        var p=new BlockPos(args.get("x").getAsInt(),args.get("y").getAsInt(),args.get("z").getAsInt());
        if (!mc.level.hasChunkAt(p) || mc.level.isOutsideBuildHeight(p)) return error("That block has not been received.");
        var out=new JsonObject(); out.addProperty("ok",true); var state=known(p);out.addProperty("block",name(state));
        var sight = sight(p);
        out.addProperty("visible", sight == BlockDiscovery.Sight.VISIBLE);
        out.addProperty("visibilityKnown", sight != BlockDiscovery.Sight.UNKNOWN);
        if(state.hasProperty(net.minecraft.world.level.block.RotatedPillarBlock.AXIS)) out.addProperty("axis",state.getValue(net.minecraft.world.level.block.RotatedPillarBlock.AXIS).getName());
        // Tool/tag/collision facts are available in the received client world.
        // Loot tables are server-only: do not invent oreDrops observations.
        var kinds=new JsonArray();
        for(var family:List.of("iron","copper","gold","coal","diamond","emerald","lapis","redstone"))
            if(state.is(net.minecraft.tags.TagKey.create(net.minecraft.core.registries.Registries.BLOCK,new ResourceLocation("minecraft",family+"_ores")))) kinds.add(family);
        out.add("oreKinds",kinds);out.addProperty("ore",!kinds.isEmpty());
        out.addProperty("requiresTool",state.requiresCorrectToolForDrops());
        var harvest=new JsonArray();
        for(var tier:List.of("wooden","stone","iron","diamond","netherite","golden")) {
            var stack=new ItemStack(BuiltInRegistries.ITEM.get(new ResourceLocation("minecraft",tier+"_pickaxe")));
            if(stack.isCorrectToolForDrops(state)) harvest.add(name(stack));
        }
        out.add("harvestTools",harvest);
        BlockHazards.observe(out, mc.level, p, state);
        return out;
    }
    private BlockDiscovery.Sight sight(BlockPos pos) {
        var eyes = mc.player.getEyePosition();
        var center = Vec3.atCenterOf(pos);
        if (!Queries.loadedSightPath(mc.level, eyes, center)) return BlockDiscovery.Sight.UNKNOWN;
        var hit = mc.level.clip(new net.minecraft.world.level.ClipContext(eyes, center,
            net.minecraft.world.level.ClipContext.Block.COLLIDER, net.minecraft.world.level.ClipContext.Fluid.NONE, mc.player));
        return hit.getType() == HitResult.Type.MISS || hit.getBlockPos().equals(pos)
            ? BlockDiscovery.Sight.VISIBLE : BlockDiscovery.Sight.OCCLUDED;
    }
    private boolean visible(BlockPos pos) {
        return sight(pos) == BlockDiscovery.Sight.VISIBLE;
    }
    private String discover(String pattern, int radius) {
        var center = mc.player.chunkPosition();
        int view = mc.options.getEffectiveRenderDistance();
        int columns = radius == 0 ? view : Math.min(view, (int) ((radius + 15L) / 16));
        var chunks = new ArrayList<LevelChunk>();
        for (int x = center.x - columns; x <= center.x + columns; x++) {
            for (int z = center.z - columns; z <= center.z + columns; z++) {
                var chunk = mc.level.getChunkSource().getChunk(x, z, ChunkStatus.FULL, false);
                if (chunk != null) chunks.add(chunk);
            }
        }
        return BlockDiscovery.findReceived(mc.level, mc.player.blockPosition(), chunks, pattern, radius, this::sight);
    }
    String find(String pattern,int radius) {
        if (radius == 0 || radius > 12 || pattern.startsWith("{")) return discover(pattern, radius);
        if(!pattern.matches("[a-z0-9_*]+")) return "";
        var regex=java.util.regex.Pattern.compile(pattern.replace("*",".*")); int r=radius; var origin=mc.player.blockPosition();
        var result=new ArrayList<BlockPos>();
        for(var pos:BlockPos.betweenClosed(origin.offset(-r,-Math.min(r,8),-r),origin.offset(r,Math.min(r,8),r)))
            if(mc.level.hasChunkAt(pos) && regex.matcher(name(known(pos))).matches() && visible(pos)) result.add(pos.immutable());
        result.sort(Comparator.comparingDouble(p->p.distSqr(origin)));
        var text=new StringBuilder();
        for(var p:result.subList(0,Math.min(16,result.size()))) { if(!text.isEmpty()) text.append(';'); text.append(p.getX()).append(',').append(p.getY()).append(',').append(p.getZ()); }
        return text.toString();
    }
    String region(String box) {
        var raw=box.split(","); if(raw.length!=6) return "";
        int[] v=Arrays.stream(raw).mapToInt(Integer::parseInt).toArray();
        for(int i=0;i<3;i++) if(v[i+3]<v[i] || v[i+3]-v[i]>15) return "";
        if (v[1] < mc.level.getMinBuildHeight() || v[4] >= mc.level.getMaxBuildHeight())
            return "error: region outside world height";
        var out=new StringBuilder();
        for(var pos:BlockPos.betweenClosed(v[0],v[1],v[2],v[3],v[4],v[5])) {
            if (pos.distSqr(mc.player.blockPosition()) > 24 * 24 || !mc.level.hasChunkAt(pos))
                return "error: region has unobserved blocks";
            var state=known(pos); if(state.isAir()) continue;
            if(!out.isEmpty()) out.append(';'); out.append(pos.getX()).append(',').append(pos.getY()).append(',').append(pos.getZ()).append(',').append(name(state));
        }
        return out.toString();
    }
    String path(JsonObject request) {
        var origin=mc.player.blockPosition();
        double x=request.get("x").getAsDouble(),z=request.get("z").getAsDouble();
        if(!Double.isFinite(x) || !Double.isFinite(z) || Math.abs(x-mc.player.getX())>12 || Math.abs(z-mc.player.getZ())>12)
            return error("V1 walks within twelve blocks of the current loaded position.").toString();
        var data=request.deepCopy(); var low=origin.offset(-12,-4,-12); var high=origin.offset(12,4,12);
        data.add("low",xyz(low)); data.add("high",xyz(high)); data.add("start",xyz(origin));
        var cells=new JsonArray();
        for(int y=low.getY();y<=high.getY();y++) for(int cz=low.getZ();cz<=high.getZ();cz++) for(int cx=low.getX();cx<=high.getX();cx++) {
            var pos=new BlockPos(cx,y,cz); var state=known(pos);
            // Crops, fluids, unloaded cells, doors and partial support remain
            // impassable. No hidden server pathfinder or collision shortcut.
            String n="water";
            if(walkThrough(state,pos)) n="air";
            else if(mc.level.hasChunkAt(pos) && state.getFluidState().isEmpty() && state.isCollisionShapeFullBlock(mc.level,pos) && !state.is(net.minecraft.tags.BlockTags.LEAVES)) n=name(state);
            cells.add(n);
        }
        data.add("cells",cells); return Wayfolk.pilotPath(data.toString());
    }
    // Preserve harmless empty-collision vegetation instead of reporting water
    // to the shared planner. Crops, berry bushes, powder snow, doors and
    // fractional supports remain conservative obstacles.
    boolean walkThrough(BlockState state,BlockPos pos) {
        if(state.isAir()) return true;
        if(state.is(Blocks.WITHER_ROSE) || !state.getFluidState().isEmpty() || !state.getCollisionShape(mc.level,pos).isEmpty()) return false;
        return state.is(Blocks.GRASS) || state.is(Blocks.TALL_GRASS) || state.is(Blocks.FERN) ||
            state.is(Blocks.LARGE_FERN) || state.is(Blocks.DEAD_BUSH) || state.is(net.minecraft.tags.BlockTags.FLOWERS) ||
            state.is(Blocks.TORCH) || state.is(Blocks.WALL_TORCH) || state.is(Blocks.SNOW);
    }
    private static JsonArray xyz(BlockPos p) { var a=new JsonArray(); a.add(p.getX()); a.add(p.getY()); a.add(p.getZ()); return a; }
    String query(String kind,String args,int radius) {
        return switch(kind) {
            case "inventory" -> inventory().toString();
            case "pickupDrops" -> PickupSurvey.observe(mc.level,mc.player,DROP_RANGE,args);
            case "findBlocks" -> find(args,radius);
            case "region" -> region(args);
            case "inspect" -> inspect(JsonParser.parseString(args).getAsJsonObject()).toString();
            case "path" -> path(JsonParser.parseString(args).getAsJsonObject());
            case "recipe" -> Queries.recipe(mc.level,args);
            default -> error("This interaction is not supported by client Autopilot V1.").toString();
        };
    }
}
