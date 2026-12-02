# Villager trading primitives

Trading is developing. These primitives do not yet provide an autonomous
settlement shopping job, delivery or restock scheduling.

`inspectVillagers()` observes at most sixteen visible loaded traders within
24 blocks. It reports identity, position, profession, level and busy state.
It never opens a shop or generates offers. An empty local observation does
not establish that the world has no villagers; unknown offers remain unknown.

`inspectVillagerOffers(id, uuid)` is an explicit ordinary interaction. The
companion needs an empty hand, no unsettled inventory interaction, and a visible
adult trader within three blocks who is not serving another player. It opens
the vanilla shop, reports adjusted prices, outputs and stock, then closes its
own menu. Opening a shop can generate vanilla offers; this is different from
the passive observation above.

`trading.prepare(trader, offer, inventory, wanted, maxCosts, operation)` prepares
one purchase. `wanted` names the useful output and remaining quantity;
`maxCosts` maps ordinary payment item names to maximum total prices. Preparation
uses inspected plain stacks, preserves existing request ingredients and owned
mining/workshop/tool supplies, skips custom stock, and requires an empty output
slot. It does not choose a new goal or decide that an arbitrary purchase is
useful. Unknown prices or item metadata are blockers.

`tradeVillager(plan)` executes that prepared operation. It rechecks the reached
trader, actual offer, exact payment stacks and empty output slot before using
normal menu clicks. One output pickup buys one trade; it never quick-moves
multiple purchases. The returned receipt reports actual payment, output and
offer-use changes. Custom outputs need an item-specific purchase plan and are
currently refused.

The calling job must durably retain the operation and its plan before issuing
the query. The Java player retains its last transaction result so a sequential
operation can recover a lost reply without buying again, including across a
native reload. Reusing that operation with changed arguments refuses. This is
not a permanent archive of older operations or a power-loss atomicity guarantee.
An uncertain transaction requires reconciliation before another purchase;
absence of a reply is never permission to create a replacement operation.

Autonomous scheduling, cancellation/reconciliation, storage delivery and bounded
restock recovery still need to be connected and verified before this is a full
trading job. Do not count traded materials or equipment as mined resources.
