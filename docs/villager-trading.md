# Villager trading primitives

Trading is developing. The owned job below discovers nearby visible shops,
walks to them, buys and stores a bounded goal. Upkeep can offer a needed healthy
shared spare when an ordinary trader and usable emeralds are actually observed.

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

The job frees its hand itself when the hotbar is full and the backpack has
room: it parks a whole ordinary stack with the existing inventory swap action
and verifies it before opening the shop. Custom slots, another request's
reserved stock and the job's owned currency/output slots are left in place.

`trading.prepare(trader, offer, inventory, wanted, maxCosts, operation)` prepares
one purchase. `wanted` names the useful output and remaining quantity;
`maxCosts` maps ordinary payment item names to maximum total prices. Preparation
uses inspected plain stacks, preserves existing request ingredients and owned
mining/workshop/tool supplies, skips custom stock, and requires an empty output
slot. An optional job owner excludes only that same job's own payment reserve;
other requests and ingredients stay reserved. It does not choose a new goal or decide that an arbitrary purchase is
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
Each new operation binds to the last terminal receipt. An uncertain transaction
blocks a different purchase; absence of a reply is never permission to create
a replacement operation.

An authorized caller can start the existing resumable `trade` job with a stable
goal `id`, ordinary output `item`, exact `count`, per-trade `maxCosts` and optional
whole-goal `budget`. It retains the output and quantities across movement,
interruption and reload. Payment must be reserve-approved. Missing emeralds can
be withdrawn from observed plain stock in registered shared Metals storage;
other payment ingredients must already be carried. Currency withdrawal uses
the existing durable transfer receipts, records exact gained slot shares, and
returns unspent change to shared storage on completion or cancellation.
Registered shared storage must exist before buying. A batch makes at most eight
purchases; stock/budget/access blockers retain the goal with a wall-clock
cooldown. Repeated checks keep the original deadline, and unresolved receipts
do not repeatedly restart physical jobs. It observes actual stock again when
due, never forces a restock. A settled stock wait leaves other upkeep available.

Purchased outputs are reserved to that job and deposited from their exact
ordinary inventory slot through the existing durable transfer receipts.
Storage failure retains that custody and requests capacity. `trading.cancel()`
marks the owned job for cancellation. An unexecuted operation gets an ordered
cancellation tombstone; an already bought output is delivered without another
purchase. Cancellation does not report the original goal as achieved. Stop/stay
can park the job; priority work settles admitted operations and retains the same
goal in its background checkpoint. Pausing does not cancel the remainder.

Main-world availability, useful completed trades and natural villager restocking
still require actual environmental evidence. Selling farm stock to generate new
currency and handling custom/enchanted outputs remain incomplete. Do not count
traded materials or equipment as mined resources.
