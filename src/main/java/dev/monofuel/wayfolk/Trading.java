package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonNull;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.util.Comparator;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.world.entity.npc.AbstractVillager;
import net.minecraft.world.entity.npc.Villager;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.inventory.MerchantMenu;
import net.minecraft.world.item.ItemStack;

/** Ordinary visible trader/menu facts. Inspection never opens a menu or creates offers. */
final class Trading {
    private Trading() {}

    private static JsonObject stack(ItemStack item) {
        JsonObject out=new JsonObject();
        out.addProperty("item",BuiltInRegistries.ITEM.getKey(item.getItem()).toString());
        out.addProperty("count",item.getCount());out.addProperty("custom",item.hasTag());
        return out;
    }

    /** Open only this reached trader's ordinary menu, observe, then close it.
     * Unlike inspect(), this is an interaction and can generate vanilla offers.
     * It never fills payment slots, takes output or changes professions.
     */
    static String offers(FolkPlayer folk,String payload) {
        AbstractVillager trader=null;MerchantMenu opened=null;
        try {
            JsonObject request=JsonParser.parseString(payload).getAsJsonObject();
            int id=request.get("id").getAsInt();String uuid=request.get("uuid").getAsString();
            var entity=folk.serverLevel().getEntity(id);
            if(!(entity instanceof AbstractVillager found)||!found.getUUID().toString().equals(uuid))
                throw new IllegalArgumentException("the observed trader changed; look again");
            trader=found;
            if(!trader.isAlive()||trader.isBaby()||!folk.hasLineOfSight(trader)||folk.distanceToSqr(trader)>9)
                throw new IllegalArgumentException("walk within three blocks of the visible adult trader first");
            if(trader.getTradingPlayer()!=null)
                throw new IllegalArgumentException("that trader is already serving someone");
            if(folk.containerMenu!=folk.inventoryMenu||!folk.containerMenu.getCarried().isEmpty())
                throw new IllegalArgumentException("finish the current inventory interaction first");
            if(!folk.getMainHandItem().isEmpty())
                throw new IllegalArgumentException("an empty hand is needed to open the trader's offers");
            folk.interactOn(trader,InteractionHand.MAIN_HAND);
            if(!(folk.containerMenu instanceof MerchantMenu menu)||trader.getTradingPlayer()!=folk)
                throw new IllegalArgumentException("this trader did not open a shop");
            opened=menu;
            var actual=menu.getOffers();
            if(actual.size()>32)throw new IllegalArgumentException("this shop has more offers than can be checked safely");
            JsonArray rows=new JsonArray();
            for(int i=0;i<actual.size();i++) {
                var offer=actual.get(i);JsonObject row=new JsonObject();
                row.addProperty("index",i);row.add("cost",stack(offer.getCostA()));
                row.add("cost_b",stack(offer.getCostB()));row.add("result",stack(offer.getResult()));
                row.addProperty("uses",offer.getUses());row.addProperty("max_uses",offer.getMaxUses());
                row.addProperty("out_of_stock",offer.isOutOfStock());rows.add(row);
            }
            JsonObject out=new JsonObject();out.addProperty("ok",true);out.addProperty("id",id);out.addProperty("uuid",uuid);
            out.addProperty("offers_known",true);out.add("offers",rows);
            out.addProperty("scope","actual reached vanilla merchant menu snapshot; no purchase or restock promised");
            return out.toString();
        } catch(RuntimeException error) {
            JsonObject out=new JsonObject();out.addProperty("ok",false);out.addProperty("offers_known",false);
            out.add("offers",JsonNull.INSTANCE);
            out.addProperty("error",error instanceof IllegalArgumentException?error.getMessage():"the trader's offers could not be checked");
            return out.toString();
        } finally {
            // Never close a pre-existing menu or release another player's trader.
            if(opened!=null&&folk.containerMenu==opened&&trader.getTradingPlayer()==folk)folk.closeContainer();
        }
    }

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
