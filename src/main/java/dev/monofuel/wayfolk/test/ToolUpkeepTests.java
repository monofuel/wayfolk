package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.enchantment.Enchantments;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Tool upkeep: worn, custom and valuable tools are preserved, the bot keeps
 * one healthy working tool per kind and Tools storage keeps one healthy plain
 * spare per kind, without regrowing on later passes or across reload.
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public class ToolUpkeepTests {
    private static int counter;
    private static final long RUN = System.currentTimeMillis() % 1_000_000;
    private static final String PREFIX = "K" + Long.toString(RUN, 36);
    private static final Item[][] KINDS = {
        {Items.WOODEN_AXE, Items.STONE_AXE, Items.IRON_AXE},
        {Items.WOODEN_PICKAXE, Items.STONE_PICKAXE, Items.IRON_PICKAXE},
        {Items.WOODEN_HOE, Items.STONE_HOE, Items.IRON_HOE},
        {Items.WOODEN_SHOVEL, Items.STONE_SHOVEL, Items.IRON_SHOVEL}};

    private static void floor(GameTestHelper h) {
        for (String name : Folks.names().toArray(new String[0])) {
            FolkPlayer folk = Folks.get(name);
            Vec3 relative = h.relativeVec(folk.position());
            if (name.startsWith(PREFIX) && folk.serverLevel() == h.getLevel()
                    && relative.x >= -2 && relative.x <= 18 && relative.z >= -2 && relative.z <= 18) {
                Folks.despawn(h.getLevel().getServer(), name);
            }
        }
        h.getLevel().getServer().setDifficulty(net.minecraft.world.Difficulty.PEACEFUL, true);
        var bounds = new net.minecraft.world.phys.AABB(h.absolutePos(new BlockPos(0,-4,0)), h.absolutePos(new BlockPos(16,16,16)));
        for (var drop : h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.item.ItemEntity.class, bounds)) drop.discard();
        for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            for (int y = 1; y <= 8; y++) h.setBlock(x, y, z, Blocks.AIR);
        }
        for (int x = -1; x <= 16; x++) for (int z = -1; z <= 16; z++) {
            h.setBlock(x, 9, z, Blocks.BEDROCK);
            if (x == -1 || x == 16 || z == -1 || z == 16) for (int y = 0; y <= 8; y++) h.setBlock(x, y, z, Blocks.BEDROCK);
        }
    }

    private static String jobPolicy(String kind, String body) {
        return "jobs.register('" + kind + "', function(payload, progress)\n" + body + "\nend)\n"
            + "function update() if not memory.get('done') and not tasks.current() then jobs.start('" + kind + "') end tasks.step() end\n"
            + "function on_task_done(name, ok) memory.set('done', ok) end\n";
    }

    private static String spawn(GameTestHelper h, BlockPos rel, String policy) {
        String name = PREFIX + (++counter);
        if (!Folks.spawn(h.getLevel().getServer(), name)) h.fail("could not spawn " + name);
        Vec3 at = Vec3.atBottomCenterOf(h.absolutePos(rel));
        Folks.get(name).teleportTo(h.getLevel(), at.x, at.y, at.z, 0, 0);
        String err = dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name, policy);
        if (!err.isEmpty()) h.fail("policy: " + err);
        return name;
    }

    private static String lua(String name, String code) {
        return dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, code);
    }

    private static Container chest(GameTestHelper h, BlockPos pos, ItemStack... stacks) {
        h.setBlock(pos, Blocks.CHEST);
        Container box = (Container) h.getBlockEntity(pos);
        for (int i = 0; i < stacks.length; i++) box.setItem(i, stacks[i]);
        return box;
    }

    private static String register(GameTestHelper h, String category, BlockPos pos) {
        BlockPos at = h.absolutePos(pos);
        return "storage.register('" + category + "', {x=" + at.getX() + ",y=" + at.getY() + ",z=" + at.getZ() + "})\n";
    }

    private static ItemStack worn(Item item, int damage) {
        ItemStack stack = new ItemStack(item);
        stack.setDamageValue(damage);
        return stack;
    }

    /** No data beyond durability: not renamed, enchanted or otherwise customized. */
    private static boolean plain(ItemStack stack) {
        return !stack.hasTag() || stack.getTag().getAllKeys().stream().allMatch("Damage"::equals);
    }

    private static boolean healthy(ItemStack stack) {
        int left = stack.getMaxDamage() - stack.getDamageValue();
        return stack.isDamageableItem() && left > 16 && left > stack.getMaxDamage() * 0.10;
    }

    private static boolean ofKind(ItemStack stack, Item[] kind) {
        for (Item item : kind) if (stack.is(item)) return true;
        return false;
    }

    private static int healthyPlain(Iterable<ItemStack> stacks, Item[] kind) {
        int n = 0;
        for (ItemStack s : stacks) if (ofKind(s, kind) && plain(s) && healthy(s)) n += s.getCount();
        return n;
    }

    private static java.util.List<ItemStack> contents(Container box) {
        var list = new java.util.ArrayList<ItemStack>();
        for (int i = 0; i < box.getContainerSize(); i++) if (!box.getItem(i).isEmpty()) list.add(box.getItem(i));
        return list;
    }

    private static int total(Item item, FolkPlayer folk, Container... boxes) {
        int n = 0;
        for (ItemStack s : folk.getInventory().items) if (s.is(item)) n += s.getCount();
        for (Container box : boxes) n += box.countItem(item);
        return n;
    }

    private static boolean holds(Container box, java.util.function.Predicate<ItemStack> test) {
        return contents(box).stream().anyMatch(test);
    }

    @GameTest(template = "empty16", timeoutTicks = 6000, batch = "tool_upkeep")
    public static void wornToolsReplacedAndOneSpareStocked(GameTestHelper h) {
        floor(h);
        h.setBlock(7,1,10, Blocks.CRAFTING_TABLE);
        Container wood = chest(h, new BlockPos(4,1,5), new ItemStack(Items.STICK,16), new ItemStack(Items.OAK_PLANKS,16));
        Container stone = chest(h, new BlockPos(4,1,9), new ItemStack(Items.COBBLESTONE,32));
        Container metals = chest(h, new BlockPos(7,1,3), new ItemStack(Items.IRON_INGOT,2));
        ItemStack enchanted = new ItemStack(Items.IRON_PICKAXE);
        enchanted.enchant(Enchantments.BLOCK_EFFICIENCY, 3);
        Container toolChest = chest(h, new BlockPos(10,1,5), new ItemStack(Items.STONE_AXE), enchanted,
            new ItemStack(Items.DIAMOND_SHOVEL), worn(Items.STONE_HOE,130));
        Container privateChest = chest(h, new BlockPos(13,1,9), new ItemStack(Items.IRON_AXE));
        BlockPos p = h.absolutePos(new BlockPos(13,1,9));
        String body = register(h,"wood",new BlockPos(4,1,5)) + register(h,"stone",new BlockPos(4,1,9))
            + register(h,"metals",new BlockPos(7,1,3)) + register(h,"tools",new BlockPos(10,1,5))
            + "storage.registerShared({x="+p.getX()+",y="+p.getY()+",z="+p.getZ()+"},\"monofuel's stuff\")\n"
            + "assert(tools.upkeep())\n"
            + "local needs = tools.upkeepNeeds(); assert(next(needs) == nil, 'upkeep still reports work')\n"
            + "assert(tools.upkeep())\n"
            + "assert(equip('axe'))";
        String name = spawn(h, new BlockPos(6,1,6), jobPolicy("tool_upkeep", body));
        FolkPlayer folk = Folks.get(name);
        var inventory = folk.getInventory();
        inventory.clearContent();
        inventory.setItem(0, worn(Items.IRON_AXE, 245));
        inventory.setItem(1, new ItemStack(Items.IRON_PICKAXE));
        ItemStack named = worn(Items.STONE_SHOVEL, 3);
        named.setHoverName(Component.literal("Monofuel's shovel"));
        inventory.setItem(2, named);
        h.succeedWhen(() -> {
            h.assertTrue("true".equals(lua(name,"memory.get('done')")), "tool upkeep unfinished: " + lua(name,"memory.get('__job') and memory.get('__job').phase"));
            for (Item[] kind : KINDS) {
                h.assertTrue(healthyPlain(inventory.items, kind) == 1, "bot does not carry exactly one healthy plain " + kind[0]);
                h.assertTrue(healthyPlain(contents(toolChest), kind) == 1, "Tools storage does not hold exactly one spare " + kind[0]);
                for (ItemStack s : inventory.items) h.assertTrue(!ofKind(s, kind) || (plain(s) && healthy(s)), "bot kept a worn or custom tool in use: " + s);
            }
            h.assertTrue(inventory.countItem(Items.IRON_PICKAXE) == 1 && inventory.items.stream().anyMatch(s -> s.is(Items.IRON_PICKAXE) && s.getDamageValue() == 0),
                "healthy working pickaxe was not kept");
            ItemStack held = inventory.getSelected();
            h.assertTrue(held.is(Items.STONE_AXE) && held.getDamageValue() == 0 && plain(held), "replacement axe is not equipped: " + held);
            h.assertTrue(holds(toolChest, s -> s.is(Items.IRON_AXE) && s.getDamageValue() == 245), "worn axe was not preserved in Tools storage");
            h.assertTrue(holds(toolChest, s -> s.is(Items.STONE_SHOVEL) && s.getHoverName().getString().equals("Monofuel's shovel") && s.getDamageValue() == 3),
                "custom shovel lost its data");
            h.assertTrue(holds(toolChest, s -> s.is(Items.IRON_PICKAXE) && s.isEnchanted()), "enchanted pickaxe left Tools storage");
            h.assertTrue(toolChest.countItem(Items.DIAMOND_SHOVEL) == 1, "valuable diamond shovel was taken");
            h.assertTrue(holds(toolChest, s -> s.is(Items.STONE_HOE) && s.getDamageValue() == 130), "worn stored hoe was taken or changed");
            h.assertTrue(privateChest.countItem(Items.IRON_AXE) == 1, "a tool was taken from the private shared chest");
            h.assertTrue(total(Items.STICK, folk, wood, stone, metals, toolChest) == 4, "six tools must consume twelve of the sixteen sticks");
            h.assertTrue(total(Items.COBBLESTONE, folk, wood, stone, metals, toolChest) == 22, "cobblestone shows extra or missing crafts");
            h.assertTrue(total(Items.IRON_INGOT, folk, wood, stone, metals, toolChest) == 0
                && inventory.countItem(Items.IRON_HOE) == 1, "working hoe did not use the available iron");
            Folks.despawn(h.getLevel().getServer(), name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 4500, batch = "spare_upgrade")
    public static void higherTierSpareDoesNotReplaceOrDuplicateHealthyWorkingTool(GameTestHelper h) {
        floor(h);
        h.setBlock(7,1,10,Blocks.CRAFTING_TABLE);
        Container wood=chest(h,new BlockPos(4,1,5),new ItemStack(Items.STICK,8));
        Container stone=chest(h,new BlockPos(4,1,9),new ItemStack(Items.COBBLESTONE,16));
        Container shared=chest(h,new BlockPos(10,1,5));
        String body=register(h,"wood",new BlockPos(4,1,5))+register(h,"stone",new BlockPos(4,1,9))+register(h,"tools",new BlockPos(10,1,5))
            +"tools.kinds={'axe'}; assert(tools.upkeep()); assert(tools.upkeep()); return true";
        String name=spawn(h,new BlockPos(6,1,6),jobPolicy("spare_upgrade",body));
        FolkPlayer folk=Folks.get(name);
        folk.getInventory().clearContent();
        folk.getInventory().setItem(0,worn(Items.WOODEN_AXE,5));
        h.succeedWhen(()->{
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"spare upgrade did not complete in one pass");
            h.assertTrue(folk.getInventory().countItem(Items.WOODEN_AXE)==1 && folk.getInventory().getItem(0).getDamageValue()==5,"healthy working wooden axe changed");
            h.assertTrue(shared.countItem(Items.STONE_AXE)==1 && holds(shared,s->s.is(Items.STONE_AXE)&&s.getDamageValue()==0),"one undamaged stone spare was not stored");
            h.assertTrue(folk.getInventory().countItem(Items.STONE_AXE)==0,"a spare was retained as an unnecessary working upgrade");
            h.assertTrue(total(Items.STICK,folk,wood,stone,shared)==6 && total(Items.COBBLESTONE,folk,wood,stone,shared)==13,"second pass duplicated a spare craft");
            Folks.despawn(h.getLevel().getServer(),name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_tool_upkeep")
    public static void toolUpkeepResumesAcrossNativeReload(GameTestHelper h) {
        floor(h);
        h.setBlock(7,1,10, Blocks.CRAFTING_TABLE);
        Container wood = chest(h, new BlockPos(4,1,5), new ItemStack(Items.STICK,8));
        Container stone = chest(h, new BlockPos(4,1,9), new ItemStack(Items.COBBLESTONE,16));
        Container toolChest = chest(h, new BlockPos(10,1,5));
        String body = register(h,"wood",new BlockPos(4,1,5)) + register(h,"stone",new BlockPos(4,1,9))
            + register(h,"tools",new BlockPos(10,1,5))
            + "tools.kinds = {'axe'}\nassert(tools.upkeep())\nassert(tools.upkeep())";
        String name = spawn(h, new BlockPos(6,1,6), jobPolicy("tool_upkeep", body));
        FolkPlayer folk = Folks.get(name);
        folk.getInventory().clearContent();
        folk.getInventory().setItem(0, worn(Items.IRON_AXE, 245));
        int before = dev.monofuel.wayfolk.ReloadCoordinator.generation();
        boolean[] requested = {false};
        h.onEachTick(() -> {
            if (!requested[0] && folk.getInventory().countItem(Items.STONE_AXE) > 0) {
                requested[0] = true;
                dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
        });
        h.succeedWhen(() -> {
            var status = dev.monofuel.wayfolk.ReloadCoordinator.status();
            String phase = status.get("phase").getAsString();
            if (phase.equals("rejected") || phase.equals("rolled_back")) h.fail("reload: " + status.get("reason").getAsString());
            h.assertTrue(requested[0] && phase.equals("committed") && dev.monofuel.wayfolk.ReloadCoordinator.generation() > before,
                "native reload during tool upkeep pending");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")), "tool upkeep did not resume");
            var inventory = folk.getInventory();
            h.assertTrue(healthyPlain(inventory.items, KINDS[0]) == 1, "bot does not carry one healthy axe after reload");
            h.assertTrue(healthyPlain(contents(toolChest), KINDS[0]) == 1, "reload changed the spare axe count");
            h.assertTrue(total(Items.STONE_AXE, folk, wood, stone, toolChest) == 2, "reload crafted an extra axe");
            h.assertTrue(total(Items.COBBLESTONE, folk, wood, stone, toolChest) == 10
                && total(Items.STICK, folk, wood, stone, toolChest) == 4, "reload duplicated or lost axe materials");
            h.assertTrue(holds(toolChest, s -> s.is(Items.IRON_AXE) && s.getDamageValue() == 245), "worn axe was not preserved across reload");
            Folks.despawn(h.getLevel().getServer(), name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 4000, batch = "tool_upkeep")
    public static void pendingHumanRequestKeepsIronAndDefersSpares(GameTestHelper h) {
        floor(h);
        h.setBlock(7,1,10, Blocks.CRAFTING_TABLE);
        Container wood = chest(h, new BlockPos(4,1,5), new ItemStack(Items.STICK,8));
        Container stone = chest(h, new BlockPos(4,1,9), new ItemStack(Items.COBBLESTONE,8));
        Container metals = chest(h, new BlockPos(7,1,3), new ItemStack(Items.IRON_INGOT,3));
        Container toolChest = chest(h, new BlockPos(10,1,5));
        String body = register(h,"wood",new BlockPos(4,1,5)) + register(h,"stone",new BlockPos(4,1,9))
            + register(h,"metals",new BlockPos(7,1,3)) + register(h,"tools",new BlockPos(10,1,5))
            + "memory.set('requests', {{id=41, kind='iron_pickaxe', status='blocked', retryAt=900000000, count=1}})\n"
            + "tools.kinds = {'axe'}\nassert(tools.upkeep())";
        String name = spawn(h, new BlockPos(6,1,6), jobPolicy("tool_upkeep", body));
        FolkPlayer folk = Folks.get(name);
        folk.getInventory().clearContent();
        folk.getInventory().setItem(0, worn(Items.IRON_AXE, 245));
        h.succeedWhen(() -> {
            h.assertTrue("true".equals(lua(name,"memory.get('done')")), "tool upkeep unfinished");
            var inventory = folk.getInventory();
            h.assertTrue(inventory.items.stream().anyMatch(s -> s.is(Items.STONE_AXE) && s.getDamageValue() == 0), "worn axe was not replaced from cobblestone");
            h.assertTrue(total(Items.IRON_INGOT, folk, wood, stone, metals, toolChest) == 3, "upkeep spent iron reserved for a pending request");
            h.assertTrue(healthyPlain(contents(toolChest), KINDS[0]) == 0, "spare was crafted while a human request is pending");
            h.assertTrue(holds(toolChest, s -> s.is(Items.IRON_AXE) && s.getDamageValue() == 245), "worn axe was not preserved");
            Folks.despawn(h.getLevel().getServer(), name);
        });
    }
}
