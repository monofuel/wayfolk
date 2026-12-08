package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.world.entity.EntityTypes;
import net.minecraft.world.entity.animal.Animal;

/** A bounded read of loaded livestock, without moving, claiming or spawning it. */
final class Livestock {
    private Livestock() {}

    static String inspect(FolkPlayer folk, int radius, boolean visibleOnly) {
        try {return inspectCurrent(folk, radius, visibleOnly);}
        catch(RuntimeException error) {
            JsonObject result=new JsonObject();result.addProperty("ok",false);
            result.addProperty("error",error.getMessage()==null?"livestock observation unavailable":error.getMessage());
            return result.toString();
        }
    }

    private static String inspectCurrent(FolkPlayer folk, int radius, boolean visibleOnly) {
        JsonObject result=new JsonObject();
        result.addProperty("ok",true);
        result.addProperty("dimension",folk.level().dimension().identifier().toString());
        var view = EntityObservation.inspect(folk, Animal.class, radius, visibleOnly,
            animal -> animal.getType() == EntityTypes.COW || animal.getType() == EntityTypes.SHEEP
                || animal.getType() == EntityTypes.CHICKEN);
        view.describe(result, radius, visibleOnly);
        JsonArray animals=new JsonArray();
        for (var row : view.rows()) {
            Animal animal = row.entity();
            JsonObject seen=new JsonObject();
            seen.addProperty("id",animal.getId());
            seen.addProperty("uuid",animal.getUUID().toString());
            seen.addProperty("type",BuiltInRegistries.ENTITY_TYPE.getKey(animal.getType()).getPath());
            seen.addProperty("x",animal.getX());seen.addProperty("y",animal.getY());seen.addProperty("z",animal.getZ());
            seen.addProperty("distance",folk.distanceTo(animal));
            seen.addProperty("visible",row.visible());
            seen.addProperty("named",animal.hasCustomName());
            seen.addProperty("leashed",animal.isLeashed());
            seen.addProperty("passenger",animal.isPassenger() || animal.isVehicle());
            seen.addProperty("baby",animal.isBaby());
            seen.addProperty("inLove",animal.isInLove());
            animals.add(seen);
        }
        result.add("animals",animals);
        return result.toString();
    }
}
