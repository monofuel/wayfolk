# Bot tests

Run these commands from the Wayfolk checkout. Setup and the pinned toolchain are covered in the [README](../README.md).

```sh
scripts/test-bots unit
WAYFOLK_ALLOW_FORGE=1 scripts/test-bots forge smoke
WAYFOLK_LLM_BASE_URL=https://switchyard.mle.monofuel.dev/v1 WAYFOLK_LLM_MODEL=local \
  scripts/test-bots model remote bench
```

## Deterministic integration

| Argument after `forge` | What the test observes |
| --- | --- |
| `smoke` | Both `remote` and `tree` in one Forge launch. |
| `remote` | Authenticated API, adaptive Lua, an actual interrupted walk with unchanged recipe inputs, and a decision-service outage followed by one physical delivery despite a lost response and controller reconnect. |
| `tree` | Actual cuts, tool wear, pickup, replanting, protected stock, elevated or obstructed approaches, and recovery from an interruption while a pillar is standing. |
| `restart` | The original delivered item and same-ID receipt survive two separate Forge JVMs; the replay produces no extra item. |
| `owners` | Separate owners and storage, full or unreachable destinations, ordinary tools, and stopping, resuming and Lua-reloading the same wood job. |
| `recovery` | Native reload during a real Drop Off sorting job with changed destination stock, retained paper and unchanged private/named/reserved stock. |

## Configured-model end to end

Use `scripts/test-bots model remote CASE` or `scripts/test-bots model companion CASE`. The remote test uses the external controller and authenticated API. The ordinary companion runs the decision and action code in the Forge test process. Both receive normal private player messages and use the configured Switchyard `local` model.

| Case | Required outcome |
| --- | --- |
| `bench` | One crafting bench reaches the requested chest after harvesting and replanting ordinary timber. |
| `iron` | A new iron pickaxe reaches shared Tools storage following ordinary timber, tool, quarry and smelting prerequisites. |
| `pyramid` | The original 35-cell, three-tier cobblestone footprint is built from freshly quarried stone. |
| `diamonds` | Four fresh diamond cuts with a newly made iron pickaxe and exactly four diamonds in shared Metals storage. |
| `memory` | A private fact is taught, recalled, corrected and forgotten. Another player receives neither version of the fact. |
| `reload` | An original bench request survives an in-flight native reload with the same request ID and exactly one delivery. |

Gitea runs unit, Forge integration and configured-model jobs automatically on relevant pushes. The model job reports the bench baseline separately and also runs every extended case for both actors. Gitea's manual dispatch can select one Forge group or one model actor and case for diagnosis. These are separate from local work and can be read once the jobs finish.

`WAYFOLK_TEST_RESULTS` sets the directory for per-case reports. Gitea uploads those reports with separate build, launch and gameplay timings. A report of partial progress, refusal, missing configuration or timeout establishes no completed task. Use the run for the exact revision you are evaluating. `WAYFOLK_TEST_KEEP_FAILED=1` preserves private local failure evidence for debugging. Keep those worlds, journals and raw conversations out of Git and CI artifacts.
