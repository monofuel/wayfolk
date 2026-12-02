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
import net.minecraft.world.inventory.ClickType;
import net.minecraft.world.item.ItemStack;

/** Ordinary visible trader/menu facts. Inspection never opens a menu or creates offers. */
final class Trading {
    private Trading() {}
    private static final String RECEIPT="WayfolkLastTrade";
    private static String previous(JsonObject plan) {
        return plan.has("previous_operation")?plan.get("previous_operation").getAsString():"";
    }

    private static boolean custom(ItemStack item) {
        return item.hasTag()&&!(item.isDamageableItem()&&item.getTag().size()==1&&item.getTag().contains("Damage"));
    }

    private static JsonObject stack(ItemStack item) {
        JsonObject out=new JsonObject();
        out.addProperty("item",BuiltInRegistries.ITEM.getKey(item.getItem()).toString());
        out.addProperty("count",item.getCount());out.addProperty("custom",custom(item));
        if(item.isDamageableItem()) {out.addProperty("damage",item.getDamageValue());out.addProperty("maxDamage",item.getMaxDamage());}
        return out;
    }

    private static AbstractVillager reached(FolkPlayer folk,JsonObject request) {
        var entity=folk.serverLevel().getEntity(request.get("id").getAsInt());
        if(!(entity instanceof AbstractVillager trader)||!trader.getUUID().toString().equals(request.get("uuid").getAsString()))
            throw new IllegalArgumentException("the observed trader changed; look again");
        if(!trader.isAlive()||trader.isBaby()||!folk.hasLineOfSight(trader)||folk.distanceToSqr(trader)>9)
            throw new IllegalArgumentException("walk within three blocks of the visible adult trader first");
        if(trader.getTradingPlayer()!=null)throw new IllegalArgumentException("that trader is already serving someone");
        if(folk.containerMenu!=folk.inventoryMenu||!folk.containerMenu.getCarried().isEmpty())
            throw new IllegalArgumentException("finish the current inventory interaction first");
        if(!folk.getMainHandItem().isEmpty())throw new IllegalArgumentException("an empty hand is needed to open the trader's offers");
        return trader;
    }

    private static int inventorySlot(MerchantMenu menu,FolkPlayer folk,int inventoryIndex) {
        if(inventoryIndex<0||inventoryIndex>=36)throw new IllegalArgumentException("the payment or output slot changed");
        for(int i=3;i<menu.slots.size();i++) {
            var slot=menu.slots.get(i);
            if(slot.container==folk.getInventory()&&slot.getContainerSlot()==inventoryIndex)return i;
        }
        throw new IllegalArgumentException("the shop does not expose that inventory slot");
    }

    /** One explicit value-checked purchase using normal clicks, never quick-move.
     * The caller must retain this operation and its reserve-approved slot plan.
     * The last-operation receipt handles a lost result of sequential owned work;
     * it is not an archive of arbitrary old operations or power-loss atomicity.
     */
    static String trade(FolkPlayer folk,String payload) {
        AbstractVillager trader=null;MerchantMenu opened=null;String op=null;boolean began=false;
        try {
            JsonObject request=JsonParser.parseString(payload).getAsJsonObject();
            op=request.get("operation").getAsString();
            if(op.isEmpty()||op.length()>128)throw new IllegalArgumentException("the owned trade operation is missing");
            var saved=folk.getPersistentData().getCompound(RECEIPT);
            if(op.equals(saved.getString("operation"))) {
                if(!JsonParser.parseString(saved.getString("request")).equals(request))
                    throw new IllegalArgumentException("the retained trade changed; inspect its result before continuing");
                return saved.getString("result");
            }
            if(!saved.getString("operation").isEmpty()&&!JsonParser.parseString(saved.getString("result")).getAsJsonObject().get("ok").getAsBoolean())
                throw new IllegalArgumentException("the previous trade needs reconciliation before another purchase");
            if(!saved.getString("operation").equals(previous(request)))throw new IllegalArgumentException("the previous trade receipt changed; reconcile before continuing");
            trader=reached(folk,request);folk.interactOn(trader,InteractionHand.MAIN_HAND);
            if(!(folk.containerMenu instanceof MerchantMenu menu)||trader.getTradingPlayer()!=folk)
                throw new IllegalArgumentException("this trader did not open a shop");
            opened=menu;var offers=menu.getOffers();int index=request.get("offer").getAsInt();
            if(index<0||index>=offers.size())throw new IllegalArgumentException("the observed offer changed; look again");
            var offer=offers.get(index);ItemStack[] costs={offer.getCostA(),offer.getCostB()};
            if(offer.isOutOfStock()||!stack(costs[0]).equals(request.get("cost"))||!stack(costs[1]).equals(request.get("cost_b"))||!stack(offer.getResult()).equals(request.get("result")))
                throw new IllegalArgumentException("the price, output or available stock changed; look again");
            if(custom(offer.getResult())||offer.getResult().getDamageValue()!=0||offer.getResult().isEmpty())throw new IllegalArgumentException("this output needs a supported item-specific purchase plan");
            int output=inventorySlot(menu,folk,request.get("output_slot").getAsInt());
            if(menu.getSlot(output).hasItem())throw new IllegalArgumentException("the reserved output slot is no longer empty");
            var sources=request.getAsJsonArray("sources");int payments=costs[1].isEmpty()?1:2;
            if(sources.size()!=payments)throw new IllegalArgumentException("the reserved payment slots changed");
            int[] from=new int[payments];
            for(int i=0;i<payments;i++) {
                var source=sources.get(i).getAsJsonObject();from[i]=inventorySlot(menu,folk,source.get("slot").getAsInt());
                var carried=menu.getSlot(from[i]).getItem();
                if(from[i]==output||(i==1&&from[0]==from[1])||carried.hasTag()||costs[i].hasTag()||costs[i].getCount()<1||costs[i].getCount()>64||!ItemStack.isSameItemSameTags(carried,costs[i])||carried.getCount()!=source.get("count_before").getAsInt()||carried.getCount()<costs[i].getCount())
                    throw new IllegalArgumentException("the plain reserve-approved payment stock changed");
            }
            menu.setSelectionHint(index);
            // Record before any payment click. If an unexpected exception
            // occurs after this point, repeating the operation cannot spend twice.
            JsonObject unknown=new JsonObject();unknown.addProperty("ok",false);unknown.addProperty("operation",op);
            unknown.addProperty("error","the last trade needs inventory and offer reconciliation before another purchase");
            var receipt=new net.minecraft.nbt.CompoundTag();receipt.putString("operation",op);receipt.putString("request",request.toString());receipt.putString("result",unknown.toString());
            folk.getPersistentData().put(RECEIPT,receipt);began=true;
            int uses=offer.getUses();
            for(int i=0;i<payments;i++) {
                menu.clicked(from[i],0,ClickType.PICKUP,folk);
                for(int n=0;n<costs[i].getCount();n++)menu.clicked(i,1,ClickType.PICKUP,folk);
                if(!menu.getCarried().isEmpty())menu.clicked(from[i],0,ClickType.PICKUP,folk);
                if(!menu.getCarried().isEmpty())throw new IllegalStateException("payment cursor did not settle");
            }
            if(!ItemStack.matches(menu.getSlot(2).getItem(),offer.getResult()))throw new IllegalStateException("shop result changed");
            menu.clicked(2,0,ClickType.PICKUP,folk);
            if(!ItemStack.matches(menu.getCarried(),offer.getResult())||offer.getUses()!=uses+1)throw new IllegalStateException("purchase was not confirmed");
            menu.clicked(output,0,ClickType.PICKUP,folk);
            if(!menu.getCarried().isEmpty()||!ItemStack.matches(menu.getSlot(output).getItem(),offer.getResult()))throw new IllegalStateException("output did not settle");
            JsonObject result=new JsonObject();result.addProperty("ok",true);result.addProperty("operation",op);
            result.add("paid",stack(costs[0]));result.add("paid_b",stack(costs[1]));result.add("received",stack(offer.getResult()));
            result.addProperty("uses_before",uses);result.addProperty("uses_after",offer.getUses());
            receipt.putString("result",result.toString());return result.toString();
        } catch(RuntimeException error) {
            if(began)return folk.getPersistentData().getCompound(RECEIPT).getString("result");
            JsonObject out=new JsonObject();out.addProperty("ok",false);
            out.addProperty("error",error instanceof IllegalArgumentException?error.getMessage():"the trade could not be prepared safely");return out.toString();
        } finally {
            if(opened!=null&&folk.containerMenu==opened&&trader.getTradingPlayer()==folk)folk.closeContainer();
        }
    }

    /** FIFO recovery/cancellation of one retained plan, without opening a shop.
     * Cancellation records a tombstone if the original query never executed.
     * An already executed purchase returns its real receipt for delivery.
     */
    static String resolve(FolkPlayer folk,String payload) {
        try {
            JsonObject input=JsonParser.parseString(payload).getAsJsonObject();
            var saved=folk.getPersistentData().getCompound(RECEIPT);
            if(input.has("latest")&&input.get("latest").getAsBoolean()) {
                if(!saved.getString("operation").isEmpty()&&!JsonParser.parseString(saved.getString("result")).getAsJsonObject().get("ok").getAsBoolean())throw new IllegalArgumentException("the previous trade needs reconciliation before another purchase");
                JsonObject out=new JsonObject();out.addProperty("ok",true);out.addProperty("operation",saved.getString("operation"));return out.toString();
            }
            JsonObject plan=input.getAsJsonObject("plan");
            String op=plan.get("operation").getAsString();
            if(op.isEmpty()||op.length()>128)throw new IllegalArgumentException("the owned trade operation is missing");
            if(op.equals(saved.getString("operation"))) {
                if(!JsonParser.parseString(saved.getString("request")).equals(plan))throw new IllegalArgumentException("the retained trade changed");
                return saved.getString("result");
            }
            if(!saved.getString("operation").equals(previous(plan)))throw new IllegalArgumentException("a different trade receipt needs reconciliation");
            if(!saved.getString("operation").isEmpty()&&!JsonParser.parseString(saved.getString("result")).getAsJsonObject().get("ok").getAsBoolean())throw new IllegalArgumentException("the previous trade needs reconciliation before another purchase");
            JsonObject out=new JsonObject();out.addProperty("ok",true);out.addProperty("operation",op);
            boolean cancel=input.get("cancel").getAsBoolean();
            out.addProperty("not_recorded",!cancel);out.addProperty("cancelled",cancel);
            if(cancel) {
                var receipt=new net.minecraft.nbt.CompoundTag();receipt.putString("operation",op);receipt.putString("request",plan.toString());receipt.putString("result",out.toString());
                folk.getPersistentData().put(RECEIPT,receipt);
            }
            return out.toString();
        } catch(RuntimeException error) {
            JsonObject out=new JsonObject();out.addProperty("ok",false);
            out.addProperty("error",error instanceof IllegalArgumentException?error.getMessage():"the last trade result is unavailable");return out.toString();
        }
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
            trader=reached(folk,request);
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
