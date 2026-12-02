package dev.monofuel.wayfolk.client;

import com.google.gson.*;
import java.util.*;
import net.minecraft.client.Minecraft;
import net.minecraft.core.BlockPos;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.inventory.*;
import net.minecraft.world.item.crafting.CraftingRecipe;
import net.minecraft.world.phys.*;

/** One bounded vanilla recipe-book transaction, acknowledged by inventory. */
final class PilotCraft {
    private final Minecraft mc;
    private final long id,deadline;
    private final String actor,output;
    private final CraftingRecipe recipe;
    private final JsonObject allowance;
    private final int before;
    private int stage,menuId=-1,clickedState;
    boolean ownsScreen;
    private String error;

    PilotCraft(Minecraft mc,long id,String actor,JsonObject args,long tick) {
        this.mc=mc; this.id=id; this.actor=actor; deadline=tick+30;
        output=args.get("output").getAsString(); allowance=args.getAsJsonObject("use");
        var found=mc.level.getRecipeManager().byKey(new ResourceLocation(args.get("recipe").getAsString())).orElse(null);
        recipe=found instanceof CraftingRecipe c?c:null;
        before=count(output);
        if(recipe==null || recipe.isSpecial()) error="That fixed crafting recipe is unavailable.";
        else if(!PilotWorld.name(recipe.getResultItem(mc.level.registryAccess())).equals(output)) error="The recipe output changed.";
        else if(!mc.player.getRecipeBook().contains(recipe)) error="That recipe is not unlocked in your recipe book yet.";
    }
    private int count(String item) {
        int n=0; for(var s:mc.player.getInventory().items) if(PilotWorld.name(s).equals(item) && !PilotWorld.custom(s)) n+=s.getCount(); return n;
    }
    private String safeIngredients() {
        var totals=new HashMap<String,Integer>();
        for(var s:mc.player.getInventory().items) {
            if(s.isEmpty()) continue;
            // Vanilla recipe-book placement chooses its own exact slots. Do
            // not let it touch any matching custom or unapproved substitute.
            boolean matches=recipe.getIngredients().stream().anyMatch(i->!i.isEmpty() && i.test(s));
            if(matches && (PilotWorld.custom(s) || !allowance.has(PilotWorld.name(s))))
                return "Move custom or unapproved recipe ingredients aside before resuming; I will not spend them.";
            if(!PilotWorld.custom(s)) totals.merge(PilotWorld.name(s),s.getCount(),Integer::sum);
        }
        var use=new HashMap<String,Integer>();
        for(var ingredient:recipe.getIngredients()) {
            if(ingredient.isEmpty()) continue;
            String selected=null;
            for(var e:allowance.entrySet()) {
                var item=BuiltInRegistries.ITEM.get(new ResourceLocation("minecraft",e.getKey()));
                if(ingredient.test(new net.minecraft.world.item.ItemStack(item)) &&
                    use.getOrDefault(e.getKey(),0)<Math.min(e.getValue().getAsInt(),totals.getOrDefault(e.getKey(),0))) { selected=e.getKey(); break; }
            }
            if(selected==null) return "The planned ordinary ingredients are no longer available.";
            use.merge(selected,1,Integer::sum);
        }
        return null;
    }
    private boolean emptyGrid(AbstractContainerMenu menu) {
        int slots=menu instanceof CraftingMenu?9:4;
        if(!menu.getCarried().isEmpty()) return false;
        for(int i=0;i<=slots;i++) if(!menu.getSlot(i).getItem().isEmpty()) return false;
        return true;
    }
    /** Null while awaiting a server update; one final ordinary query result otherwise. */
    JsonObject tick(long tick) {
        if(error!=null) return PilotWorld.error(error);
        if(tick>=deadline) return PilotWorld.error("Minecraft did not confirm crafting in time. Check the crafting grid before resuming.");
        if(stage==0) {
            error=safeIngredients(); if(error!=null) return PilotWorld.error(error);
            if(recipe.canCraftInDimensions(2,2)) {
                if(mc.player.containerMenu!=mc.player.inventoryMenu) return PilotWorld.error("Close the current container before crafting.");
                stage=1;
            } else {
                var remembered=Autopilot.INSTANCE.view().get("workstation");
                if(remembered!=null && remembered.isJsonObject()) {
                    var r=remembered.getAsJsonObject();
                    var pos=new BlockPos(r.get("x").getAsInt(),r.get("y").getAsInt(),r.get("z").getAsInt());
                    var center=Vec3.atCenterOf(pos);
                    if(mc.level.hasChunkAt(pos) && PilotWorld.name(mc.level.getBlockState(pos)).equals("crafting_table") && mc.player.getEyePosition().distanceTo(center)<=4.5)
                        Autopilot.INSTANCE.aimAt(center);
                }
                var target=mc.player.pick(4.5,1,false);
                if(!(target instanceof BlockHitResult hit) || !PilotWorld.name(mc.level.getBlockState(hit.getBlockPos())).equals("crafting_table"))
                    return PilotWorld.error("Face a reachable crafting table before crafting this recipe.");
                mc.gameMode.useItemOn(mc.player,InteractionHand.MAIN_HAND,hit); ownsScreen=true; stage=1;
                return null;
            }
        }
        var menu=mc.player.containerMenu;
        if(stage==1) {
            if(!recipe.canCraftInDimensions(2,2) && !(menu instanceof CraftingMenu)) return null;
            if(!(menu instanceof InventoryMenu) && !(menu instanceof CraftingMenu)) return PilotWorld.error("The crafting menu changed.");
            if(!emptyGrid(menu)) return PilotWorld.error("The crafting grid already contains items. Clear it before resuming.");
            menuId=menu.containerId;
            mc.gameMode.handlePlaceRecipe(menuId,recipe,false); stage=2; return null;
        }
        if(menu.containerId!=menuId) return PilotWorld.error("The crafting menu closed before confirmation.");
        if(stage==2) {
            var result=menu.getSlot(0).getItem();
            if(result.isEmpty()) return null;
            if(!PilotWorld.name(result).equals(output) || PilotWorld.custom(result)) return PilotWorld.error("The observed crafting result differs from the requested item.");
            // One recipe-book batch fills the grid. Ordinary shift-click takes
            // that batch into inventory; it cannot grant or synthesize items.
            clickedState=menu.getStateId();
            mc.gameMode.handleInventoryMouseClick(menuId,0,0,ClickType.QUICK_MOVE,mc.player); stage=3; return null;
        }
        if(menu.getStateId()==clickedState) return null;
        if(count(output)<before+recipe.getResultItem(mc.level.registryAccess()).getCount()) return null;
        var result=new JsonObject(); result.addProperty("ok",true); result.addProperty("count",count(output)-before);
        if(ownsScreen) mc.player.closeContainer(); ownsScreen=false; return result;
    }
    long id() { return id; }
    String actor() { return actor; }
}
