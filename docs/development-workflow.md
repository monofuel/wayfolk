# Source delivery

The canonical checkout is `wayfolk/`, branch `master`, with the configured
`gitea` remote and public `github` remote at `monofuel/wayfolk`. Finished changes
belong on `master` at both remotes, with the relevant build and
headless tests verified before publication. Preserve unrelated local edits
with a coherent checkpoint. Use short-lived branches when needed and integrate
finished work before reporting delivery; deploying from a worktree alone is
not source delivery.

Publish the canonical branch explicitly, then verify both refs:

```sh
git push gitea master
git push github master
git ls-remote gitea refs/heads/master
git ls-remote github refs/heads/master
```

Do not use `--mirror` or push preserved WIP/recovery branches to the public
remote. Repository publication does not include ignored private runtime data.

Deploy the qualified build through the workflow in the private test server's
README. Use reload when it can activate the whole candidate. When an authorized
update needs a restart, stop the server cleanly even if players are online,
keep the previous code artifacts for recovery, and verify the active build and
server health after startup. Never overwrite a loaded jar or use a repository
update to replay accepted world orders.

## Automated bot tests

```sh
scripts/test-bots unit
scripts/test-bots unit --only test_remote_inbox
WAYFOLK_ALLOW_FORGE=1 scripts/test-bots forge remote
WAYFOLK_ALLOW_FORGE=1 scripts/test-bots forge tree
WAYFOLK_LLM_BASE_URL="$SWITCHYARD_URL" WAYFOLK_LLM_MODEL=local scripts/test-bots model
```

The fast unit suite runs on every Gitea push. The remote and tree suites are
separate choices in the manual `forge-integration` workflow. They run the
actual Forge 1.20.1 server in disposable worlds. The tree tests check cut
blocks, delivered items, replants, unsafe sites and retained work during
interruption. The remote tests use a deterministic inference fixture and
check both the actual controller protocol and changes to the world.

The manual `model-e2e` workflow uses the configured Switchyard `local`
route. Each gameplay scenario has its own tick deadline. Set
`WAYFOLK_TEST_RESULTS` to retain a result summary. Only summaries are
uploaded by CI. `WAYFOLK_TEST_KEEP_FAILED=1` preserves local failure worlds
and logs for private inspection. Continue local development while CI runs.

## December 2026 consolidation

The accumulated primary checkout was committed first. Later development had
started from a separate R18 snapshot repository. Its qualified R101 content was
merged using that initial snapshot as the logical base, preserving primary-only
changes and the original Git history. The original Lua submodule is retained;
its 102 files matched the snapshot's dependency bytes.

The combined source includes the finished diamond/Nether and ranged-recovery
branches and the cold movement/owner-stop regression. R72 recovery coverage and
R60 startup-custody behavior were already incorporated into later qualified
versions; older branches do not replace those newer implementations. The
worktree inventory is recorded in `source-consolidation.tsv`.

The obsidian extraction work formerly paused as R102 is now integrated and
qualified on `master`, including its physical mining and full headless checks.
Its Java observation bridge still requires a guarded cold installation on the
continuing server; isolated qualification does not establish village resource
acquisition or Nether travel. Gitea branch `wip/obsidian-r102` retains the original
unfinished snapshot as historical evidence.
The original R35 dirty file versions and patch are preserved as inactive data
on Gitea branch `wip/r35-preserved`. Neither is promoted by this consolidation.
Earlier snapshots were superseded by the cumulative qualified source. Their
historical diagnostics are available in Git at `d213fda`. Obsolete checkouts
were retired after their complete original contents, history, worlds and
failure evidence were archived and compared against the originals.

The captured R4 regression fixture retains receipt geometry and quantities
with player identifiers and original request text anonymized. Its private
original remains local. Build outputs, live worlds and credentials are not
published.

## Checkout cleanup and recovery

The cleanup reconciled all 152 Wayfolk-prefixed workspace directories: the
canonical checkout, the live server, 144 old Git checkouts and six source copies
without Git metadata. Of these, 149 directories were removed and one old
checkout was reduced to its required runtime artifact. The workspace now has
three Wayfolk directories:

- `wayfolk/`: the only source checkout, on published `master`.
- `wayfolk-server/`: the existing running service, unchanged.
- `wayfolk-pasture-r90-work-20261125/`: a 6.4 MiB runtime-only directory. The
  server startup still references its immutable `qualified-source18-artifacts`
  manifest and library. It has no source checkout or Git registration; retain
  it until a separately authorized runtime change removes that dependency.

`checkout-retirement.tsv` accounts for every original directory. No foreign
active checkout was found. Unfinished work requires no extra checkout: the two
preserved branches above are available in the canonical repository and on Gitea.

The private recovery location is:

```
/mnt/steel-chest/Monolab/Home/racha/archives/wayfolk/2026-12-01-master-repair/
```

`retired-checkouts.tar.zst` contains all 150 original source directories outside
the canonical checkout, including Git metadata, dirty/untracked/ignored files,
original test worlds and failure logs. A full archive comparison against the
originals completed successfully before retirement. Its SHA-256 is
`2e3f3741ece588407041dab04d6380386697d1746e9d85979baa71a89d8323f6`.
`history/shared-worktrees.bundle` independently preserves the shared repository
history and every anchored worktree tip; Git bundle verification passed. Restore
only a needed archived path into an explicit recovery location, rather than
recreating the old directory collection.

The integrated source at `46ef477` passed `build`, `check`, all 133 required
GameTests, and the dedicated diamond mining, natural portal roundtrip,
ranged-recovery and portal-cover GameTests. Exact source manifests, full logs,
worlds, terminal receipts and publication/cleanup readbacks are retained under
`build/review/master-integration-20261201/`. Later handoff edits are documentation
only. These isolated checks establish the integrated source result, not new
main-world resource acquisition. The live R101 runtime, both bots, voice,
ownership and pairing files were preserved; no deployment or restart occurred.
