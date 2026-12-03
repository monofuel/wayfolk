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
import net.minecraft.world.item.crafting.ShapedRecipe;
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
    private record Placement(int source,int destination,String item) {}
    private final List<Placement> placements=new ArrayList<>();
    private int nextPlacement;

    PilotCraft(Minecraft mc,long id,String actor,JsonObject args,long tick) {
        this.mc=mc; this.id=id; this.actor=actor; deadline=tick+30;
        output=args.get("output").getAsString(); allowance=args.getAsJsonObject("use");
        var found=mc.level.getRecipeManager().byKey(new ResourceLocation(args.get("recipe").getAsString())).orElse(null);
        recipe=found instanceof CraftingRecipe c?c:null;
        before=count(output);
        if(recipe==null || recipe.isSpecial()) error="That fixed crafting recipe is unavailable.";
        else if(!PilotWorld.name(recipe.getResultItem(mc.level.registryAccess())).equals(output)) error="The recipe output changed.";
    }
    private int count(String item) {
        int n=0; for(var s:mc.player.getInventory().items) if(PilotWorld.name(s).equals(item) && !PilotWorld.custom(s)) n+=s.getCount(); return n;
    }
    private String planIngredients(AbstractContainerMenu menu) {
        var use=new HashMap<String,Integer>();var slots=new HashMap<Integer,Integer>();
        int grid=menu instanceof CraftingMenu?3:2;
        int width=recipe instanceof ShapedRecipe shaped?shaped.getWidth():grid;
        for(int i=0;i<recipe.getIngredients().size();i++) {
            var ingredient=recipe.getIngredients().get(i);if(ingredient.isEmpty()) continue;
            int selected=-1;
            for(int slot=0;slot<36;slot++) {
                var stack=mc.player.getInventory().getItem(slot);String item=PilotWorld.name(stack);
                if(!stack.isEmpty() && !PilotWorld.custom(stack) && ingredient.test(stack) && allowance.has(item)
                        && slots.getOrDefault(slot,0)<stack.getCount() && use.getOrDefault(item,0)<allowance.get(item).getAsInt()) {selected=slot;break;}
            }
            if(selected<0) return "The planned ordinary ingredients are no longer available; custom items were left alone.";
            String item=PilotWorld.name(mc.player.getInventory().getItem(selected));
            slots.merge(selected,1,Integer::sum);use.merge(item,1,Integer::sum);
            int source=menu instanceof CraftingMenu?(selected<9?37+selected:10+selected-9):(selected<9?36+selected:selected);
            placements.add(new Placement(source,1+(i/width)*grid+i%width,item));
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
                    return PilotWorld.error("The selected crafting table face is obstructed.");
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
            error=planIngredients(menu);if(error!=null) return PilotWorld.error(error);
            stage=2; return null;
        }
        if(menu.containerId!=menuId) return PilotWorld.error("The crafting menu closed before confirmation.");
        if(stage==2) {
            if(nextPlacement<placements.size()) {
                if(!menu.getCarried().isEmpty()) return PilotWorld.error("The crafting cursor changed; its items were left in the menu.");
                var place=placements.get(nextPlacement++);
                var stack=menu.getSlot(place.source()).getItem();
                if(stack.isEmpty() || PilotWorld.custom(stack) || !PilotWorld.name(stack).equals(place.item())) return PilotWorld.error("The selected ordinary crafting stack changed.");
                // Exact ordinary slots, through normal vanilla clicks. Recipe-
                // book auto-fill could otherwise select a carried named item.
                mc.gameMode.handleInventoryMouseClick(menuId,place.source(),0,ClickType.PICKUP,mc.player);
                mc.gameMode.handleInventoryMouseClick(menuId,place.destination(),1,ClickType.PICKUP,mc.player);
                if(!menu.getCarried().isEmpty()) mc.gameMode.handleInventoryMouseClick(menuId,place.source(),0,ClickType.PICKUP,mc.player);
                return null;
            }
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
    String output() { return output; }
}
