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

Specify both actor and case. A passing Forge result must also report the exact fixture identity, including the phase of each restart process. The runner records this check in the summary TSV.
For companion Stay cases, the runner logs the command, policy callback, observed mode and checked output with their simulation ticks. A completion that occurred despite Stay remains a failure while the observer records any late callback.

| Case | Required outcome |
| --- | --- |
| `bench` | One crafting bench reaches the requested chest after harvesting and replanting ordinary timber. |
| `iron` | A new iron pickaxe reaches shared Tools storage following ordinary timber, tool, quarry and smelting prerequisites. |
| `pyramid` | The original 35-cell, three-tier cobblestone footprint is built from freshly quarried stone. |
| `diamonds` | Four fresh diamond cuts with a newly made iron pickaxe and exactly four diamonds in shared Metals storage. |
| `memory` | A private fact is taught, recalled, corrected and forgotten. Another player receives neither version of the fact. |
| `reload` | An original bench request survives an in-flight native reload with the same request ID and exactly one delivery. |
| `cancel` | The requesting player says Stay after a physical cut. Movement and cutting stop, and the bot keeps the original inputs without crafting or delivering a bench. |
| `takeover` | On the remote path, a competing controller cannot claim the live journal. An authorized replacement continues the same job after the first controller exits. On the companion path, the owner interrupts the work and asks it to resume the same job. |
| `restart` | The first Forge JVM saves an unfinished physical harvest, then exits. The second uses the same player identity, world, stock and request, with no resubmission. The test requires exactly one bench at the original destination. |

Gitea runs unit, Forge integration and configured-model jobs automatically on relevant pushes. The model job reports the bench baseline separately and runs the extended cases sequentially on the shared inference route, with twenty Forge launches across both actors. Restart requires two JVMs for each actor. Each launch retains the same 330-second bound. The job has a separate outer deadline for preparation and the full sequence. Gitea's manual dispatch can select one Forge group or one model actor and case.

`WAYFOLK_TEST_RESULTS` sets the directory for per-case reports. Gitea uploads those reports with separate build, launch and gameplay timings. A report of partial progress, refusal, missing configuration or timeout establishes no completed task. Use the run for the exact revision you are evaluating. `WAYFOLK_TEST_KEEP_FAILED=1` preserves private local failure evidence for debugging. Keep those worlds, journals and raw conversations out of Git and CI artifacts.

For a separate client-side check, use the [private-display Autopilot rehearsal](autopilot.md) with `-PautopilotTreeWide=true -PautopilotTestModel=true` and its loopback vanilla fixture. It exercises F8 during a physical spruce harvest, checks that cutting and movement stop, then resumes the same goal and verifies the exact bench and log counts.
