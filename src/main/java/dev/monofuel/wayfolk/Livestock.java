package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import java.util.Comparator;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.animal.Animal;

/** A bounded read of loaded livestock, without moving, claiming or spawning it. */
final class Livestock {
    private Livestock() {}

    static String inspect(FolkPlayer folk) {
        try {return inspectCurrent(folk);}
        catch(RuntimeException error) {
            JsonObject result=new JsonObject();result.addProperty("ok",false);
            result.addProperty("error",error.getMessage()==null?"livestock observation unavailable":error.getMessage());
            return result.toString();
        }
    }

    private static String inspectCurrent(FolkPlayer folk) {
        JsonObject result=new JsonObject();
        result.addProperty("ok",true);
        result.addProperty("radius",24);
        result.addProperty("dimension",folk.serverLevel().dimension().location().toString());
        var nearby=folk.serverLevel().getEntitiesOfClass(Animal.class,folk.getBoundingBox().inflate(24),
            animal->animal.isAlive() && folk.distanceToSqr(animal)<=24*24 &&
                (animal.getType()==EntityType.COW || animal.getType()==EntityType.SHEEP || animal.getType()==EntityType.CHICKEN));
        nearby.sort(Comparator.comparingDouble((Animal animal)->folk.distanceToSqr(animal)));
        JsonArray animals=new JsonArray();
        for(int i=0;i<Math.min(16,nearby.size());i++) {
            Animal animal=nearby.get(i);
            JsonObject seen=new JsonObject();
            seen.addProperty("id",animal.getId());
            seen.addProperty("uuid",animal.getUUID().toString());
            seen.addProperty("type",BuiltInRegistries.ENTITY_TYPE.getKey(animal.getType()).getPath());
            seen.addProperty("x",animal.getX());seen.addProperty("y",animal.getY());seen.addProperty("z",animal.getZ());
            seen.addProperty("distance",folk.distanceTo(animal));
            seen.addProperty("visible",folk.hasLineOfSight(animal));
            seen.addProperty("named",animal.hasCustomName());
            seen.addProperty("leashed",animal.isLeashed());
            seen.addProperty("passenger",animal.isPassenger() || animal.isVehicle());
            seen.addProperty("baby",animal.isBaby());
            seen.addProperty("inLove",animal.isInLove());
            animals.add(seen);
        }
        result.add("animals",animals);
        result.addProperty("truncated",nearby.size()>16);
        return result.toString();
    }
}
