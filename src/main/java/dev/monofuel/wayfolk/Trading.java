package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonNull;
import com.google.gson.JsonObject;
import java.util.Comparator;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.world.entity.npc.AbstractVillager;
import net.minecraft.world.entity.npc.Villager;

/** Ordinary visible trader/menu facts. Inspection never opens a menu or creates offers. */
final class Trading {
    private Trading() {}

    static String inspect(FolkPlayer folk) {
        try {
            JsonObject out=new JsonObject();out.addProperty("ok",true);out.addProperty("radius",24);
            out.addProperty("scope","visible loaded villagers within 24 blocks; not a whole-world census");
            out.addProperty("dimension",folk.serverLevel().dimension().location().toString());
            var visible=folk.serverLevel().getEntitiesOfClass(AbstractVillager.class,folk.getBoundingBox().inflate(24),
                trader->trader.isAlive() && folk.distanceToSqr(trader)<=24*24 && folk.hasLineOfSight(trader));
            visible.sort(Comparator.comparingDouble((AbstractVillager trader)->folk.distanceToSqr(trader)));
            JsonArray villagers=new JsonArray();
            for(int i=0;i<Math.min(16,visible.size());i++) {
                var trader=visible.get(i);JsonObject row=new JsonObject();
                row.addProperty("id",trader.getId());row.addProperty("uuid",trader.getUUID().toString());
                row.addProperty("type",BuiltInRegistries.ENTITY_TYPE.getKey(trader.getType()).getPath());
                row.addProperty("x",trader.getX());row.addProperty("y",trader.getY());row.addProperty("z",trader.getZ());
                row.addProperty("distance",folk.distanceTo(trader));row.addProperty("visible",true);
                row.addProperty("named",trader.hasCustomName());row.addProperty("baby",trader.isBaby());
                row.addProperty("busy",trader.getTradingPlayer()!=null && trader.getTradingPlayer()!=folk);
                if(trader instanceof Villager villager) {
                    row.addProperty("profession",BuiltInRegistries.VILLAGER_PROFESSION.getKey(villager.getVillagerData().getProfession()).getPath());
                    row.addProperty("level",villager.getVillagerData().getLevel());
                }
                villagers.add(row);
            }
            out.add("villagers",villagers);out.addProperty("truncated",visible.size()>16);
            out.addProperty("complete",visible.size()<=16);
            out.addProperty("offers_known",false);out.add("offers",JsonNull.INSTANCE);
            // getOffers() (including through MerchantMenu) can lazily create
            // trades. Observation alone must never open or generate a shop.
            out.addProperty("offers_reason","offers require an ordinary interaction with a reachable trader");
            return out.toString();
        } catch(RuntimeException error) {
            JsonObject out=new JsonObject();out.addProperty("ok",false);out.addProperty("complete",false);
            out.addProperty("error","villager observation is unavailable");return out.toString();
        }
    }
}
