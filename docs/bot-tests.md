# Bot tests

Run these commands from the Wayfolk checkout. Setup and the pinned toolchain are covered in the [README](../README.md).

```sh
scripts/test-bots unit
WAYFOLK_ALLOW_FORGE=1 scripts/test-bots forge all
WAYFOLK_LLM_BASE_URL=https://switchyard.mle.monofuel.dev/v1 WAYFOLK_LLM_MODEL=local \
  scripts/test-bots model companion all
```

## Native unit tests (`unit`)

Runs all offline Nim test suites under `native/tests/` (`test_dev_mcp`, `test_job_store`, `test_memories`, `test_model_routes`, `test_navigation`, `test_ownership`, `test_voice`, `test_voice_facts`) with no Forge launch or external network calls.

## Deterministic Forge integration (`forge`)

| Argument after `forge` | What the test observes |
| --- | --- |
| `all` | Both `smoke` and `owners` in one isolated Forge GameTest launch (8 required tests). |
| `smoke` / `demo` | Fake-player movement, bare-hand tree harvesting into an ordinary unlabeled chest (preserving house logs), survival building (`house`, `crafting_building`, `storage_building`), and survival enchanting with XP/lapis consumption. |
| `owners` | Two-owner bot authority separation, rejection of unauthorized orders, and permission-free read-only counting across ordinary unlabeled chests. |

## Configured-model end to end (`model`)

`scripts/test-bots model companion all` runs real-model companion GameTests (`wayfolk_model_e2e`) in an isolated Forge world against the configured Switchyard `local` route:

- **`stockQuestionReadsUnlabeledChests`** — Natural chat question counts wheat split across two ordinary unlabeled chests without touching either chest.
- **`privateMemoryStaysIsolated`** — Private `/tell` memory teaching, recall for the owner, and non-disclosure to another player.
- **`bareHandTreeHarvestFromNaturalChat`** — Natural chat request dispatches bare-hand tree harvesting and deposits real logs into an ordinary unlabeled chest.

Gitea runs `unit-tests.yml`, `forge-integration.yml`, and `model-e2e.yml` automatically on relevant pushes to `master`, with optional manual dispatch. `WAYFOLK_TEST_RESULTS` sets the directory for per-case TSV timing reports, and `WAYFOLK_TEST_KEEP_FAILED=1` retains local failure logs outside Git.
