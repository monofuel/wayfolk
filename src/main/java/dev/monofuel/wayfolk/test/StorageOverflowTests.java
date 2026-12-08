package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.nbt.ListTag;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.DoorBlock;
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraft.world.level.block.state.properties.DoubleBlockHalf;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_storage_overflow")
@PrefixGameTestTemplate(false)
public class StorageOverflowTests {
    private static String lua(String name,String code) { return dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,code); }
    private static String pos(BlockPos p) { return "{x="+p.getX()+",y="+p.getY()+",z="+p.getZ()+"}"; }
    private static void house(GameTestHelper h,int x0,int x1) {
        for(int x=x0;x<=x1;x++) for(int z=1;z<=5;z++) if(x==x0||x==x1||z==1||z==5)
            for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.OAK_PLANKS);
        var door=Blocks.OAK_DOOR.defaultBlockState().setValue(DoorBlock.FACING,Direction.WEST);
        h.setBlock(x0,1,3,door);h.setBlock(x0,2,3,door.setValue(DoorBlock.HALF,DoubleBlockHalf.UPPER));
    }
    private static ListTag items(Container c) {
        ListTag out=new ListTag();
        for(int i=0;i<c.getContainerSize();i++) { CompoundTag t=new CompoundTag();t.putInt("slot",i);c.getItem(i).save(t);out.add(t); }
        return out;
    }
    private static int count(String name,Item item,boolean named) {
        return Folks.get(name).getInventory().items.stream().filter(s->s.is(item)&&s.hasCustomHoverName()==named).mapToInt(ItemStack::getCount).sum();
    }
    @GameTest(template="empty16",timeoutTicks=1200)
    public static void visibleFullChestDoesNotDelayUseOfReachableSpare(GameTestHelper h) {
        WayfolkTests.floor(h);
        BlockPos full=new BlockPos(2,1,2), spare=new BlockPos(10,1,2);
        h.setBlock(full,Blocks.CHEST);
        h.setBlock(spare,Blocks.CHEST);
        Container source=(Container)h.getBlockEntity(full);
        for(int i=0;i<source.getContainerSize();i++) source.setItem(i,new ItemStack(Items.WHEAT,64));
        ListTag original=items(source);
        String name="Room"+Long.toString(System.nanoTime(),36);
        h.assertTrue(Folks.spawn(h.getLevel().getServer(),name),"spawn failed");
        var folk=Folks.get(name);
        Vec3 start=Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(2,1,7)));
        folk.teleportTo(h.getLevel(),start.x,start.y,start.z,0,0);
        folk.getInventory().setItem(1,new ItemStack(Items.WHEAT,8));
        ItemStack named=new ItemStack(Items.WHEAT,2);
        named.setHoverName(Component.literal("Keep this wheat"));
        folk.getInventory().setItem(2,named);
        String code="""
            jobs.register('check_room',function()
              local full,spare=%s,%s
              storage.requestCapacity(full,'wheat')
              local approach,walks=approachContainer,{}
              approachContainer=function(x,y,z)
                walks[#walks+1]=x
                return approach(x,y,z)
              end
              local ok,why=storage.expand('food')
              approachContainer=approach
              assert(ok,why)
              assert(#walks==1 and walks[1]==spare.x,'a loaded full chest caused a capacity detour')
              assert(not (memory.get('storage_capacity_needed') or {}).food and not memory.get('storage_expansion'))
              assert(storage.transfer(spare,'wheat','deposit',8,nil,1,true)==8,'could not use the verified spare chest')
              return true
            end)
            update=function()
              if not memory.get('room_started') then memory.set('room_started',true);jobs.start('check_room') end
              tasks.step()
            end
            on_task_done=function(_,ok,why) memory.set('room_result',ok and 'complete' or tostring(why)) end
            """.formatted(pos(h.absolutePos(full)),pos(h.absolutePos(spare)));
        h.assertTrue(dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,code).isEmpty(),"fixture policy failed");
        h.succeedWhen(() -> {
            h.assertTrue("complete".equals(lua(name,"memory.get('room_result')")),"capacity check or transfer unfinished");
            Container dest=(Container)h.getBlockEntity(spare);
            h.assertTrue(dest.getItem(0).is(Items.WHEAT)&&dest.getItem(0).getCount()==8,"actual ordinary wheat missing");
            h.assertTrue(folk.position().distanceTo(start)>4&&items(source).equals(original),"spare approach or original chest custody changed");
            h.assertTrue(count(name,Items.WHEAT,false)==0&&count(name,Items.WHEAT,true)==2,"named or ordinary wheat custody changed");
            Folks.despawn(h.getLevel().getServer(),name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 1200, batch = "independent_capacity_pressure")
    public static void aLocalFallbackPreservesTheEarlierFullWorksite(GameTestHelper h) {
        WayfolkTests.floor(h);
        house(h, 1, 5);
        house(h, 9, 13);
        BlockPos first = new BlockPos(2, 1, 2), spare = new BlockPos(4, 1, 2), earlier = new BlockPos(10, 1, 2);
        h.setBlock(first, Blocks.CHEST);
        h.setBlock(spare, Blocks.CHEST);
        h.setBlock(earlier, Blocks.CHEST);
        var local = (Container) h.getBlockEntity(first);
        var annex = (Container) h.getBlockEntity(earlier);
        for (int i = 0; i < local.getContainerSize(); i++) {
            local.setItem(i, new ItemStack(Items.WHEAT, 64));
            annex.setItem(i, new ItemStack(Items.WHEAT, 64));
        }
        var localBefore = items(local);
        var annexBefore = items(annex);
        var base = h.absolutePos(BlockPos.ZERO);
        String code = """
            jobs.register('worksite_pressure',function()
              local first,spare,earlier=%s,%s,%s
              memory.set('settlement',{schema=1,buildings={home={footprint={x0=%d,x1=%d,z0=%d,z1=%d}},
                annex={footprint={x0=%d,x1=%d,z0=%d,z1=%d}}},roads={}})
              storage.requestCapacity(earlier,'wheat')
              assert((memory.get('storage_capacity_sources') or {}).food.x==earlier.x)
              assert(storage.transfer(first,'wheat','deposit',8,nil,1,true)==0)
              assert(storage.transfer(spare,'wheat','deposit',8,nil,1,true)==8)
              return true
            end)
            update=function()
              if not memory.get('pressure_started') then memory.set('pressure_started',true);jobs.start('worksite_pressure') end
              tasks.step()
            end
            on_task_done=function(_,ok,why) memory.set('pressure_result',ok and 'complete' or tostring(why)) end
            """.formatted(pos(h.absolutePos(first)), pos(h.absolutePos(spare)), pos(h.absolutePos(earlier)),
                base.getX() + 1, base.getX() + 5, base.getZ() + 1, base.getZ() + 5,
                base.getX() + 9, base.getX() + 13, base.getZ() + 1, base.getZ() + 5);
        String name = WayfolkTests.spawn(h, new BlockPos(3, 1, 4), code);
        var folk = Folks.get(name);
        folk.getInventory().setItem(1, new ItemStack(Items.WHEAT, 8));
        var named = new ItemStack(Items.WHEAT, 2);
        named.setHoverName(Component.literal("Keep named wheat"));
        folk.getInventory().setItem(2, named);
        h.onEachTick(() -> {
            String result = lua(name, "memory.get('pressure_result')");
            if (result.equals("nil") || result.equals("error: no snapshot yet")) return;
            h.assertTrue(result.equals("complete"), "ordinary fallback failed: " + result);
            h.assertTrue(WayfolkTests.stored(h, spare, Items.WHEAT) == 8 && count(name, Items.WHEAT, false) == 0
                && ItemStack.matches(folk.getInventory().getItem(2), named)
                && items(local).equals(localBefore) && items(annex).equals(annexBefore),
                "the real transfer changed the other chests or lost wheat");
            h.assertTrue("true".equals(lua(name, "local source=(memory.get('storage_capacity_sources') or {}).food;"
                + "return source and source.x==" + h.absolutePos(earlier).getX()
                + " and storage.pendingCategory()=='food' and memory.get('storage_expansion')==nil")),
                "a local fallback erased the other worksite's observed full chest");
            Folks.despawn(h.getLevel().getServer(), name);
            h.succeed();
        });
    }

    @GameTest(template="empty16", timeoutTicks=1200)
    public static void ordinaryDepositSkipsChestWithOnlyNamedMergeRoom(GameTestHelper h) {
        ordinaryDeposit(h, false);
    }

    @GameTest(template="empty16", timeoutTicks=1200)
    public static void ordinaryDepositUsesMergeRoomInAnOccupiedChest(GameTestHelper h) {
        ordinaryDeposit(h, true);
    }

    private static void ordinaryDeposit(GameTestHelper h, boolean merge) {
        WayfolkTests.floor(h);
        BlockPos first = new BlockPos(2, 1, 2);
        BlockPos spare = new BlockPos(10, 1, 2);
        h.setBlock(first, Blocks.CHEST);
        h.setBlock(spare, Blocks.CHEST);
        Container original = (Container) h.getBlockEntity(first);
        for (int i = 0; i < original.getContainerSize(); i++) {
            original.setItem(i, new ItemStack(Items.WHEAT, 64));
        }
        original.getItem(0).setCount(60);
        if (!merge) original.getItem(0).setHoverName(Component.literal("Keep named wheat"));
        ListTag before = items(original);
        String code = """
            jobs.register('deposit_check',function()
              local first,spare=%s,%s
              memory.set('storage',{food={first,spare}})
              local approach,visits=approachContainer,{}
              approachContainer=function(x,y,z)
                visits[#visits+1]=x==first.x and 'first' or x==spare.x and 'spare' or 'other'
                return approach(x,y,z)
              end
              local ok,why=storage.put('food','^wheat$',8,true)
              approachContainer=approach
              memory.set('deposit_visits',table.concat(visits,','))
              assert(ok,why)
              return true
            end)
            function update()
              if not memory.get('deposit_started') then memory.set('deposit_started',true);jobs.start('deposit_check') end
              tasks.step()
            end
            function on_task_done(_,ok,why) memory.set('deposit_result',ok and 'complete' or tostring(why)) end
            """.formatted(pos(h.absolutePos(first)), pos(h.absolutePos(spare)));
        String name = WayfolkTests.spawn(h, new BlockPos(2, 1, 7), code);
        var folk = Folks.get(name);
        ItemStack kept = new ItemStack(Items.WHEAT, 2);
        kept.setHoverName(Component.literal("Keep carried wheat"));
        folk.getInventory().setItem(0, kept);
        folk.getInventory().setItem(1, new ItemStack(Items.WHEAT, 8));
        h.onEachTick(() -> {
            String result = lua(name, "memory.get('deposit_result')");
            if (result.equals("nil") || result.equals("error: no snapshot yet")) return;
            h.assertTrue(result.equals("complete"), "ordinary deposit failed: " + result);
            int stored = WayfolkTests.stored(h, spare, Items.WHEAT);
            String visits = lua(name, "memory.get('deposit_visits')");
            System.out.printf("ordinary deposit merge=%s visits=%s first=%d spare=%d%n",
                merge, visits, original.getItem(0).getCount(), stored);
            h.assertTrue(visits.equals(merge ? "first,first,spare" : "spare"),
                "ordinary deposit took an unnecessary route: " + visits);
            h.assertTrue(stored == (merge ? 4 : 8) && count(name, Items.WHEAT, false) == 0
                && count(name, Items.WHEAT, true) == 2 && folk.onGround(), "ordinary deposit did not conserve the stock");
            if (merge) {
                h.assertTrue(original.getItem(0).getCount() == 64, "did not merge into the ordinary stack");
            } else {
                h.assertTrue(items(original).equals(before), "changed the occupied chest");
            }
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }

    @GameTest(template="empty16",timeoutTicks=8000)
    public static void fullHomeUsesExistingSharedStoreWithOwnedPlacementAndReload(GameTestHelper h) {
        capacity(h, ExpansionCase.ANNEX);
    }
    @GameTest(template="empty16",timeoutTicks=8000)
    public static void fullFloorUsesUpperChestWithoutBlockingLowerStorage(GameTestHelper h) {
        capacity(h, ExpansionCase.UPPER);
    }

    @GameTest(template = "empty16", timeoutTicks = 8000, batch = "storage_capacity_changed_slot")
    public static void expansionRechecksAnOrdinaryChestAfterAHotbarChange(GameTestHelper h) {
        capacity(h, ExpansionCase.CHANGED_SLOT);
    }

    static void obstructedSiteRetainsPressureAndUsesAnotherCell(GameTestHelper h) {
        capacity(h, ExpansionCase.OBSTRUCTED_SITE);
    }

    private enum ExpansionCase { ANNEX, UPPER, CHANGED_SLOT, OBSTRUCTED_SITE }

    private static void capacity(GameTestHelper h, ExpansionCase scenario) {
        boolean stacked = scenario == ExpansionCase.UPPER || scenario == ExpansionCase.CHANGED_SLOT;
        boolean changeSlot = scenario == ExpansionCase.CHANGED_SLOT;
        boolean obstructSite = scenario == ExpansionCase.OBSTRUCTED_SITE;
        WayfolkTests.floor(h);house(h,1,5);house(h,9,13);
        BlockPos food=new BlockPos(2,1,2);
        // The annex control has no usable upper tier either; keep the lower lid clear.
        if(!stacked) h.setBlock(food.above(2),Blocks.OAK_PLANKS);
        BlockPos[] kept={food,new BlockPos(4,1,2),new BlockPos(2,1,4),new BlockPos(4,1,4),new BlockPos(10,1,2),new BlockPos(12,1,2)};
        ListTag[] original=new ListTag[kept.length];
        for(int k=0;k<kept.length;k++) {
            // All lower lids stay clear. Other home chests have no usable upper tier.
            if (k > 0 && k < 4) h.setBlock(kept[k].above(2),Blocks.OAK_PLANKS);
            h.setBlock(kept[k],Blocks.CHEST);Container c=(Container)h.getBlockEntity(kept[k]);
            if(k==0) for(int i=0;i<27;i++) c.setItem(i,new ItemStack(Items.WHEAT,64));
            else {
                ItemStack s=new ItemStack(Items.BOOK,64);
                s.setHoverName(Component.literal("kept fixture "+k));
                for(int i=0;i<27;i++) c.setItem(i,s.copy());
            }
            original[k]=items(c);
        }
        h.setBlock(3,1,3,Blocks.CRAFTING_TABLE);
        BlockPos o=h.absolutePos(BlockPos.ZERO),a=h.absolutePos(food);
        String name="O80"+Long.toString(System.nanoTime(),36);
        h.assertTrue(Folks.spawn(h.getLevel().getServer(),name),"spawn failed");
        var folk=Folks.get(name);Vec3 at=Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(6,1,7)));
        folk.teleportTo(h.getLevel(),at.x,at.y,at.z,0,0);
        folk.getInventory().setItem(0,new ItemStack(Items.STONE_PICKAXE));
        folk.getInventory().setItem(1,new ItemStack(Items.WHEAT,8));
        ItemStack named=new ItemStack(Items.CHEST);named.setHoverName(Component.literal("keep this chest"));folk.getInventory().setItem(2,named);
        folk.getInventory().setItem(3,new ItemStack(Items.CHEST));
        folk.getInventory().setItem(4,new ItemStack(Items.OAK_SIGN,2));
        folk.getInventory().setItem(5,new ItemStack(Items.RAW_IRON,4));
        ItemStack ingots=new ItemStack(Items.IRON_INGOT,2);ingots.setHoverName(Component.literal("other stock"));folk.getInventory().setItem(6,ingots);
        var lateNamed = new ItemStack(Items.CHEST);
        lateNamed.setHoverName(Component.literal("Keep the replacement chest"));
        if (changeSlot) folk.getInventory().setItem(20, lateNamed.copy());
        StringBuilder setup=new StringBuilder();
        setup.append("memory.set('house',{x0=").append(o.getX()+1).append(",x1=").append(o.getX()+5).append(",z0=").append(o.getZ()+1).append(",z1=").append(o.getZ()+5).append(",floorY=").append(o.getY()).append(",wood='oak',door='west'})\n");
        setup.append("local v=settlement.get();local p=housePlan(").append(o.getX()+9).append(',').append(o.getZ()+1).append(',').append(o.getX()+13).append(',').append(o.getZ()+5).append(',').append(o.getY()).append(",'oak','west')\n");
        setup.append("v.buildings.requested_store_5={id='requested_store_5',purpose='shared storage shed',requestedKind='storage',requestedStorage=true,state='complete',plan=p,footprint={x0=p.x0,x1=p.x1,z0=p.z0,z1=p.z1},entrance=").append(pos(h.absolutePos(new BlockPos(8,1,3)))).append("};memory.set('settlement',v)\n");
        if(stacked) {
            setup.append("v.buildings.requested_store_5=nil;memory.set('settlement',v)\n");
            setup.append("memory.set('shared_storage',{").append(pos(a.above())).append("})\n");
        }
        setup.append("memory.set('requests',{{id=77,kind='mine_ore',status='parked',item='raw_iron',count=4,yield={raw_iron=4},stored={},actor='other-owner',recipient='other-owner'}});memory.set('r80_init',true)\n");
        String policy="""
            jobs.register('r80_storage',function()
              if not memory.get('r80_init') then %s end
              if not memory.get('r80_supplied') then
                assert(waitUntil(function() return countItem('^wheat$')>=8 and countItem('^chest$')>=2 end,200),'fixture supplies missing')
                memory.set('r80_supplied',true)
              end
              if not memory.get('r80_capacity_ready') then
                -- This case exercises a requested new container at a full
                -- managed storage site. Ordinary deposits can use other chests.
                if not memory.get('storage_expansion') then storage.requestCapacity(%s,'wheat') end
                local ok,why=storage.expand('food');if not ok then memory.set('r80_failure',tostring(why));return false end
                memory.set('r80_capacity_ready',true)
              end
              local ok,why=storage.put('food','^wheat$',8)
              if not ok then memory.set('r80_failure',tostring(why));return false end
              memory.set('r80_done',true);return true
            end)
            local checkpoint=jobs.checkpoint
            jobs.checkpoint=function(p)
              checkpoint(p)
              if p and p.phase=='expanding storage' and not memory.get('r80_hold') then
                memory.set('r80_hold',true)
                while not memory.get('r80_release') do checkpoint({phase='retaining confirmed overflow'});coroutine.yield() end
              end
            end
            update=function()
              if not memory.get('r80_done') and not memory.get('r80_failure') and not tasks.current() then jobs.start('r80_storage') end
              tasks.step()
            end
            """.formatted(setup, pos(a));
        if (changeSlot) policy += """
            local originalPlace=placeAt
            placeAt=function(site,x,y,z,pattern,options)
              local p=memory.get("storage_expansion")
              if p and p.phase=="placing" and pattern=="^chest$" and options.slot and
                  not memory.get("r80_changed_slot") then
                memory.set("r80_changed_slot",options.slot)
                waitTicks(2)
              end
              return originalPlace(site,x,y,z,pattern,options)
            end
            """;
        if (obstructSite) policy += """
            local prepare=storage.capacityFixtures
            storage.capacityFixtures=function(p)
              local wanted,why=prepare(p)
              assert(wanted,why)
              local source=%s
              source.item='wheat'
              assert(nativeSameStorageCapacitySource(source,memory.get('storage_capacity_sources').food))
              assert(storage.pendingCategory()=='food')
              if not memory.get('r80_obstructed') then
                memory.set('r80_obstructed',p.x..','..p.y..','..p.z)
                waitTicks(4)
              end
              return wanted,why
            end
            """.formatted(pos(a));
        String err=dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,policy);h.assertTrue(err.isEmpty(),"policy: "+err);
        boolean[] reload={false},released={false};int before=ReloadCoordinator.generation();
        int[] changed={-1};
        BlockPos[] obstruction = {null};
        h.onEachTick(() -> {
            if (obstructSite && obstruction[0] == null) {
                String cell = lua(name, "memory.get('r80_obstructed')");
                if (cell.matches("-?\\d+,-?\\d+,-?\\d+")) {
                    String[] xyz = cell.split(",");
                    obstruction[0] = new BlockPos(Integer.parseInt(xyz[0]), Integer.parseInt(xyz[1]), Integer.parseInt(xyz[2]));
                    h.assertTrue(h.getLevel().getBlockState(obstruction[0]).isAir(), "the selected site was already obstructed");
                    h.getLevel().setBlockAndUpdate(obstruction[0], Blocks.COBBLESTONE.defaultBlockState());
                }
            }
            if (changeSlot && changed[0] < 0) {
                String selected = lua(name, "memory.get('r80_changed_slot')");
                if (selected.matches("[0-8]")) {
                    int slot = Integer.parseInt(selected);
                    var inv = folk.getInventory();
                    var ordinary = inv.getItem(slot);
                    h.assertTrue(ordinary.is(Items.CHEST) && !ordinary.hasTag() &&
                        ItemStack.matches(inv.getItem(20), lateNamed), "fixture lost the original ordinary or replacement chest");
                    inv.setItem(slot, lateNamed.copy());
                    inv.setItem(20, ordinary);
                    changed[0] = slot;
                }
            }
            if (changed[0] >= 0) h.assertTrue(ItemStack.matches(folk.getInventory().getItem(changed[0]), lateNamed),
                "capacity placement consumed the named replacement chest");
            String failure=lua(name,"memory.get('r80_failure')");
            if(failure.equals("error: no snapshot yet")) return;
            h.assertTrue(failure.equals("nil"),"overflow task blocked: "+failure);
            if(!reload[0]&&lua(name,"memory.get('r80_hold')==true").equals("true")) {reload[0]=true;ReloadCoordinator.request("lua");}
            if(reload[0]&&!released[0]&&WayfolkTests.reloaded(h,folk,before)) {released[0]=true;lua(name,"memory.set('r80_release',true)");}
            if(lua(name,"memory.get('r80_done')==true and not tasks.current()").equals("true")) {
                h.assertTrue(released[0],"confirmed overflow never crossed reload");
                h.assertTrue((!changeSlot || changed[0] >= 0) &&
                    count(name, Items.CHEST, true) == (changeSlot ? 2 : 1) && count(name, Items.CHEST, false) == 0,
                    "capacity spent a named/reserved chest instead of its plain stack");
                h.assertTrue(count(name,Items.RAW_IRON,false)==4&&count(name,Items.IRON_INGOT,true)==2,"other-request/custom stock changed");
                for(int k=0;k<kept.length;k++) h.assertTrue(original[k].equals(items((Container)h.getBlockEntity(kept[k]))),"existing container contents/NBT changed: "+k);
                String storeId=stacked?"home":"requested_store_5";
                String cell=lua(name,"for _,c in ipairs(settlement.get().buildings."+storeId+".furniture or {}) do "
                    +"if c.category=='food' then return c.x..','..c.y..','..c.z end end");
                String[] xyz=cell.split(",");BlockPos added=new BlockPos(Integer.parseInt(xyz[0]),Integer.parseInt(xyz[1]),Integer.parseInt(xyz[2]));
                if (obstructSite) {
                    h.assertTrue(obstruction[0] != null && !added.equals(obstruction[0]),
                        "capacity did not choose an alternate site");
                    h.assertTrue(h.getLevel().getBlockState(obstruction[0]).is(Blocks.COBBLESTONE),
                        "capacity overwrote the obstructing block");
                }
                if(stacked) {
                    h.assertTrue(added.equals(a.above()),"capacity did not use the lower chest's upper tier");
                    h.assertTrue(lua(name,"return #memory.get('shared_storage')==1").equals("true"),
                        "placing at the actually empty cell rewrote a historical observation");
                    h.assertTrue(h.getLevel().getBlockState(a).getMenuProvider(h.getLevel(),a)!=null,"upper capacity blocked the lower lid");
                    h.assertTrue(h.getLevel().getBlockState(added).getMenuProvider(h.getLevel(),added)!=null,"upper chest cannot open");
                } else h.assertTrue(added.getX()>o.getX()+9&&added.getX()<o.getX()+13,"capacity did not use the shared annex");
                Container destination=(Container)h.getLevel().getBlockEntity(added);int wheat=0;
                for(int i=0;i<destination.getContainerSize();i++) if(destination.getItem(i).is(Items.WHEAT)) wheat+=destination.getItem(i).getCount();
                h.assertTrue(wheat==8&&count(name,Items.WHEAT,false)==0,"actual overflow delivery not conserved");
                boolean label=false;
                for(Direction d:Direction.Plane.HORIZONTAL) if(h.getLevel().getBlockEntity(added.relative(d)) instanceof SignBlockEntity s)
                    label|=s.getFrontText().getMessage(0,false).getString().equals("Food & Seeds")||s.getFrontText().getMessage(0,false).getString().equals("Food &");
                h.assertTrue(label,"new capacity lacks its actual food label");
                String pool=stacked?"not ((memory.get('storage_overflow') or {}).food or {}).home":"memory.get('storage_overflow').food.home=='requested_store_5'";
                h.assertTrue(lua(name,"local r=memory.get('requests')[1];return r.id==77 and r.status=='parked' and r.recipient=='other-owner' and r.yield.raw_iron==4 and "+pool+" and not (memory.get('storage_capacity_needed') or {}).food and memory.get('__transfer')==nil and next(memory.get('storage') or {})==nil").equals("true"),"assignment/pressure/receipt custody did not survive");
                String site = stacked ? "upper tier/both lids usable" : obstructSite ? "alternate annex cell/obstruction preserved" : "shared annex";
                System.out.println("PASS storage-overflow actual "+site+"/newChest1/labeled/deposited8/reload/old containers fullNBT/raw4+named2+namedChest1 preserved");
                Folks.despawn(h.getLevel().getServer(),name);h.succeed();
            }
        });
    }
}
